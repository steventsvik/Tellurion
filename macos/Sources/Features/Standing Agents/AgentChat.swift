#if os(macOS)
import AppKit
import Combine
import Foundation
import UserNotifications
import os

/// The agents whose chat is a pane in the window: Tellurion runs one turn of the agent's own
/// program for each message and shows what it wrote and did. The others chat in a terminal tab.
enum AgentChatEngine: String {
    case claude, hermes

    var title: String { self == .claude ? "Claude Code" : "Hermes" }

    /// How much the agent may do in its chat without a terminal to ask in.
    enum Access: String, Codable, CaseIterable, Identifiable {
        case looks, edits, full

        var id: String { rawValue }

        var title: String {
            switch self {
            case .looks: return "Can look"
            case .edits: return "Can edit files"
            case .full: return "Full access"
            }
        }

        var detail: String {
            switch self {
            case .looks: return "Reads and searches. Anything that would need your approval is turned down."
            case .edits: return "Also changes files in its folder. Commands that would need your approval are turned down."
            case .full: return "Runs anything without asking. Your flight rules still apply."
            }
        }
    }

    /// The arguments for one turn; the message goes in on stdin. `intro` says who the agent
    /// is: Claude Code takes it beside its own system prompt on every turn, Hermes reads it
    /// at the top of the first message (see `input`).
    func arguments(session: String?, profile: String?, access: Access, intro: String, model: String? = nil, folders: [String] = []) -> [String] {
        let profile = profile.flatMap { AgentImports.isProfileName($0) ? $0 : nil }
        switch self {
        case .claude:
            let mode = access == .looks ? "default" : access == .edits ? "acceptEdits" : "bypassPermissions"
            var arguments = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                             "--permission-mode", mode, "--append-system-prompt", intro]
            if let profile { arguments += ["--agent", profile] }
            if let model, models.contains(where: { $0.id == model }) { arguments += ["--model", model] }
            if let session, Self.isSession(session) { arguments += ["--resume", session] }
            // The folders of what you attached, which it may then read without asking. Last,
            // and as one flag each, so a folder's name is never taken for anything else.
            for folder in folders { arguments.append("--add-dir=" + folder) }
            return arguments
        case .hermes:
            var arguments = profile.map { ["-p", $0] } ?? []
            arguments += ["chat", "--query-file", "-", "--format", "stream-json"]
            if access == .full { arguments += ["--yolo"] }
            if let session, Self.isSession(session) { arguments += ["--resume", session] }
            return arguments
        }
    }

    /// Whether `name` reads as a program's name for a conversation: letters, digits and
    /// `._-`, not starting with a dash. Anything else isn't handed to the program.
    static func isSession(_ name: String) -> Bool {
        guard (1...200).contains(name.utf8.count), !name.hasPrefix("-") else { return false }
        return name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    /// The models a chat can be put on, by the program's own short names. None for a program
    /// whose model is set in its own settings.
    var models: [(id: String, title: String)] {
        self == .claude ? [("fable", "Fable"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku")] : []
    }

    func input(_ text: String, session: String?, intro: String) -> Data {
        Data((self == .hermes && session == nil ? intro + "\n\n" + text : text).utf8)
    }
}

/// One thing the agent did during a turn: a file read, a command run.
struct AgentChatWork: Codable, Equatable, Identifiable {
    var id = UUID()
    var text: String
    var failed = false
    /// The program's own name for the call, to match its result to it.
    var call: String?
}

struct AgentChatMessage: Codable, Equatable, Identifiable {
    enum Role: String, Codable { case you, agent }

    var id = UUID()
    var role: Role
    var text: String
    var date = Date()
    var work: [AgentChatWork] = []
    /// How long the turn took.
    var seconds: Double?
    /// What it asked Tellurion to keep in its memory.
    var noted: [String] = []
    /// Why the turn stopped short, when it did.
    var problem: String?
    /// The automation it proposed in this reply, and when that would run, in words.
    var proposal: UUID?
    var proposed: String?
}

/// One turn as it comes in, a line of the program's output at a time.
struct AgentChatTurn: Equatable {
    var session: String?
    /// Finished pieces of the reply, and the piece being written.
    var texts: [String] = []
    var live = ""
    var work: [AgentChatWork] = []
    var final: String?
    var failure: String?
    var denied: [String] = []
    var dollars: Double?
    var finished = false
    /// Goes up whenever a line changed what the turn shows, so a reader can tell without
    /// comparing the whole reply.
    private(set) var revision = 0
    private var seen: Set<String> = []

    static let textLimit = 400_000
    static let workLimit = 400

    /// The reply so far.
    var text: String {
        let parts = (texts + [live]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if parts.isEmpty { return (final ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        return parts.joined(separator: "\n\n")
    }

    mutating func take(_ line: Data, from engine: AgentChatEngine) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        switch engine {
        case .claude: takeClaude(json)
        case .hermes: takeHermes(json)
        }
    }

    private mutating func add(_ chunk: String) {
        guard !chunk.isEmpty, live.utf8.count + texts.reduce(0, { $0 + $1.utf8.count }) < Self.textLimit else { return }
        live += chunk
        revision += 1
    }

    private mutating func closeLive() {
        guard !live.isEmpty else { return }
        if !live.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { texts.append(live) }
        live = ""
        revision += 1
    }

    private mutating func did(_ text: String, call: String?) {
        guard work.count < Self.workLimit else { return }
        work.append(AgentChatWork(text: text, call: call))
        revision += 1
    }

    private mutating func failed(_ call: String?) {
        guard let call, let index = work.lastIndex(where: { $0.call == call }), !work[index].failed else { return }
        work[index].failed = true
        revision += 1
    }

    private mutating func takeClaude(_ json: [String: Any]) {
        let type = json["type"] as? String
        if let id = json["session_id"] as? String, !id.isEmpty { session = id }
        switch type {
        case "stream_event":
            guard let event = json["event"] as? [String: Any], let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta", let chunk = delta["text"] as? String else { return }
            add(chunk)
        case "assistant":
            guard let message = json["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return }
            let id = message["id"] as? String ?? ""
            for block in content {
                switch block["type"] as? String {
                case "text":
                    guard let text = block["text"] as? String else { continue }
                    // The whole piece, which the deltas were building.
                    live = ""
                    revision += 1
                    if seen.insert(id + "\u{1}" + text).inserted, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        texts.append(String(text.prefix(Self.textLimit)))
                    }
                case "tool_use":
                    let call = block["id"] as? String
                    guard seen.insert("tool\u{1}" + (call ?? UUID().uuidString)).inserted else { continue }
                    closeLive()
                    did(Self.describe(block["name"] as? String ?? "tool", block["input"] as? [String: Any] ?? [:]), call: call)
                default: break
                }
            }
        case "user":
            guard let message = json["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return }
            for block in content where block["type"] as? String == "tool_result" && block["is_error"] as? Bool == true {
                failed(block["tool_use_id"] as? String)
            }
        case "result":
            finished = true
            revision += 1
            final = json["result"] as? String
            dollars = (json["total_cost_usd"] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            if json["is_error"] as? Bool == true { failure = final?.isEmpty == false ? final : "The turn failed." }
            let names = (json["permission_denials"] as? [[String: Any]] ?? []).compactMap { $0["tool_name"] as? String }
            for name in names where !denied.contains(name) { denied.append(name) }
        default: break
        }
    }

    private mutating func takeHermes(_ json: [String: Any]) {
        if let id = json["session_id"] as? String, !id.isEmpty { session = id }
        switch json["type"] as? String {
        case "text":
            if let chunk = json["text"] as? String { add(chunk) }
        case "tool_use":
            closeLive()
            did(Self.describe(json["name"] as? String ?? "tool", json["input"] as? [String: Any] ?? [:]),
                call: json["tool_call_id"] as? String ?? json["name"] as? String)
        case "tool_result":
            guard json["is_error"] as? Bool == true else { return }
            failed(json["tool_call_id"] as? String ?? json["name"] as? String)
        case "result":
            finished = true
            revision += 1
            final = json["text"] as? String
            // What was streamed stopped short: the result has the whole reply.
            if json["replay_gap"] as? Bool == true, final?.isEmpty == false { texts = []; live = "" }
            if let error = json["error"] as? String, !error.isEmpty {
                failure = error
            } else if let code = json["exit_code"] as? NSNumber, code.intValue != 0 {
                failure = "Hermes stopped (exit \(code.intValue))."
            }
        default: break
        }
    }

    /// One line for a tool call: what it did, to what.
    static func describe(_ tool: String, _ input: [String: Any]) -> String {
        func string(_ keys: String...) -> String? {
            for key in keys {
                if let value = input[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return ScheduledGitHub.line(value, limit: 110)
                }
            }
            return nil
        }
        func file(_ keys: String...) -> String? {
            for key in keys { if let path = input[key] as? String, !path.isEmpty { return ScheduledGitHub.line((path as NSString).lastPathComponent, limit: 80) } }
            return nil
        }
        switch tool.lowercased() {
        case "read", "read_file": return "Read " + (file("file_path", "path") ?? "a file")
        case "edit", "multiedit", "write", "notebookedit", "write_file", "patch": return "Edited " + (file("file_path", "path", "notebook_path") ?? "a file")
        case "bash", "terminal", "shell", "execute_code": return "Ran " + (string("command", "code") ?? "a command")
        case "grep", "glob", "search_files": return "Searched for " + (string("pattern", "query") ?? "files")
        case "webfetch", "web_extract": return "Fetched " + (string("url") ?? "a page")
        case "websearch", "web_search": return "Searched the web for " + (string("query") ?? "something")
        case "task", "agent", "delegate_task": return "Started a helper: " + (string("description", "goal", "prompt") ?? "a task")
        case "todowrite", "todo": return "Updated its to-do list"
        default:
            let name = ScheduledGitHub.line(tool, limit: 60)
            return string("command", "query", "path", "file_path", "url").map { "\(name): \($0)" } ?? name
        }
    }

    /// How many files one message can carry.
    static let mostFiles = 8

    /// A message with the files you attached listed under it, as the agent reads it.
    static func message(_ text: String, files: [URL]) -> String {
        let paths = files.prefix(mostFiles).map(\.path)
        guard !paths.isEmpty else { return text }
        let list = (paths.count == 1 ? "Attached file:" : "Attached files:") + paths.map { "\n- " + $0 }.joined()
        return text.isEmpty ? list : text + "\n\n" + list
    }

    /// The folders those files are in (a folder is its own), each once.
    static func folders(of files: [URL]) -> [String] {
        var seen: [String] = []
        for file in files.prefix(mostFiles) {
            let folder = (file.hasDirectoryPath ? file : file.deletingLastPathComponent()).standardizedFileURL.path
            if !seen.contains(folder) { seen.append(folder) }
        }
        return seen
    }

    /// The reply with its `REMEMBER:` lines taken out, and those lines' notes.
    static func notes(in text: String, limit: Int = 3) -> (text: String, notes: [String]) {
        var kept: [Substring] = []
        var notes: [String] = []
        var fenced = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { fenced.toggle() }
            if !fenced, trimmed.hasPrefix("REMEMBER:") {
                let note = trimmed.dropFirst("REMEMBER:".count).trimmingCharacters(in: .whitespaces)
                if !note.isEmpty, notes.count < limit { notes.append(note) }
                continue
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), notes)
    }

    /// The reply with its `PROPOSE:` lines taken out, and the first one's two halves:
    /// `PROPOSE: daily 09:00 | what to do each time`. Whether they make a proposal is
    /// `AutomationProposal`'s to say.
    static func proposal(in text: String) -> (text: String, when: String?, prompt: String?) {
        var kept: [Substring] = []
        var found: (when: String, prompt: String)?
        var fenced = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { fenced.toggle() }
            if !fenced, trimmed.hasPrefix("PROPOSE:") {
                let parts = trimmed.dropFirst("PROPOSE:".count).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                if found == nil {
                    found = (parts[0].split(separator: " ").joined(separator: " ").lowercased(),
                             parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "")
                }
                continue
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), found?.when, found?.prompt)
    }

    /// What of a reply is shown: without the lines that are for Tellurion.
    static func shown(_ text: String) -> String {
        proposal(in: notes(in: text).text).text
    }
}

/// A standing agent's chat in the window: what was said, kept beside the agents' folders,
/// and the turn that's running.
final class AgentChat: ObservableObject {
    struct Stored: Codable {
        var session: String?
        var messages: [AgentChatMessage] = []
        var access: AgentChatEngine.Access?
        var dollars: Double?
        var model: String?
        var unread: Bool?
        /// What was written and not sent.
        var draft: String?
    }

    /// A chat put away by New Chat, kept in the agent's folder under `chats`.
    struct Earlier: Identifiable, Equatable {
        let url: URL
        let title: String
        let date: Date
        let count: Int
        var id: String { url.lastPathComponent }
    }

    static let kept = 300
    /// How many earlier chats an agent keeps; the oldest go first.
    static let shelved = 30
    private static let log = StoredFile.logger("Agents")

    let agent: UUID
    @Published private(set) var messages: [AgentChatMessage] = []
    /// The turn under way: what it has written and done so far.
    @Published private(set) var turn: AgentChatTurn?
    @Published private(set) var started: Date?
    @Published var access: AgentChatEngine.Access { didSet { if access != oldValue { save() } } }
    @Published private(set) var dollars: Double = 0
    /// The model this agent's chats run on, or nil for the program's own choice.
    @Published var model: String? { didSet { if model != oldValue { save() } } }
    @Published var problem: String?
    @Published private(set) var earlier: [Earlier] = []
    /// What is in the message box and not sent yet: kept with the chat, so looking at another
    /// agent or a terminal, or quitting, loses nothing. Its files are kept while the app runs.
    var draft = ""
    var draftFiles: [URL] = []
    /// The unsent message as the chat's file has it.
    private var savedDraft: String?

    /// Writes the unsent message down when it has changed: on leaving the chat and on quitting,
    /// not on every key.
    func keepDraft() {
        guard Self.draftChanged(draft, saved: savedDraft) else { return }
        save()
    }

    /// Whether the unsent message differs from the one in the chat's file.
    static func draftChanged(_ draft: String, saved: String?) -> Bool {
        keptDraft(draft) != saved
    }

    /// An unsent message as it is stored: nothing for an empty one, and no more than a long message.
    static func keptDraft(_ draft: String) -> String? {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : String(draft.prefix(20_000))
    }

    /// What you wrote while it was working: sent as your next message when the turn ends.
    @Published private(set) var queued: String?

    /// Adds to what is waiting to be sent; with nothing running there is nothing to wait for.
    /// `files`: what was attached to it, which the agent is let read when it goes.
    func queue(_ text: String, files: [URL] = []) {
        guard busy else { return }
        queued = Self.queued(queued, adding: text)
        if queued != nil { queuedFiles += files }
    }

    func unqueue() {
        queued = nil
        queuedFiles = []
    }

    /// Sends what is waiting now; for a message left over from a turn you stopped.
    func sendQueued(to task: ScheduledTask) {
        guard !busy, let next = queued else { return }
        let files = queuedFiles
        unqueue()
        send(next, to: task, reading: files)
        // Not sent after all (the chat's budget is used up): it stays where you can see it.
        if !busy {
            queued = next
            queuedFiles = files
        }
    }

    private var queuedFiles: [URL] = []

    static func queued(_ waiting: String?, adding text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return waiting }
        return waiting.map { $0 + "\n\n" + text } ?? text
    }

    /// It answered while you were somewhere else, and you haven't looked yet.
    @Published private(set) var unread = false

    private var session: String?
    private var process: Process?
    private var stopped = false
    private let file: URL
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.agent-chat", qos: .userInitiated)

    var busy: Bool { started != nil }

    /// Where an agent's chat is kept: beside the agents' folders, not in one. An agent may
    /// write in its own folder, and this file says how much it may do in its chat and what
    /// it has spent of its budget, which are the user's to say.
    static func store(for agent: UUID, root: URL = AgentTools.root) -> URL {
        root.appendingPathComponent("agent-chats", isDirectory: true).appendingPathComponent(agent.uuidString.lowercased(), isDirectory: true)
    }

    /// Brings over a chat that 2.5.0 kept in the agent's own folder, once. What that file
    /// says the agent may do isn't kept, since the agent could have written it: the chat
    /// goes back to the access a new one starts with. Links are left where they are.
    static func bringOver(from folder: URL, to store: URL) {
        let files = FileManager.default
        func isPlain(_ url: URL, folder: Bool) -> Bool {
            guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]),
                  values.isSymbolicLink != true else { return false }
            return (folder ? values.isDirectory : values.isRegularFile) == true
        }
        let old = folder.appendingPathComponent("chat.json"), new = store.appendingPathComponent("chat.json")
        if isPlain(old, folder: false), !files.fileExists(atPath: new.path) {
            if let data = try? Data(contentsOf: old), var stored = try? JSONDecoder().decode(Stored.self, from: data) {
                stored.access = nil
                if StoredFile.write(json: stored, to: new, what: "an agent's chat", log: log) { try? files.removeItem(at: old) }
            }
        }
        let shelf = folder.appendingPathComponent("chats", isDirectory: true), kept = store.appendingPathComponent("chats", isDirectory: true)
        if isPlain(shelf, folder: true), !files.fileExists(atPath: kept.path) {
            try? files.createDirectory(at: store, withIntermediateDirectories: true)
            try? files.moveItem(at: shelf, to: kept)
        }
    }

    init(_ task: ScheduledTask) {
        agent = task.id
        let store = Self.store(for: task.id)
        file = store.appendingPathComponent("chat.json")
        Self.bringOver(from: StandingAgents.folder(for: task), to: store)
        var stored = Stored()
        if FileManager.default.fileExists(atPath: file.path),
           case .loaded(let found) = StoredFile.load(Stored.self, from: file, what: "an agent's chat", log: Self.log) {
            stored = found
        }
        session = stored.session
        messages = stored.messages
        dollars = stored.dollars ?? 0
        // In a folder of its own it may write its notes; in a project it looks until you say more.
        access = stored.access ?? (task.folder.isEmpty ? .edits : .looks)
        model = stored.model
        unread = stored.unread ?? false
        draft = stored.draft ?? ""
        savedDraft = stored.draft
    }

    /// You are looking at the chat.
    func read() {
        guard unread else { return }
        unread = false
        save()
    }

    private var shelf: URL { file.deletingLastPathComponent().appendingPathComponent("chats", isDirectory: true) }

    /// Reads the list of earlier chats, which opens every one of their files: done when the
    /// list is about to be shown, not for every agent as the sidebar is drawn.
    func loadEarlier() {
        let found = Self.earlier(in: shelf)
        if found != earlier { earlier = found }
    }

    /// What a chat is called in a list: the first thing you said in it.
    static func title(of messages: [AgentChatMessage]) -> String {
        let first = messages.first { $0.role == .you && !$0.text.isEmpty } ?? messages.first { !$0.text.isEmpty }
        let title = AgentChats.plain(first?.text ?? "", limit: 80)
        return title.isEmpty ? "Chat" : title
    }

    /// Puts a chat away in `shelf` and drops the oldest past `keep`. Nothing is written for
    /// a chat nobody said anything in.
    @discardableResult
    static func shelve(_ stored: Stored, in shelf: URL, keep: Int = shelved) -> URL? {
        guard let last = stored.messages.last else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = shelf.appendingPathComponent("\(formatter.string(from: last.date))-\(UUID().uuidString.prefix(6)).json")
        do {
            try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
            try JSONEncoder().encode(stored).write(to: url, options: .atomic)
        } catch {
            return nil
        }
        for old in earlier(in: shelf).dropFirst(keep) { try? FileManager.default.removeItem(at: old.url) }
        return url
    }

    /// The chats in `shelf`, newest first.
    static func earlier(in shelf: URL) -> [Earlier] {
        let files = (try? FileManager.default.contentsOfDirectory(at: shelf, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url -> Earlier? in
            guard let data = try? Data(contentsOf: url), let stored = try? JSONDecoder().decode(Stored.self, from: data),
                  let last = stored.messages.last else { return nil }
            return Earlier(url: url, title: title(of: stored.messages), date: last.date, count: stored.messages.count)
        }
        .sorted { $0.date > $1.date }
    }

    /// Goes back to an earlier chat; the one that was open is put away in its place.
    func resume(_ chat: Earlier) {
        guard !busy, let data = try? Data(contentsOf: chat.url), let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        Self.shelve(Stored(session: session, messages: messages, access: access, dollars: dollars), in: shelf)
        try? FileManager.default.removeItem(at: chat.url)
        session = stored.session
        messages = stored.messages
        dollars = stored.dollars ?? 0
        problem = nil
        save()
        earlier = Self.earlier(in: shelf)
    }

    func delete(_ chat: Earlier) {
        try? FileManager.default.removeItem(at: chat.url)
        earlier = Self.earlier(in: shelf)
    }

    private func save() {
        let stored = Stored(session: session, messages: Array(messages.suffix(Self.kept)), access: access, dollars: dollars, model: model, unread: unread ? true : nil,
                            draft: Self.keptDraft(draft))
        savedDraft = stored.draft
        StoredFile.write(json: stored, to: file, what: "an agent's chat", log: Self.log)
    }

    /// Starts over: the next message begins a new conversation, with its own budget. The
    /// one that was open is put away with the agent's earlier chats.
    func clear() {
        guard !busy else { return }
        Self.shelve(Stored(session: session, messages: messages, access: access, dollars: dollars), in: shelf)
        session = nil
        messages = []
        dollars = 0
        problem = nil
        save()
        earlier = Self.earlier(in: shelf)
    }

    /// Things to say first, offered in an empty chat: its template's first job when it was
    /// made from one, then what fits what it has (a project, an automation, notes).
    static func starters(for task: ScheduledTask, purpose: String, remembers: Bool) -> [String] {
        var starters: [String] = []
        let purpose = purpose.trimmingCharacters(in: .whitespacesAndNewlines)
        if let template = AgentTemplate.allCases.first(where: { $0.purpose == purpose }) { starters.append(template.first) }
        starters.append(task.folder.isEmpty ? "What can you help me with?" : "Look around \(task.project) and tell me what needs attention.")
        starters.append(task.hasAutomation ? "What did your last runs find?" : "What would be worth doing on a schedule?")
        if remembers { starters.append("What do you remember so far?") }
        return Array(starters.prefix(3))
    }

    /// Whether the last reply stopped short of an answer and there is a message to ask again.
    static func canRetry(_ messages: [AgentChatMessage], busy: Bool) -> Bool {
        guard !busy, let last = messages.last, last.role == .agent, last.problem != nil, last.proposal == nil else { return false }
        return messages.dropLast().last?.role == .you
    }

    /// Asks the last message again; the reply that stopped short goes.
    func retry(to task: ScheduledTask) {
        guard Self.canRetry(messages, busy: busy) else { return }
        messages.removeLast()
        guard let asked = messages.last?.text else { return }
        send(asked, to: task, opening: true)
    }

    func stop() {
        stopped = true
        process?.terminate()
    }

    /// Sends `text` as your message and runs the agent's turn. `opening`: the chat's first
    /// turn, which nobody typed.
    /// `reading`: files already named in `text`, which the agent is let read.
    func send(_ text: String, to task: ScheduledTask, opening: Bool = false, files: [URL] = [], reading: [URL] = []) {
        let text = AgentChatTurn.message(text.trimmingCharacters(in: .whitespacesAndNewlines), files: files)
        guard !busy, !text.isEmpty, let engine = AgentChatEngine(rawValue: task.agent) else { return }
        if let limit = task.dollars, limit > 0, TellurionSettings.isOn(.budgets), dollars >= limit {
            problem = String(format: "This chat has used its $%.2f budget. Raise it in the agent's settings, or start a new chat.", limit)
            return
        }
        problem = nil
        if !opening { messages.append(AgentChatMessage(role: .you, text: text)) }
        StandingAgents.prepare(task)
        let intro = StandingAgents.panePrompt(for: task)
        let session = session, access = access
        let arguments = engine.arguments(session: session, profile: task.ownProfile, access: access, intro: intro, model: model, folders: AgentChatTurn.folders(of: files + reading))
        let input = engine.input(text, session: session, intro: intro)
        let folder = task.workFolder
        let begun = Date()
        started = begun
        turn = AgentChatTurn()
        stopped = false
        if !opening { Journal.record(.chat, project: task.project, "You asked \(task.name): \(ScheduledGitHub.line(text, limit: 160))") }
        save()
        queue.async { [weak self] in
            let result = Self.run(engine, arguments: arguments, input: input, folder: folder, started: { process in
                DispatchQueue.main.async { self?.process = process; if self?.stopped == true { process.terminate() } }
            }, progress: { turn in
                DispatchQueue.main.async { if self?.started == begun { self?.turn = turn } }
            })
            DispatchQueue.main.async { self?.finish(result.turn, error: result.error, task: task, engine: engine, begun: begun) }
        }
    }

    private func finish(_ turn: AgentChatTurn, error: String?, task: ScheduledTask, engine: AgentChatEngine, begun: Date) {
        process = nil
        started = nil
        self.turn = nil
        if let id = turn.session { session = id }
        if let spent = turn.dollars { dollars += spent }
        let taken = AgentChatTurn.notes(in: turn.text)
        let asked = AgentChatTurn.proposal(in: taken.text)
        var message = AgentChatMessage(role: .agent, text: asked.text, work: turn.work, seconds: Date().timeIntervalSince(begun))
        for note in taken.notes where StandingAgents.remember(note, for: task) {
            message.noted.append(ScheduledGitHub.line(note, limit: AgentControlRequest.noteLimit))
        }
        // An automation it asks for is the same proposal its `tellurion` command makes from
        // a terminal chat: checked the same way, and nothing until the user approves it.
        if !stopped, let when = asked.when {
            if AutomationProposal.problem(prompt: asked.prompt, when: when) == nil, let trigger = AutomationProposal.trigger(from: when) {
                let proposal = AutomationProposal(agent: task.id, prompt: (asked.prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines), trigger: trigger)
                ScheduledTasks.shared.propose(proposal)
                message.proposal = proposal.id
                message.proposed = trigger.summary()
                Journal.record(.chat, project: task.project, "\(task.name) proposes an automation (\(trigger.summary().lowercased())).")
            } else {
                message.problem = "\(task.name) proposed an automation Tellurion couldn't read, so nothing was proposed. Ask it to propose it again."
            }
        }
        if stopped {
            message.problem = "Stopped."
        } else if let failure = turn.failure ?? error {
            message.problem = failure
        } else if !turn.denied.isEmpty {
            message.problem = "Turned down for want of your approval: \(turn.denied.joined(separator: ", ")). Give \(task.name) more access below to allow it."
        }
        if message.text.isEmpty, message.problem == nil, message.work.isEmpty, message.proposal == nil { message.problem = "\(engine.title) didn't answer." }
        messages.append(message)
        if messages.count > Self.kept { messages.removeFirst(messages.count - Self.kept) }
        unread = !AgentChats.shared.isShowing(agent)
        save()
        if Self.announces(unread: unread, appActive: NSApp?.isActive ?? true, stopped: stopped,
                          testing: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil) {
            Self.announce(message, from: task)
        }
        if !message.text.isEmpty {
            Journal.record(.chat, project: task.project, "\(task.name) answered: \(ScheduledGitHub.line(message.text, limit: 160))")
        }
        // What you wrote meanwhile goes next, unless you stopped it or it failed: then it
        // waits in the message box's place for you to send or drop.
        if queued != nil, !stopped, turn.failure == nil, error == nil { sendQueued(to: task) }
    }

    /// Whether an answer gets a macOS notification: only one you haven't seen, that you didn't
    /// stop yourself, while Tellurion isn't the app in front. In the app, the sidebar says so.
    static func announces(unread: Bool, appActive: Bool, stopped: Bool, testing: Bool) -> Bool {
        unread && !appActive && !stopped && !testing
    }

    /// One notification per agent: a newer answer takes the older one's place.
    private static func announce(_ message: AgentChatMessage, from task: ScheduledTask) {
        let content = UNMutableNotificationContent()
        content.title = message.problem != nil && message.text.isEmpty ? "\(task.name) couldn't answer" : "\(task.name) answered"
        content.body = AgentChats.plain(message.text.isEmpty ? message.problem ?? "" : message.text, limit: 160)
        let request = UNNotificationRequest(identifier: "tellurion-agent-chat-\(task.id.uuidString)", content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        // As for an agent waiting in a tab: macOS asks once, and no is an answer.
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            center.add(request) { error in
                if let error { log.error("Couldn't post an agent's answer as a notification: \(error.localizedDescription, privacy: .public)") }
            }
        }
    }

    /// What a turn's program is started with: your login shell's PATH, and Tellurion's hook
    /// switched on for an agent with no terminal, which is what applies your flight rules to
    /// what it does (Claude Code; Hermes has no such hook).
    static func environment(inherited: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var environment = HeadlessAgent.environment()
        environment["GHOSTTY_EXTREME_AGENT_EVENTS"] = "1"
        environment["TELLURION_NO_TERMINAL"] = "1"
        environment["TELLURION_TEST_HOME"] = inherited["TELLURION_TEST_HOME"]
        return environment
    }

    /// Runs one turn and reads it as it comes. Your login shell's PATH and nothing else from
    /// Tellurion's environment. Called off the main thread.
    private static func run(_ engine: AgentChatEngine, arguments: [String], input: Data, folder: String,
                            started: (Process) -> Void, progress: @escaping (AgentChatTurn) -> Void) -> (turn: AgentChatTurn, error: String?) {
        var turn = AgentChatTurn()
        guard let tool = TestHooks.chatTool ?? ToolPath.find(engine.rawValue) else { return (turn, "\(engine.title) isn't installed.") }
        guard FileManager.default.fileExists(atPath: folder) else { return (turn, "The agent's folder is gone.") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.environment = environment()
        let stdin = Pipe(), out = Pipe(), err = Pipe()
        process.standardInput = stdin
        process.standardOutput = out
        process.standardError = err
        do { try process.run() } catch { return (turn, "\(engine.title) couldn't be started: \(error.localizedDescription)") }
        started(process)
        // Only the end of what it complains about is ever shown, so only that is kept.
        var errorData = Data()
        let errorRead = DispatchGroup()
        errorRead.enter()
        DispatchQueue.global(qos: .utility).async {
            let handle = err.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                errorData.append(chunk)
                if errorData.count > 32_768 { errorData = Data(errorData.suffix(16_384)) }
            }
            errorRead.leave()
        }
        try? stdin.fileHandleForWriting.write(contentsOf: input)
        try? stdin.fileHandleForWriting.close()
        var buffer = Data()
        var shown = Date.distantPast
        let handle = out.fileHandleForReading
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            var changed = false
            while let newline = buffer.firstIndex(of: 0x0A) {
                let before = turn.revision
                turn.take(buffer[buffer.startIndex..<newline], from: engine)
                changed = changed || turn.revision != before
                buffer.removeSubrange(buffer.startIndex...newline)
            }
            // One record is one line; one this long isn't a record.
            if buffer.count > HeadlessAgent.lineLimit { buffer.removeAll() }
            // A few times a second is as often as the window needs it.
            if changed, Date().timeIntervalSince(shown) > 0.2 {
                shown = Date()
                progress(turn)
            }
        }
        if !buffer.isEmpty { turn.take(buffer, from: engine) }
        process.waitUntilExit()
        errorRead.wait()
        guard !turn.finished, turn.text.isEmpty else { return (turn, nil) }
        let detail = (String(bytes: errorData, encoding: .utf8) ?? "").split(separator: "\n")
            .last { !$0.hasPrefix("session_id:") }.map { ScheduledGitHub.line(String($0), limit: 200) }
        return (turn, "\(engine.title) didn't answer: \(detail ?? "exit \(process.terminationStatus)")")
    }
}
#endif
