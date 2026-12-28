#if os(macOS)
import AppKit
import Foundation

/// What the `tellurion` command asks the app to do for an agent: start a task or a session,
/// list its project's sessions, read one, leave the user a note, or (a standing agent's chat)
/// propose an automation of its own for the user to approve.
///
/// A request is a small file in `~/.ghostty-extreme/control/`, announced by a
/// `ghostty-extreme://control` event carrying this launch's token (see `EventToken`), so only
/// a program in one of this app's own terminals can make one; printed text can't. The app
/// answers in a reply file beside it.
///
/// What an agent can't do from here, on purpose: answer a permission prompt, change flight
/// rules or budgets, or act outside the project it runs in. Sessions it starts are ordinary
/// ones: the user's flight rules, budgets and checks apply to them as to any other.
struct AgentControlRequest: Decodable, Equatable {
    enum Action: String, Decodable { case task, session, sessions, read, send, note, ask, remember, propose }

    let id: String
    let action: Action
    /// Where the command ran.
    let cwd: String
    /// "claude", "codex" or "terminal", for a task or session.
    var agent: String?
    /// The new agent's first prompt.
    var prompt: String?
    /// A task on its own branch, in its own worktree.
    var worktree: Bool?
    /// The session to read, as `sessions` names it.
    var target: String?
    /// How many lines to read.
    var lines: Int?
    /// The note's text, the question, or the line to remember.
    var text: String?
    /// The answers a question offers.
    var options: [String]?
    /// When a proposed automation would run: "daily 09:00", "weekdays 09:00" or "every 6".
    var when: String?

    static let promptLimit = 4000
    static let noteLimit = 500
    static let agents = StartableAgent.ids + ["terminal"]
    static let optionsRange = 2...4
    static let optionLimit = 80

    /// A request id as `tellurion` makes them: `tc-<seconds>-<number>`. It names files here,
    /// so nothing else gets through.
    static func isID(_ id: String) -> Bool {
        id.range(of: #"^tc-[0-9]{1,12}-[0-9]{1,6}\z"#, options: .regularExpression) != nil
    }

    /// Why this request can't be carried out as written, or nil.
    var problem: String? {
        guard Self.isID(id) else { return "The request's id isn't one of ours." }
        guard cwd.hasPrefix("/") else { return "The request doesn't say which folder it came from." }
        switch action {
        case .task, .session:
            if let agent, !Self.agents.contains(agent) {
                return "Unknown agent \"\(agent)\". Use \(StartableAgent.ids.joined(separator: ", ")) or terminal."
            }
            if let prompt, prompt.count > Self.promptLimit {
                return "The prompt is too long (\(prompt.count) characters; the most is \(Self.promptLimit)). Put the details in a file and point to it."
            }
            if agent == "terminal", !(prompt ?? "").isEmpty { return "A terminal takes no prompt." }
        case .read:
            guard let target, !target.isEmpty else { return "Say which session to read (see `tellurion sessions`)." }
        case .send:
            guard let target, !target.isEmpty else { return "Say which session to send to (see `tellurion task status`)." }
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "The message is empty." }
            // Counted as it is pasted: one letter can carry any number of marks.
            if text.unicodeScalars.count > Self.promptLimit { return "The message is too long (the most is \(Self.promptLimit) characters). Put the details in a file and point to it." }
            // It is pasted into another agent's prompt: text only, nothing a terminal would act on.
            // Control characters come in two ranges (the higher one has its own "end of paste"),
            // and the two line separators would break the paste like a return.
            if text.unicodeScalars.contains(where: {
                ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t") || $0.value == 0x2028 || $0.value == 0x2029
            }) {
                return "The message has control characters in it. Send plain text."
            }
        case .note:
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "The note is empty." }
            if text.count > Self.noteLimit { return "The note is too long (the most is \(Self.noteLimit) characters)." }
        case .ask:
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "The question is empty." }
            if text.count > Self.noteLimit { return "The question is too long (the most is \(Self.noteLimit) characters)." }
            let options = (options ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard Self.optionsRange.contains(options.count), !options.contains(where: \.isEmpty) else {
                return "Give two to four answers to pick from."
            }
            if options.contains(where: { $0.count > Self.optionLimit }) { return "An answer is too long (the most is \(Self.optionLimit) characters)." }
            if Set(options).count != options.count { return "Two answers are the same." }
        case .remember:
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "There is nothing to remember." }
            if text.count > Self.noteLimit { return "That is too long to remember (the most is \(Self.noteLimit) characters)." }
        case .propose:
            return AutomationProposal.problem(prompt: prompt, when: when)
        case .sessions:
            break
        }
        return nil
    }
}

