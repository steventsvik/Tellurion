#if os(macOS)
import AppKit
import Combine
import Foundation
import UserNotifications
import os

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
        /// The models its program offers, as it last said.
        var offered: [AgentChatModel]?
        /// What the program says the conversation has cost, to tell what each turn adds.
        var sessionDollars: Double?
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
    /// Goes up when something is put back in the message box, which then shows it.
    @Published private(set) var returned = 0
    /// The unsent message as the chat's file has it.
    private var savedDraft: String?

    /// Writes the unsent message down when it has changed: on leaving the chat and on quitting,
    /// not on every key.
    func keepDraft() {
        guard Self.draftChanged(draft, saved: savedDraft) else { return }
        save()
    }

    /// Said while the chat's file can't be written.
    static let unsaved = "This chat couldn't be saved, so what's new in it may be gone after Tellurion quits. Check that your disk has room."

    /// Whether the unsent message differs from the one in the chat's file.
    static func draftChanged(_ draft: String, saved: String?) -> Bool {
        keptDraft(draft) != saved
    }

    /// An unsent message as it is stored: nothing for an empty one, and no more than a long message.
    static func keptDraft(_ draft: String) -> String? {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : String(draft.prefix(20_000))
    }

    /// What you wrote while it was working: sent as your next message when the turn ends well.
    /// It is only ever held while that turn runs. When the turn is stopped or fails it goes back
    /// in the message box, so it can't be sent by itself into another chat or to another program.
    @Published private(set) var queued: String?
    private var waiting: [(text: String, files: [URL])] = []

    /// Adds to what is waiting to be sent; with nothing running there is nothing to wait for.
    /// `files`: what was attached to it, which the agent is let read when it goes.
    func queue(_ text: String, files: [URL] = []) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard busy, !text.isEmpty || !files.isEmpty else { return }
        waiting.append((text, files))
        queued = Self.queued(queued, adding: AgentChatTurn.message(text, files: files))
    }

    func unqueue() {
        queued = nil
        waiting = []
    }

    /// Sends what is waiting, now that the turn it was written behind is done.
    private func sendQueued(to task: ScheduledTask) {
        guard !busy, let next = queued else { return }
        let held = waiting
        unqueue()
        send(next, to: task, reading: held.flatMap(\.files))
        // Not sent after all: the chat's budget is used up.
        if !busy { putBack(held) }
    }

    /// Puts messages that didn't go back in the message box, before what is being written there.
    private func putBack(_ held: [(text: String, files: [URL])]) {
        guard !held.isEmpty else { return }
        draft = (held.map(\.text) + [draft]).reduce(nil) { Self.queued($0, adding: $1) } ?? ""
        var files: [URL] = []
        for file in held.flatMap(\.files) + draftFiles where !files.contains(file) { files.append(file) }
        draftFiles = files
        returned += 1
    }

    private func returnQueued() {
        let held = waiting
        unqueue()
        putBack(held)
    }

    static func queued(_ waiting: String?, adding text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return waiting }
        return waiting.map { $0 + "\n\n" + text } ?? text
    }

    /// It answered while you were somewhere else, and you haven't looked yet.
    @Published private(set) var unread = false

    /// What it wants to do and is waiting for you to allow, oldest first.
    @Published private(set) var asking: [ProtocolAsk] = []
    /// The models its program offers, when that is only known from the program itself.
    @Published private(set) var offered: [AgentChatModel] = []

    /// Answers the oldest question. `restOfTurn` allows it and everything after it until the
    /// turn is over, which Tellurion keeps to: the agent is never told "always".
    func answer(_ ask: ProtocolAsk, _ answer: ProtocolAsk.Answer) {
        guard asking.contains(where: { $0.id == ask.id }), let connection else { return }
        if answer == .restOfTurn {
            allowsRest = true
            let covered = asking.filter { $0.id == ask.id || $0.allow != nil && $0.choice == nil }.map(\.id)
            asking.removeAll { covered.contains($0.id) }
            for id in covered { connection.answer(id, allow: true) }
        } else {
            asking.removeAll { $0.id == ask.id }
            connection.answer(ask.id, allow: answer == .once)
        }
    }

    private func wants(_ ask: ProtocolAsk, for task: ScheduledTask) {
        guard !stopped, let connection else { return }
        if allowsRest, ask.allow != nil, ask.choice == nil { return connection.answer(ask.id, allow: true) }
        asking.append(ask)
        if Self.announces(unread: !AgentChats.shared.isShowing(agent), appActive: NSApp?.isActive ?? true, stopped: false,
                          testing: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil) {
            Self.announce("\(task.name) needs you", ask.title, from: task)
        }
    }

    private var connection: ProtocolConnection?
    private var allowsRest = false
    private var sessionDollars: Double = 0
    private var session: String?
    private var process: Process?
    private var stopped = false
    private let file: URL
    private let tool: String?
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

    /// `tool`: a test's stand-in for the agent's own program.
    init(_ task: ScheduledTask, tool: String? = nil) {
        agent = task.id
        self.tool = tool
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
        offered = stored.offered ?? []
        sessionDollars = stored.sessionDollars ?? 0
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

    /// Puts a chat away in `shelf`. Nothing is written for a chat nobody said anything in.
    @discardableResult
    static func shelve(_ stored: Stored, in shelf: URL) throws -> URL? {
        guard let last = stored.messages.last else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = shelf.appendingPathComponent("\(formatter.string(from: last.date))-\(UUID().uuidString.prefix(6)).json")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        try JSONEncoder().encode(stored).write(to: url, options: .atomic)
        return url
    }

    /// Drops the oldest chats in `shelf` past `keep`.
    static func trim(_ shelf: URL, keep: Int = shelved) {
        for old in earlier(in: shelf).dropFirst(keep) { try? FileManager.default.removeItem(at: old.url) }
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
        guard !busy else { return }
        guard let data = try? Data(contentsOf: chat.url), let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            problem = "That chat couldn't be read, so this one stays open."
            return
        }
        guard open(stored) else { return }
        try? FileManager.default.removeItem(at: chat.url)
        shelfChanged()
    }

    /// Puts the open chat away and opens `next` in its place. Until both are on disk nothing is
    /// removed: if either can't be written the open chat stays as it was, and the user is told.
    private func open(_ next: Stored) -> Bool {
        let current = Stored(session: session, messages: messages, access: access, dollars: dollars, sessionDollars: sessionDollars)
        let away: URL?
        do {
            away = try Self.shelve(current, in: shelf)
        } catch {
            Self.log.error("Couldn't put an agent's chat away: \(error.localizedDescription, privacy: .public)")
            problem = "This chat couldn't be put away, so it stays open: \(error.localizedDescription)"
            return false
        }
        show(next)
        guard save() else {
            show(current)
            if let away { try? FileManager.default.removeItem(at: away) }
            problem = "The other chat couldn't be saved as the open one, so this one stays open. Check that your disk has room."
            return false
        }
        problem = nil
        return true
    }

    private func show(_ stored: Stored) {
        session = stored.session
        messages = stored.messages
        dollars = stored.dollars ?? 0
        sessionDollars = stored.sessionDollars ?? 0
    }

    private func shelfChanged() {
        Self.trim(shelf)
        earlier = Self.earlier(in: shelf)
    }

    func delete(_ chat: Earlier) {
        try? FileManager.default.removeItem(at: chat.url)
        earlier = Self.earlier(in: shelf)
    }

    /// Writes the chat down. When that fails the user is told, and what's unsent still counts
    /// as not written.
    @discardableResult
    private func save() -> Bool {
        let stored = Stored(session: session, messages: Array(messages.suffix(Self.kept)), access: access, dollars: dollars, model: model, unread: unread ? true : nil,
                            draft: Self.keptDraft(draft), offered: offered.isEmpty ? nil : offered, sessionDollars: sessionDollars > 0 ? sessionDollars : nil)
        guard StoredFile.write(json: stored, to: file, what: "an agent's chat", log: Self.log) else {
            if problem == nil { problem = Self.unsaved }
            return false
        }
        savedDraft = stored.draft
        if problem == Self.unsaved { problem = nil }
        return true
    }

    /// Starts over: the next message begins a new conversation, with its own budget. The
    /// one that was open is put away with the agent's earlier chats.
    func clear() { _ = startOver() }

    /// `clear`. False when the open chat couldn't be put away, and is still open.
    private func startOver() -> Bool {
        guard !busy, open(Stored()) else { return false }
        shelfChanged()
        return true
    }

    /// Another program answers from now on. It can't pick up this one's conversation, which is
    /// put away, and doesn't have its models. False when the conversation couldn't be put away:
    /// the program must stay what it was, or it would be handed the other one's conversation.
    func changedProgram() -> Bool {
        let before = (offered, model)
        (offered, model) = ([], nil)
        if startOver() { return true }
        (offered, model) = before
        return false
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

    /// `quitting`: Tellurion is, so nothing can be waited for.
    func stop(quitting: Bool = false) {
        stopped = true
        asking = []
        returnQueued()
        if quitting { keepDraft() }
        process?.terminate()
        connection?.cancel(atOnce: quitting)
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
        if case .shared(let agent) = engine {
            let ask = ProtocolTurn.Ask(text: text, intro: intro, session: session, access: access, model: model, folder: folder,
                                       readable: AgentChatTurn.folders(of: files + reading), spent: sessionDollars)
            queue.async { [weak self] in self?.converse(agent, ask, task: task, begun: begun) }
            return
        }
        queue.async { [weak self, tool] in
            let result = Self.run(engine, tool: tool, arguments: arguments, input: input, folder: folder, started: { process in
                DispatchQueue.main.async { self?.process = process; if self?.stopped == true { process.terminate() } }
            }, progress: { turn in
                DispatchQueue.main.async { if self?.started == begun { self?.turn = turn } }
            })
            DispatchQueue.main.async { self?.finish(result.turn, error: result.error, task: task, engine: engine, begun: begun) }
        }
    }

    /// A turn over the Agent Client Protocol. Called off the main thread.
    private func converse(_ agent: ProtocolAgent, _ ask: ProtocolTurn.Ask, task: ScheduledTask, begun: Date) {
        func onMain(_ work: @escaping (AgentChat) -> Void) {
            DispatchQueue.main.async { [weak self] in if let self, self.started == begun { work(self) } }
        }
        let result: (turn: AgentChatTurn, error: String?)
        if let tool = tool ?? TestHooks.chatTool ?? ToolPath.find(agent.binary) {
            result = ProtocolTurn.run(agent, tool: tool, ask: ask, events: .init(
                started: { connection in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.started == begun, !self.stopped else { return connection.cancel() }
                        self.connection = connection
                    }
                },
                progress: { turn in onMain { $0.turn = turn } },
                models: { models in onMain { $0.offered = models } },
                asked: { ask in onMain { $0.wants(ask, for: task) } }))
        } else {
            result = (AgentChatTurn(), "\(agent.title) isn't installed.")
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.connection = nil
            self.asking = []
            self.allowsRest = false
            if result.turn.session != ask.session { self.sessionDollars = 0 }
            self.sessionDollars += result.turn.dollars ?? 0
            self.finish(result.turn, error: result.error, task: task, engine: .shared(agent), begun: begun)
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
        if turn.forgot, message.problem == nil { message.problem = "\(engine.title) couldn't pick up the earlier conversation, so it began a new one." }
        if message.text.isEmpty, message.problem == nil, message.work.isEmpty, message.proposal == nil { message.problem = "\(engine.title) didn't answer." }
        messages.append(message)
        if messages.count > Self.kept { messages.removeFirst(messages.count - Self.kept) }
        unread = !AgentChats.shared.isShowing(agent)
        // What you wrote meanwhile goes next, unless you stopped it or it failed: then it's
        // yours to send again.
        let goesOn = !stopped && turn.failure == nil && error == nil
        if !goesOn { returnQueued() }
        save()
        if Self.announces(unread: unread, appActive: NSApp?.isActive ?? true, stopped: stopped,
                          testing: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil) {
            Self.announce(message, from: task)
        }
        if !message.text.isEmpty {
            Journal.record(.chat, project: task.project, "\(task.name) answered: \(ScheduledGitHub.line(message.text, limit: 160))")
        }
        if goesOn { sendQueued(to: task) }
    }

    /// Whether an answer gets a macOS notification: only one you haven't seen, that you didn't
    /// stop yourself, while Tellurion isn't the app in front. In the app, the sidebar says so.
    static func announces(unread: Bool, appActive: Bool, stopped: Bool, testing: Bool) -> Bool {
        unread && !appActive && !stopped && !testing
    }

    /// One notification per agent: a newer answer takes the older one's place.
    private static func announce(_ message: AgentChatMessage, from task: ScheduledTask) {
        announce(message.problem != nil && message.text.isEmpty ? "\(task.name) couldn't answer" : "\(task.name) answered",
                 AgentChats.plain(message.text.isEmpty ? message.problem ?? "" : message.text, limit: 160), from: task)
    }

    private static func announce(_ title: String, _ body: String, from task: ScheduledTask) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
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
    static func run(_ engine: AgentChatEngine, tool: String? = nil, arguments: [String], input: Data, folder: String,
                    started: (Process) -> Void, progress: @escaping (AgentChatTurn) -> Void) -> (turn: AgentChatTurn, error: String?) {
        var turn = AgentChatTurn()
        guard let tool = tool ?? TestHooks.chatTool ?? ToolPath.find(engine.rawValue) else { return (turn, "\(engine.title) isn't installed.") }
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
        // Closed when it's done, not when the thread is: an experiment runs its agents on one.
        defer { for pipe in [out, err] { try? pipe.fileHandleForReading.close() } }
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
            if changed, Date().timeIntervalSince(shown) > AgentChatTurn.pause(size: turn.size) {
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
