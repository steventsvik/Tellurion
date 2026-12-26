#if os(macOS)
import AppKit
import Combine
import Foundation

/// Every agent's pane chat, and the one that's showing.
final class AgentChats: ObservableObject {
    static let shared = AgentChats()

    /// The agent whose chat the page shows.
    @Published private(set) var showing: UUID?
    private var chats: [UUID: AgentChat] = [:]
    private var watching: [UUID: AnyCancellable] = [:]

    private init() {
        // A turn's program is the app's own child with no terminal to hold it: it ends with the app.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.keepDrafts()
            self?.stopAll(quitting: true)
        }
    }

    /// Stops every turn that is running.
    func stopAll(quitting: Bool = false) {
        for chat in chats.values where chat.busy { chat.stop(quitting: quitting) }
    }

    /// Writes down what is unsent in every chat.
    func keepDrafts() {
        for chat in chats.values { chat.keepDraft() }
    }

    /// Whether the agent chats in the window (its program can run a turn without a terminal).
    static func inPane(_ task: ScheduledTask) -> Bool {
        task.isAgent && AgentChatEngine(rawValue: task.agent) != nil
    }

    func chat(for task: ScheduledTask) -> AgentChat {
        if let chat = chats[task.id] { return chat }
        let chat = AgentChat(task)
        chats[task.id] = chat
        // The sidebar says "Working" while a turn runs: told when that starts and ends, not as it writes.
        watching[task.id] = chat.$started.combineLatest(chat.$asking).map { [$0 != nil, !$1.isEmpty] }.removeDuplicates().dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.objectWillChange.send() } }
        return chat
    }

    /// How the agent's pane chat stands, for the sidebar: nil when there's nothing to say.
    func status(of task: ScheduledTask) -> String? {
        guard Self.inPane(task) else { return nil }
        let chat = chat(for: task)
        if !chat.asking.isEmpty { return Self.needsYou }
        return Self.status(busy: chat.busy, showing: isShowing(task.id), unread: chat.unread)
    }

    static func status(busy: Bool, showing: Bool, unread: Bool) -> String? {
        busy ? "Working" : showing ? "In chat" : unread ? replied : nil
    }

    /// What the sidebar says of an answer nobody has looked at.
    static let replied = "Replied"
    /// What it says of an agent that is waiting for you to allow something.
    static let needsYou = "Needs you"

    /// Whether the agent's chat is the page on screen.
    func isShowing(_ agent: UUID) -> Bool {
        showing == agent && SidebarPages.shared.page == .chat
    }

    /// The last thing said in the agent's chat in the window, on one line, and when.
    func preview(of task: ScheduledTask) -> (text: String, date: Date)? {
        guard Self.inPane(task), let last = chat(for: task).messages.last(where: { !$0.text.isEmpty }) else { return nil }
        return ((last.role == .you ? "You: " : "") + Self.plain(last.text), last.date)
    }

    /// A message as one line of plain words: its first lines without the marks of a heading,
    /// a list, emphasis or code, which a one-line preview can't show.
    static func plain(_ text: String, limit: Int = 120) -> String {
        var words: [String] = []
        for line in text.split(separator: "\n") {
            var line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.allSatisfy({ $0 == "-" || $0 == "*" }) { continue }
            line = String(line.drop { $0 == "#" || $0 == ">" }).trimmingCharacters(in: .whitespaces)
            for mark in ["- ", "* ", "• "] where line.hasPrefix(mark) { line = String(line.dropFirst(2)) }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if !line.isEmpty { words.append(line) }
            if words.joined(separator: " ").count >= limit { break }
        }
        return ScheduledGitHub.line(words.joined(separator: " "), limit: limit)
    }

    /// What an agent made from a template is asked first, until its chat opens.
    var firstJobs: [UUID: String] = [:]

    /// Shows the agent's chat in the window. An agent nobody has said anything to yet, with
    /// no purpose, opens the conversation itself.
    func open(_ task: ScheduledTask, over window: NSWindow?) {
        showing = task.id
        let chat = chat(for: task)
        SidebarPages.shared.open(.chat, over: window)
        chat.read()
        guard chat.messages.isEmpty, !chat.busy else { return }
        if let job = firstJobs.removeValue(forKey: task.id) {
            // Shown as the user's message: it is what the agent was asked.
            chat.send(job, to: task)
        } else if StandingAgents.purpose(of: task).isEmpty {
            chat.send("The chat was just opened. Begin.", to: task, opening: true)
        }
    }

    func forget(_ id: UUID) {
        chats[id]?.stop()
        chats[id] = nil
        watching[id] = nil
        if showing == id { showing = nil }
    }
}
#endif