/// Keeps an agent from starting sessions without end: so many in a stretch of time, and so
/// many of its making open at once.
struct AgentSpawnLimit: Equatable {
    var perWindow = 6
    var window: TimeInterval = 600
    var open = 12
    private(set) var times: [Date] = []

    /// Why another can't start now, or nil (and then it's counted).
    mutating func take(openNow: Int, now: Date = Date()) -> String? {
        times.removeAll { now.timeIntervalSince($0) >= window }
        if openNow >= open {
            return "\(openNow) sessions started by agents are open already (the most is \(open)). Close some first."
        }
        if times.count >= perWindow {
            let wait = Int((window - now.timeIntervalSince(times[0])).rounded(.up))
            return "Agents have started \(perWindow) sessions in the last \(Int(window / 60)) minutes. Try again in \(max(1, wait / 60)) min."
        }
        times.append(now)
        return nil
    }
}

/// Keeps one agent from flooding another with messages.
struct AgentSendLimit: Equatable {
    var perWindow = 20
    var window: TimeInterval = 600
    private(set) var times: [Date] = []

    /// Why another can't be sent now, or nil (and then it's counted).
    mutating func take(now: Date = Date()) -> String? {
        times.removeAll { now.timeIntervalSince($0) >= window }
        if times.count >= perWindow {
            return "Agents have sent \(perWindow) messages in the last \(Int(window / 60)) minutes. Wait a little."
        }
        times.append(now)
        return nil
    }
}

/// A question an agent asked with `tellurion ask`, waiting in the sidebar for one of its answers.
struct AgentQuestion: Identifiable, Equatable {
    /// The request's id: the reply goes back under it.
    let id: String
    let agent: String
    let project: String
    let text: String
    let options: [String]
    let surface: Weak<Ghostty.SurfaceView>

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// A note an agent left for the user, shown in the sidebar until dismissed.
struct AgentNote: Identifiable, Equatable {
    let id = UUID()
    let agent: String
    let project: String
    let text: String
    let date: Date
    let surface: Weak<Ghostty.SurfaceView>

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// Projects where agents may start sessions without asking each time.
enum AgentControlConsent {
    static let key = "AgentControlProjects"

    static func isApproved(_ folder: String, defaults: UserDefaults = .standard) -> Bool {
        LocalhostCodexConsent.covers(defaults.stringArray(forKey: key) ?? [], folder: LocalhostCodexConsent.project(folder))
    }

    static func approve(_ folder: String, defaults: UserDefaults = .standard) {
        let project = LocalhostCodexConsent.project(folder)
        guard project != "/", project != NSHomeDirectory() else { return }
        var approved = defaults.stringArray(forKey: key) ?? []
        if !approved.contains(project) { approved.append(project) }
        defaults.set(approved, forKey: key)
    }
}

final class AgentControl: ObservableObject {
    static let shared = AgentControl()
    static let eventTitle = "ghostty-extreme://control"
    static var directory: URL { AgentTools.root.appendingPathComponent("control", isDirectory: true) }
    private static let log = StoredFile.logger("AgentControl")

    /// Notes agents left, newest last.
    @Published private(set) var notes: [AgentNote] = []
    /// Questions asked with `tellurion ask`, oldest first.
    @Published private(set) var questions: [AgentQuestion] = []

    private var limit = AgentSpawnLimit()
    private var sendLimit = AgentSendLimit()
    /// Sessions agents started, to count the ones still open.
    private var started: [Weak<Ghostty.SurfaceView>] = []

    private struct Announcement: Decodable { let id: String }

    private init() {
        // A command that gave up waiting leaves its request or reply behind.
        let old = Date().addingTimeInterval(-86_400)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix("tc-") {
            if let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, changed < old {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Handles a verified `ghostty-extreme://control` event from `surface`.
    func handle(body: String, from surface: Ghostty.SurfaceView) {
        guard let data = body.data(using: .utf8),
              let announced = try? JSONDecoder().decode(Announcement.self, from: data),
              AgentControlRequest.isID(announced.id) else { return }
        let file = Self.directory.appendingPathComponent("\(announced.id).json")
        defer { try? FileManager.default.removeItem(at: file) }
        // A request is a few lines; anything large isn't one.
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 64 * 1024,
              let contents = try? Data(contentsOf: file),
              let request = try? JSONDecoder().decode(AgentControlRequest.self, from: contents),
              request.id == announced.id else {
            reply(announced.id, ok: false, message: "Tellurion couldn't read the request.")
            return
        }
        guard TellurionSettings.isOn(.agentCommand) else {
            reply(request.id, ok: false, message: "This is switched off in Tellurion's Settings (\"Agents start sessions\").")
            return
        }
        if let problem = request.problem {
            reply(request.id, ok: false, message: problem)
            return
        }
        switch request.action {
        case .sessions: reply(request.id, ok: true, message: "", extra: ["sessions": sessions(around: surface)])
        case .read: read(request, from: surface)
        case .send: send(request, from: surface)
        case .note: note(request, from: surface)
        case .ask: ask(request, from: surface)
        case .remember: remember(request, from: surface)
        case .propose: propose(request, from: surface)
        case .task, .session: start(request, from: surface)
        }
    }

    func dismiss(_ note: AgentNote) {
        notes.removeAll { $0.id == note.id }
    }

    // MARK: Sessions

    /// The project a pane is in: its repository's top, or its folder.
    private static func project(of surface: Ghostty.SurfaceView) -> String? {
        surface.pwd.map { ProjectPath.canonical(LocalhostProject(folder: $0).root) }
    }

    /// The name `sessions` gives a session, and `read` takes.
    static func handle(of surface: Ghostty.SurfaceView) -> String {
        String(surface.id.uuidString.prefix(8)).lowercased()
    }

    /// The caller's project's open sessions, as rows for the reply.
    private func sessions(around caller: Ghostty.SurfaceView) -> [[String: Any]] {
        let project = Self.project(of: caller)
        var rows: [[String: Any]] = []
        for controller in VerticalTabsProjects.openControllers {
            for surface in controller.surfaceTree where Self.project(of: surface) == project {
                let info = VerticalTabsAgents.shared.info(for: surface)
                rows.append([
                    "id": Self.handle(of: surface),
                    "you": surface === caller,
                    "agent": info?.name ?? "Terminal",
                    "state": info?.activity.label ?? "",
                    "task": info?.task ?? "",
                    "branch": VerticalTabsGit.shared.info(for: surface.pwd)?.branch ?? "",
                    "folder": surface.pwd ?? "",
                ])
            }
        }
        return rows
    }

    private func read(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView) {
        let project = Self.project(of: caller)
        let target = (request.target ?? "").lowercased()
        let found = VerticalTabsProjects.openControllers.flatMap { Array($0.surfaceTree) }
            .first { Self.handle(of: $0) == target && Self.project(of: $0) == project }
        guard let found else {
            reply(request.id, ok: false, message: "No session \"\(target)\" in this project. See `tellurion sessions`.")
            return
        }
        let count = min(max(request.lines ?? 40, 1), 200)
        let lines = found.cachedVisibleContents.get().split(separator: "\n", omittingEmptySubsequences: false)
        // The screen ends in blank rows; the last lines with something on them are what was asked for.
        let trimmed = Array(lines.reversed().drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }.reversed())
        reply(request.id, ok: true, message: "", extra: ["text": trimmed.suffix(count).joined(separator: "\n")])
    }

    /// A message from one session's agent to another's in the same project. It waits until
    /// that agent is between turns, so it never lands in a permission prompt, and a session
    /// with no agent in it gets nothing: there it would be the shell's to run.
    private func send(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView) {
        let project = Self.project(of: caller)
        let target = (request.target ?? "").lowercased()
        let found = VerticalTabsProjects.openControllers.flatMap { Array($0.surfaceTree) }
            .first { Self.handle(of: $0) == target && Self.project(of: $0) == project }
        guard let found else {
            reply(request.id, ok: false, message: "No session \"\(target)\" in this project. See `tellurion task status`.")
            return
        }
        guard found !== caller else {
            reply(request.id, ok: false, message: "That is this session.")
            return
        }
        guard AgentControlConsent.isApproved(caller.pwd ?? request.cwd) else {
            reply(request.id, ok: false, message: "The user hasn't allowed agents to work with other sessions in this project yet. Tellurion asks the first time an agent starts one (`tellurion session start`).")
            return
        }
        guard let info = VerticalTabsAgents.shared.info(for: found) else {
            reply(request.id, ok: false, message: "No agent is running in \(target). A message would be typed into its shell, so it wasn't sent.")
            return
        }
        if let refusal = sendLimit.take() {
            reply(request.id, ok: false, message: refusal)
            return
        }
        let sender = VerticalTabsAgents.shared.info(for: caller)?.name ?? "A session"
        AgentInbox.shared.deliver(request.text ?? "", to: found, label: "From \(sender)", anyAgent: true)
        reply(request.id, ok: true, message: "Sent to \(info.name) (\(target)). It gets it when it's between turns.")
    }

    private func note(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView) {
        let info = VerticalTabsAgents.shared.info(for: caller)
        let folder = caller.pwd.map { ProjectPath.displayName(LocalhostProject(folder: $0).root) } ?? "Terminal"
        Journal.record(.note, project: folder, "\(info?.name ?? "Terminal") left a note: \(request.text ?? "")")
        notes.append(AgentNote(agent: info?.name ?? "Terminal", project: folder,
                               text: (request.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                               date: Date(), surface: Weak(caller)))
        // The newest few are enough; an agent in a loop shouldn't fill the sidebar.
        if notes.count > 8 { notes.removeFirst(notes.count - 8) }
        reply(request.id, ok: true, message: "Left the note in Tellurion's sidebar.")
    }

    // MARK: Questions and memory

    /// How many questions may wait at once: an agent in a loop shouldn't fill the sidebar.
    static let questionLimit = 4

    private func ask(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView) {
        guard questions.count < Self.questionLimit else {
            reply(request.id, ok: false, message: "\(Self.questionLimit) questions are already waiting on the user.")
            return
        }
        let info = VerticalTabsAgents.shared.info(for: caller)
        let standing = ScheduledTasks.shared.task(in: caller).flatMap { $0.isAgent ? $0.name : nil }
        let folder = caller.pwd.map { ProjectPath.displayName(LocalhostProject(folder: $0).root) } ?? "Terminal"
        questions.append(AgentQuestion(
            id: request.id, agent: standing ?? info?.name ?? "Terminal", project: folder,
            text: ScheduledGitHub.line(request.text ?? "", limit: AgentControlRequest.noteLimit),
            options: (request.options ?? []).map { ScheduledGitHub.line($0, limit: AgentControlRequest.optionLimit) },
            surface: Weak(caller)))
    }

    /// The user picked `option`: the command prints it and the agent carries on.
    func answer(_ question: AgentQuestion, with option: String) {
        guard let index = questions.firstIndex(of: question), question.options.contains(option) else { return }
        questions.remove(at: index)
        Journal.record(.answer, project: question.project, "\(question.agent) asked \"\(question.text)\" and you answered \"\(option)\"")
        reply(question.id, ok: true, message: "", extra: ["answer": option])
    }

    func dismiss(_ question: AgentQuestion) {
        guard let index = questions.firstIndex(of: question) else { return }
        questions.remove(at: index)
        reply(question.id, ok: false, message: "The user dismissed the question without answering.")
    }

    private func remember(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView) {
        guard let task = ScheduledTasks.shared.task(in: caller), task.isAgent else {
            reply(request.id, ok: false, message: "Only a standing agent's run or chat has a memory. Use `tellurion note` to tell the user something.")
            return
        }
        let saved = StandingAgents.remember(request.text ?? "", for: task)
        reply(request.id, ok: saved, message: saved ? "Remembered for \(task.name)'s next run." : "Tellurion couldn't write the memory file.")
    }

    /// A standing agent, in its chat, asks for an automation of its own. It is shown to the
    /// user, who approves it or not: nothing here schedules anything.
    private func propose(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView) {
        guard let task = ScheduledTasks.shared.agent(chattingIn: caller),
              let when = request.when, let trigger = AutomationProposal.trigger(from: when) else {
            reply(request.id, ok: false, message: "Only a standing agent, in its chat with the user, can propose an automation.")
            return
        }
        let prompt = (request.prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        ScheduledTasks.shared.propose(AutomationProposal(agent: task.id, prompt: prompt, trigger: trigger))
        leave("Proposes an automation (\(trigger.summary().lowercased())). Approve it on its page.", agent: task.name, project: task.project, surface: caller)
        reply(request.id, ok: true, message: "Proposed. Nothing is scheduled yet: the user approves it on \(task.name)'s page in Tellurion.")
    }

    /// A note from Tellurion itself, such as a scheduled task that finished.
    func leave(_ text: String, agent: String, project: String, surface: Ghostty.SurfaceView?) {
        Journal.record(.note, project: project, "\(agent): \(text)")
        notes.append(AgentNote(agent: agent, project: project, text: text, date: Date(), surface: Weak(surface)))
        if notes.count > 8 { notes.removeFirst(notes.count - 8) }
    }

    // MARK: Starting

    private func start(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView) {
        guard let owner = TerminalWindows.controller(of: caller.window) else {
            reply(request.id, ok: false, message: "This terminal isn't in a Tellurion window.")
            return
        }
        // An agent acts in its own project: where it runs, or the folder it was in when it asked.
        let home = caller.pwd ?? request.cwd
        guard Self.inside(request.cwd, project: LocalhostCodexConsent.project(home)) else {
            reply(request.id, ok: false, message: "Start it from inside the project this session is in.")
            return
        }
        guard AgentControlConsent.isApproved(home) else {
            ask(request, from: caller, owner: owner, home: home)
            return
        }
        launch(request, from: caller, owner: owner)
    }

    static func inside(_ folder: String, project: String) -> Bool {
        let folder = URL(fileURLWithPath: folder).resolvingSymlinksInPath().standardizedFileURL.path
        return LocalhostCodexConsent.covers([project], folder: folder)
    }

    private func ask(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView, owner: BaseTerminalController, home: String) {
        let who = VerticalTabsAgents.shared.info(for: caller)?.name ?? "A program in this terminal"
        let what = request.agent == "terminal" ? "a terminal" : "a \(StartableAgent.named(request.agent ?? "claude")?.title ?? "Claude Code") session"
        let project = ProjectPath.displayName(LocalhostCodexConsent.project(home))
        let alert = NSAlert()
        alert.messageText = "Let agents start sessions in \(project)?"
        var body = "\(who) asked to start \(what)"
        if let prompt = request.prompt, !prompt.isEmpty {
            body += " with this prompt:\n\n\(AgentTools.visible(String(prompt.prefix(400))))\(prompt.count > 400 ? "…" : "")"
        } else {
            body += "."
        }
        alert.informativeText = body + "\n\nSessions agents start follow your flight rules and budgets like any other."
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Always in This Project")
        alert.addButton(withTitle: "Don't Start")
        let answer: (NSApplication.ModalResponse) -> Void = { [weak self, weak caller, weak owner] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn, .alertSecondButtonReturn:
                if response == .alertSecondButtonReturn { AgentControlConsent.approve(home) }
                guard let caller, let owner else {
                    self.reply(request.id, ok: false, message: "The session that asked has closed.")
                    return
                }
                self.launch(request, from: caller, owner: owner)
            default:
                self.reply(request.id, ok: false, message: "Not started: you chose not to in Tellurion.")
            }
        }
        if let window = caller.window { alert.beginSheetModal(for: window, completionHandler: answer) } else { answer(alert.runModal()) }
    }

    private func launch(_ request: AgentControlRequest, from caller: Ghostty.SurfaceView, owner: BaseTerminalController) {
        // Claude Code and Codex are typed as before; the others only when they are here, so a
        // session doesn't open on "command not found".
        if let wanted = request.agent.flatMap(StartableAgent.named), wanted.id != "claude", wanted.id != "codex", !wanted.isInstalled {
            reply(request.id, ok: false, message: "\(wanted.title) isn't installed on this Mac (no `\(wanted.id)` on your PATH).")
            return
        }
        started.removeAll { $0.value == nil || $0.value?.surface == nil }
        if let refusal = limit.take(openNow: started.count) {
            reply(request.id, ok: false, message: refusal)
            return
        }
        let agent = request.agent ?? "claude"
        guard request.action == .task, request.worktree == true else {
            open(request, agent: agent, folder: request.cwd, branch: nil, from: caller, owner: owner)
            return
        }
        // Its own branch and worktree, named for what it's for. Git runs off the main thread.
        let name = AgentWorktrees.slug(String((request.prompt ?? "task").prefix(40)), fallback: "task")
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak caller, weak owner] in
            let made = AgentWorktrees.create(group: name, agents: [agent], folder: request.cwd)
            DispatchQueue.main.async {
                guard let self else { return }
                switch made {
                case .failure(let failure):
                    self.reply(request.id, ok: false, message: failure.message)
                case .success(let records):
                    guard let record = records.first, let caller, let owner else {
                        self.reply(request.id, ok: false, message: "The session that asked has closed.")
                        return
                    }
                    AgentWorktreeList.shared.add(records)
                    self.open(request, agent: agent, folder: record.start ?? record.path, branch: record.branch, from: caller, owner: owner,
                              setup: ProjectSetupApprovals.shared.command(for: record.root))
                }
            }
        }
    }

    /// The line typed into the new session: the agent, with its first prompt. A leading
    /// space keeps it out of shell history.
    static func line(agent: String, prompt: String?) -> String? {
        // Only a known agent's own command is ever typed: the name never is.
        StartableAgent.named(agent)?.line(prompt: prompt)
    }

    private func open(_ request: AgentControlRequest, agent: String, folder: String, branch: String?,
                      from caller: Ghostty.SurfaceView, owner: BaseTerminalController, setup: String? = nil) {
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = folder
        config.initialInput = ProjectSetup.line(setup: setup, then: Self.line(agent: agent, prompt: request.prompt))
        let previous = owner.focusedSurface
        let surface: Ghostty.SurfaceView?
        if request.action == .session, owner.surfaceTree.contains(caller) {
            surface = owner.newSplit(at: caller, direction: .right, baseConfig: config)
            // Whoever was typing keeps the keyboard.
            if let previous { DispatchQueue.main.async { Ghostty.moveFocus(to: previous) } }
        } else {
            surface = TerminalWindows.newTerminal(owner.ghostty, from: owner, config: config)
            // Stay with the session that asked; the sidebar shows the new one.
            owner.window?.makeKeyAndOrderFront(nil)
        }
        guard let surface else {
            reply(request.id, ok: false, message: "Tellurion couldn't open the session.")
            return
        }
        started.append(Weak(surface))
        ClassicOrchestrators.shared.agentStarted(surface.id, by: caller.id, folder: folder)
        // Started by a standing agent, from its chat or a run: it is that agent's worker.
        if let boss = ScheduledTasks.shared.task(in: caller), boss.isAgent {
            ScheduledTasks.shared.addWorker(surface, title: StandingAgents.workerTitle(request.prompt, agent: agent), of: boss.id)
        }
        VerticalTabs.setNeedsRefresh()
        Self.log.notice("An agent started a \(request.action.rawValue, privacy: .public) (\(agent, privacy: .public))")
        var extra: [String: Any] = ["session": Self.handle(of: surface), "folder": folder]
        if let branch { extra["branch"] = branch }
        reply(request.id, ok: true, message: request.action == .task ? "Started the task in a new tab." : "Started the session beside this one.",
              extra: extra)
    }

    // MARK: Replies

    private func reply(_ id: String, ok: Bool, message: String, extra: [String: Any] = [:]) {
        var body: [String: Any] = ["id": id, "ok": ok, "message": message]
        body.merge(extra) { current, _ in current }
        do {
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: body)
            try data.write(to: Self.directory.appendingPathComponent("\(id).reply.json"), options: .atomic)
        } catch {
            Self.log.error("Couldn't write a reply: \(error.localizedDescription, privacy: .public)")
        }
    }

    #if TELLURION_TEST_HOOKS
    /// Test-only: what the sheet's "Always in This Project" does, for scripts that can't click it.
    func testApprove(_ folder: String) { AgentControlConsent.approve(folder) }
    #endif
}
#endif
