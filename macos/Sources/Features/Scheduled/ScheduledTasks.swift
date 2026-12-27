#if os(macOS)
import AppKit
import os

/// Starts scheduled tasks when they're due, and remembers how each run went.
///
/// One timer for the whole app, once a minute, and only while a task is switched on. The
/// clock tasks are a few date comparisons; GitHub is asked at most every five minutes per
/// task, off the main thread.
final class ScheduledTasks: ObservableObject {
    static let shared = ScheduledTasks()

    /// Seconds between looks at the clock.
    static let tick: TimeInterval = 60
    /// Seconds between looks at GitHub for one task.
    static let gitHubGap: TimeInterval = 5 * 60
    /// How many scheduled sessions may be open at once.
    static let openLimit = 4

    private static let log = StoredFile.logger("Scheduled")

    @Published private(set) var tasks: [ScheduledTask] = []
    /// A task someone else began, waiting to be finished in the editor. Only you save it.
    @Published var draft: ScheduledTask?
    /// Newest first: what the page lists. An open run always stays in it.
    @Published private(set) var runs: [ScheduledRun] = []
    /// The last change couldn't be written down: the next launch would start from the tasks as
    /// they were before it. Said on the page until a save works.
    @Published private(set) var unsaved = false

    private var store: ScheduledStore
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    /// Runs whose session is still being opened (making a worktree takes a while), by a key of
    /// their own. They count towards the limits from the moment they're asked for.
    private var starting: [UUID: Date] = [:]
    /// When each task's runs of the last days were started, by the task. The day's limit is
    /// counted from this and not from the list, which you can clear and which only holds so many.
    private var starts: [String: [Date]] = [:]
    /// The tab each running run is in.
    private var surfaces: [UUID: Weak<Ghostty.SurfaceView>] = [:]
    /// What each run's agent had been asked when the run was over.
    private var askedAtEnd: [UUID: String] = [:]
    /// The tab each standing agent's chat is in, by the agent.
    private var chats: [UUID: Weak<Ghostty.SurfaceView>] = [:]
    /// A session an agent started from its chat or one of its runs, while it's open.
    struct Worker: Identifiable {
        let id = UUID()
        let surface: Weak<Ghostty.SurfaceView>
        let title: String
    }
    private var workers: [UUID: [Worker]] = [:]
    /// The automation each agent asked for in its chat, until the user approves or dismisses it.
    @Published private(set) var proposals: [UUID: AutomationProposal] = [:]
    /// Why the last chat couldn't be started, and whose it was.
    @Published private(set) var chatProblem: (agent: UUID, message: String)?
    private var lookedAt: [UUID: Date] = [:]
    /// GitHub items there was no room to start a run for, by task and item: each is said once.
    private var waiting: Set<String> = []
    /// The look at GitHub each task is waiting on. An answer to any other is thrown away.
    private var looking: [UUID: UUID] = [:]
    private static let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.scheduled", qos: .utility)

    /// Opens a run's session: the task, its whole prompt, and what hears how it went.
    typealias Launch = (ScheduledTask, String, @escaping (Result<AgentLauncher.Started, AgentLauncher.Refusal>) -> Void) -> Void
    /// Asks GitHub what a task waits for: nil when it couldn't be asked.
    typealias Ask = (ScheduledTask, @escaping ([ScheduledGitHub.Item]?) -> Void) -> Void
    private let launch: Launch
    private let ask: Ask
    private let isOn: () -> Bool

    /// The app has one, `shared`. Tests make their own, and start and ask nothing real.
    init(store: ScheduledStore = ScheduledStore(), launch: @escaping Launch = ScheduledTasks.open, ask: @escaping Ask = ScheduledTasks.askGitHub,
         isOn: @escaping () -> Bool = { TellurionSettings.isOn(.scheduled) }) {
        self.store = store
        self.launch = launch
        self.ask = ask
        self.isOn = isOn
        tasks = store.tasks
        runs = store.runs
        starts = store.starts
    }

    /// Called at launch and whenever the tasks or the feature's switch change.
    func start() {
        // What was asked before the switch went off doesn't count, even once it's on again.
        if !isOn() { looking.keys.forEach(forgetLook) }
        let wanted = isOn() && tasks.contains(where: \.enabled)
        if wanted, timer == nil {
            let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in self?.step() }
            timer.tolerance = 10
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            // What came due while Tellurion was closed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.step() }
        } else if !wanted, let timer {
            timer.invalidate()
            self.timer = nil
        }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: VerticalTabsAgents.didChange, object: nil,
                                                              queue: .main) { [weak self] note in
                guard let surface = note.object as? Ghostty.SurfaceView else { return }
                self?.agentChanged(surface)
            }
        }
    }

    // MARK: Editing

    func save(_ task: ScheduledTask) {
        var task = task
        task.name = task.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing to run by itself: it can't be on.
        if !task.hasAutomation { task.enabled = false }
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            let old = tasks[index]
            // What the scheduler wrote down since the editor took its copy stays: saved over
            // with the copy's, an issue already answered would start a second run.
            task.anchor = old.anchor
            task.lastRun = old.lastRun
            task.seen = old.seen
            task.primed = old.primed
            // A changed time counts from now, and a changed GitHub question starts over.
            if old.trigger != task.trigger || old.enabled != task.enabled {
                task.anchor = Date()
                forgetLook(task.id)
            }
            if old.trigger != task.trigger || old.folder != task.folder {
                task.seen = []
                task.primed = false
                forgetLook(task.id)
            }
            tasks[index] = task
        } else {
            task.anchor = Date()
            tasks.append(task)
        }
        // Saved with an automation: what it asked for is settled, one way or the other.
        if task.hasAutomation { proposals[task.id] = nil }
        persist()
        StandingAgents.prepare(task)
        start()
    }

    // MARK: Proposals

    /// The standing agent whose chat is in `surface`.
    func agent(chattingIn surface: Ghostty.SurfaceView) -> ScheduledTask? {
        guard let id = chats.first(where: { $0.value.value === surface })?.key else { return nil }
        return tasks.first { $0.id == id && $0.isAgent }
    }

    /// Keeps what an agent asked for, in place of anything it asked for before.
    func propose(_ proposal: AutomationProposal) {
        guard tasks.contains(where: { $0.id == proposal.agent && $0.isAgent }) else { return }
        proposals[proposal.agent] = proposal
    }

    func dismissProposal(of agent: UUID) {
        proposals[agent] = nil
    }

    /// The user approved it. With a project to work in it is saved and on; without one, the
    /// agent comes back as it would be, for the form, where the user chooses the project.
    func approveProposal(of agent: UUID) -> ScheduledTask? {
        guard let proposal = proposals[agent], let task = tasks.first(where: { $0.id == agent }) else { return nil }
        let applied = proposal.applied(to: task)
        guard applied.problem == nil else { return applied }
        save(applied)
        return nil
    }

    /// The task whose run is in `surface`, while that run is going.
    func task(in surface: Ghostty.SurfaceView) -> ScheduledTask? {
        if let agent = chats.first(where: { $0.value.value === surface })?.key { return tasks.first { $0.id == agent } }
        guard let id = surfaces.first(where: { $0.value.value === surface })?.key,
              let run = runs.first(where: { $0.id == id }) else { return nil }
        return tasks.first { $0.id == run.task }
    }

    // MARK: Workers

    /// A session `agent` just started is one of its workers until its tab closes.
    func addWorker(_ surface: Ghostty.SurfaceView, title: String, of agent: UUID) {
        workers[agent, default: []].append(Worker(surface: Weak(surface), title: title))
        objectWillChange.send()
    }

    /// The agent's workers that are still open, oldest first.
    func workers(of agent: UUID) -> [Worker] {
        (workers[agent] ?? []).filter { worker in worker.surface.value.map { TerminalWindows.controller(for: $0) != nil } ?? false }
    }

    // MARK: Chats

    /// The tab a standing agent's chat is in, while it's open.
    func chatSurface(for agent: UUID) -> Ghostty.SurfaceView? {
        guard let surface = chats[agent]?.value, TerminalWindows.controller(for: surface) != nil else { return nil }
        return surface
    }

    /// Goes to the agent's chat, starting it if there's none: a session of its own agent in
    /// its project, told who it is and what it remembers. Only ever started by you, never on
    /// a schedule, and it isn't one of the agent's runs.
    ///
    /// An agent whose program can run a turn without a terminal chats in a pane of the window
    /// (`AgentChats`), so nothing is opened or switched; `inTab` asks for the terminal anyway.
    func chat(_ id: UUID, inTab: Bool = false) {
        if let task = tasks.first(where: { $0.id == id }), AgentChats.inPane(task) {
            // One that can't be started in a terminal has nowhere else to chat.
            let only = StartableAgent.named(task.agent) == nil
            if only || !inTab, let window = SidebarPages.frontHost?.window ?? (only ? TerminalWindows.front?.window ?? TerminalWindows.all.first?.window : nil) {
                if chatProblem != nil { chatProblem = nil }
                AgentChats.shared.open(task, over: window)
                return
            }
            if only {
                chatProblem = (id, "\(task.name) chats in a terminal window. Open one first.")
                return
            }
        }
        if let surface = chatSurface(for: id) {
            TerminalWindows.show(surface)
            return
        }
        guard let task = tasks.first(where: { $0.id == id }), task.isAgent else { return }
        chatProblem = nil
        // Its folder, with its purpose and memory files, is where a chat without a project works.
        StandingAgents.prepare(task)
        AgentLauncher.start(name: task.name, agent: task.agent, prompt: StandingAgents.chatPrompt(for: task), folder: task.workFolder,
                            worktree: false, dollars: task.dollars, profile: task.ownProfile) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let refusal):
                self.chatProblem = (id, refusal.message)
            case .success(let started):
                self.chats[id] = Weak(started.surface)
                Journal.record(.chat, project: task.project, "You opened a chat with \(task.name)")
                self.objectWillChange.send()
                TerminalWindows.show(started.surface)
                Self.log.notice("Started a standing agent's chat (\(task.agent, privacy: .public))")
            }
        }
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        guard var task = tasks.first(where: { $0.id == id }), task.enabled != enabled, task.hasAutomation || !enabled else { return }
        task.enabled = enabled
        save(task)
    }

    func setCare(_ care: Bool, for id: UUID) {
        guard var task = tasks.first(where: { $0.id == id }), task.care != care else { return }
        task.care = care
        save(task)
    }

    /// Starts a run of the agent on something it suggested: the suggestion is this run's job.
    func start(_ suggestion: StandingAgentCare.Suggestion, of id: UUID) {
        guard var task = tasks.first(where: { $0.id == id }) else { return }
        task.prompt = suggestion.text
        begin(task, why: "Suggestion", item: nil, byHand: true)
        StandingAgentCare.shared.dismiss(suggestion, of: task)
    }

    func remove(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        forgetLook(id)
        chats[id] = nil
        AgentChats.shared.forget(id)
        proposals[id] = nil
        persist()
        start()
    }

    /// A run whose tab is still open stays on the list: the tab is its agent's until it closes.
    func clearRuns() {
        runs = Self.cleared(runs) { surface(for: $0) != nil }
        persist()
    }

    static func cleared(_ runs: [ScheduledRun], open: (ScheduledRun) -> Bool) -> [ScheduledRun] {
        runs.filter { $0.state == .started || open($0) }
    }

    /// Starts it now, whatever its schedule says.
    func runNow(_ id: UUID, now: Date = Date()) {
        guard let task = tasks.first(where: { $0.id == id }), task.hasAutomation else { return }
        begin(task, why: "Run now", item: nil, byHand: true, now: now)
    }

    func surface(for run: ScheduledRun) -> Ghostty.SurfaceView? {
        guard let surface = surfaces[run.id]?.value, TerminalWindows.controller(for: surface) != nil else { return nil }
        return surface
    }

    /// Writes everything down, with whatever couldn't be before.
    func persist() {
        store.tasks = tasks
        store.runs = runs
        store.starts = starts
        let saved = store.save()
        if unsaved == saved { unsaved = !saved }
    }

    // MARK: The clock

    func step(now: Date = Date()) {
        guard isOn() else { return }
        sweep()
        for task in tasks where task.enabled {
            if task.trigger.kind.isGitHub {
                look(task, now: now)
                continue
            }
            switch task.clock(now: now) {
            case .wait:
                break
            case .skip:
                moveOn(task.id, now: now)
                record(task, why: task.trigger.summary(), state: .notStarted, note: "Tellurion wasn't open at the time.", now: now)
            case .run:
                moveOn(task.id, now: now)
                begin(task, why: task.trigger.summary(), item: nil, now: now)
            }
        }
        StandingAgentCare.shared.step(tasks, now: now)
    }

    private func moveOn(_ id: UUID, now: Date) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].anchor = now
        persist()
    }

    /// Runs whose tab has gone are over.
    private func sweep() {
        var changed = false
        for index in runs.indices where runs[index].state == .started {
            if surface(for: runs[index]) == nil {
                runs[index].state = .closed
                surfaces[runs[index].id] = nil
                changed = true
            }
        }
        if changed { persist() }
        let gone = chats.filter { $0.value.value == nil || chatSurface(for: $0.key) == nil }.map(\.key)
        if !gone.isEmpty {
            gone.forEach { chats[$0] = nil }
            objectWillChange.send()
        }
        // Workers whose tabs have closed.
        let before = workers.values.reduce(0) { $0 + $1.count }
        for agent in workers.keys { workers[agent] = workers(of: agent) }
        workers = workers.filter { !$0.value.isEmpty }
        if workers.values.reduce(0, { $0 + $1.count }) != before { objectWillChange.send() }
    }

    // MARK: GitHub

    private func look(_ task: ScheduledTask, now: Date) {
        guard looking[task.id] == nil, now.timeIntervalSince(lookedAt[task.id] ?? .distantPast) >= Self.gitHubGap,
              ScheduledGitHub.arguments(for: task.trigger) != nil else { return }
        let look = UUID()
        looking[task.id] = look
        lookedAt[task.id] = now
        ask(task) { [weak self] items in self?.looked(task.id, look: look, items: items) }
    }

    /// The answer the task waits on, if any, is to a question that no longer stands: it's
    /// asked again at the next tick.
    private func forgetLook(_ id: UUID) {
        looking[id] = nil
        lookedAt[id] = nil
    }

    private static func askGitHub(_ task: ScheduledTask, done: @escaping ([ScheduledGitHub.Item]?) -> Void) {
        guard let arguments = ScheduledGitHub.arguments(for: task.trigger) else { return done(nil) }
        let folder = task.folder, kind = task.trigger.kind
        let needsDefault = kind == .failedRun && task.trigger.branch.isEmpty
        queue.async {
            var items: [ScheduledGitHub.Item]?
            if let gh = SetupChecks.locate("gh") {
                var branch: String?
                var ready = true
                if needsDefault {
                    let answer = GitHubPulls.run(gh, ["repo", "view", "--json", "defaultBranchRef", "--jq", ".defaultBranchRef.name"], in: folder)
                    branch = answer.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    ready = answer.status == 0 && !(branch ?? "").isEmpty
                }
                if ready {
                    let listed = GitHubPulls.run(gh, arguments, in: folder)
                    if listed.status == 0 { items = ScheduledGitHub.items(listed.output, kind: kind, defaultBranch: branch) }
                }
            }
            DispatchQueue.main.async { done(items) }
        }
    }

    /// `items` is nil when GitHub couldn't be asked (no `gh`, not signed in, no network): the
    /// task waits for the next look as it was.
    private func looked(_ id: UUID, look: UUID, items: [ScheduledGitHub.Item]?) {
        guard looking[id] == look else { return }
        looking[id] = nil
        guard isOn(), let items, let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].enabled else { return }
        let decided = ScheduledGitHub.decide(items, seen: tasks[index].seen, primed: tasks[index].primed)
        tasks[index].seen = decided.seen
        tasks[index].primed = true
        persist()
        let task = tasks[index]
        for item in decided.start {
            let key = "\(id.uuidString)/\(item.id)"
            // No room for it now: it's new again at the next look, and that's said once.
            if begin(task, why: item.title, item: item, quietly: waiting.contains(key)) == .full {
                tasks[index].seen.removeAll { $0 == item.id }
                waiting.insert(key)
            } else {
                waiting.remove(key)
            }
        }
        if tasks[index].seen != decided.seen { persist() }
    }

    // MARK: Running

    /// Why no run may start right now, or nil.
    static func refusal(_ task: ScheduledTask, starts: [Date], open: Int, now: Date = Date(),
                        calendar: Calendar = .current) -> String? {
        if let problem = task.problem { return problem }
        if open >= openLimit { return "\(openLimit) scheduled sessions are already open." }
        let today = starts.filter { calendar.isDate($0, inSameDayAs: now) }.count
        if today >= ScheduledTask.runsADay { return "It has already run \(ScheduledTask.runsADay) times today." }
        return nil
    }

    private static func open(_ task: ScheduledTask, prompt: String,
                             done: @escaping (Result<AgentLauncher.Started, AgentLauncher.Refusal>) -> Void) {
        AgentLauncher.start(name: task.name, agent: task.agent, prompt: prompt, folder: task.folder,
                            worktree: task.worktree, dollars: task.dollars, profile: task.ownProfile, done: done)
    }

    /// How asking for a run went: its session is being opened, something about the task is in
    /// the way, or one of the limits is.
    private enum Asked { case opening, refused, full }

    /// `byHand` is a run you asked for yourself, which the task's own switch doesn't stop.
    @discardableResult
    private func begin(_ task: ScheduledTask, why: String, item: ScheduledGitHub.Item?, byHand: Bool = false,
                       quietly: Bool = false, now: Date = Date()) -> Asked {
        sweep()
        let key = task.id.uuidString, open = runs.filter { $0.state == .started }.count + starting.count
        if let refusal = Self.refusal(task, starts: starts[key] ?? [], open: open, now: now) {
            if !quietly { record(task, why: why, state: .notStarted, note: refusal, now: now) }
            return task.problem == nil ? .full : .refused
        }
        let start = UUID()
        starting[start] = now
        starts = ScheduledStore.recent(starts, now: now)
        starts[key, default: []].append(now)
        launch(task, StandingAgents.prompt(for: task, item: item)) { [weak self] result in
            guard let self else { return }
            // Its place goes to the run recorded below, or is free again.
            self.starting[start] = nil
            switch result {
            case .failure(let refusal):
                if let index = self.starts[key]?.firstIndex(of: now) { self.starts[key]?.remove(at: index) }
                self.record(task, why: why, state: .notStarted, note: refusal.message, now: now)
            case .success(let started):
                // Switched off or deleted while its worktree was being made: it doesn't run.
                let current = self.tasks.first { $0.id == task.id }
                guard self.isOn(), let current, byHand || current.enabled else {
                    if let index = self.starts[key]?.firstIndex(of: now) { self.starts[key]?.remove(at: index) }
                    TerminalWindows.close(started.surface)
                    let note = current == nil ? "The task was deleted before its session opened." : "Scheduling was switched off before its session opened."
                    self.record(task, why: why, state: .notStarted, branch: started.branch, folder: started.folder, note: note, now: now)
                    return
                }
                if let index = self.tasks.firstIndex(where: { $0.id == task.id }) { self.tasks[index].lastRun = Date() }
                let run = self.record(task, why: why, state: .started, branch: started.branch, folder: started.folder, now: now)
                self.surfaces[run.id] = Weak(started.surface)
                self.closeFinished(before: run)
                Journal.record(.run, project: task.project, "\(task.name) started a run (\(why)): \(task.prompt)")
                Self.log.notice("Started a scheduled task (\(task.agent, privacy: .public))")
            }
        }
        return .opening
    }

    @discardableResult
    private func record(_ task: ScheduledTask, why: String, state: ScheduledRun.State, branch: String? = nil,
                        folder: String? = nil, note: String = "", now: Date) -> ScheduledRun {
        let run = ScheduledRun(task: task.id, name: task.name, date: now, why: why, state: state, branch: branch,
                               folder: folder ?? task.folder, note: note)
        runs.insert(run, at: 0)
        runs = ScheduledStore.trimmed(runs)
        persist()
        return run
    }

    /// A scheduled session's agent said something: its run is over when its turn is.
    private func agentChanged(_ surface: Ghostty.SurfaceView) {
        // A chat's state is shown beside its agent.
        if chats.contains(where: { $0.value.value === surface }) { objectWillChange.send() }
        // And a worker's under it.
        if workers.values.contains(where: { $0.contains { $0.surface.value === surface } }) { objectWillChange.send() }
        guard let id = surfaces.first(where: { $0.value.value === surface })?.key,
              let index = runs.firstIndex(where: { $0.id == id }), runs[index].state == .started,
              let info = VerticalTabsAgents.shared.info(for: surface) else { return }
        switch info.activity {
        case .done:
            runs[index].state = .finished
            Journal.record(.run, project: (runs[index].folder as NSString).lastPathComponent, "\(runs[index].name)'s run finished (\(runs[index].why))")
            AgentControl.shared.leave(Self.finished(runs[index]), agent: "Scheduled",
                                      project: (runs[index].folder as NSString).lastPathComponent, surface: surface)
        case .failed:
            runs[index].state = .failed
            runs[index].note = "Its agent reported an error."
            Journal.record(.failed, project: (runs[index].folder as NSString).lastPathComponent, "\(runs[index].name)'s run stopped on an error (\(runs[index].why))")
        case .working, .ready, .needsPermission, .needsInput:
            return
        }
        // A finished run's tab stays the agent's for `tellurion remember` until it closes.
        persist()
        askedAtEnd[id] = info.task ?? ""
        // Saved now, in case the tab is closed by hand; the agent writes its record's last lines
        // a moment after it says it's done.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak surface] in
            guard let self, let surface else { return }
            self.saveResults(of: id, in: surface) { _ in }
        }
    }

    // MARK: Results

    /// Writes down what a finished run came to. `then` hears whether it's on disk.
    private func saveResults(of id: UUID, in surface: Ghostty.SurfaceView, then: @escaping (Bool) -> Void) {
        guard let index = runs.firstIndex(where: { $0.id == id }), runs[index].state == .finished || runs[index].state == .failed else {
            return then(false)
        }
        let info = VerticalTabsAgents.shared.info(for: surface)
        // Codex on another host has a line of its own to come back with; that isn't kept.
        if let info, info.veniceModel == nil, info.localCodex == nil {
            runs[index].kind = info.kind == .claude ? "claude" : info.kind == .codex ? "codex" : nil
            runs[index].session = info.kind == .codex ? info.codexSessionID
                : info.transcriptPath.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
        }
        let run = runs[index]
        let ending = RunResults.Ending(
            agent: info?.name ?? "unknown", transcript: info?.transcriptPath,
            resume: run.resumeLine?.trimmingCharacters(in: .whitespacesAndNewlines), screen: surface.cachedScreenContents.get())
        Self.queue.async {
            let saved = RunResults.save(run, ending)
            DispatchQueue.main.async {
                if saved, let index = self.runs.firstIndex(where: { $0.id == id }) {
                    self.runs[index].saved = true
                    self.persist()
                }
                then(saved)
            }
        }
    }

    /// The task's next run has started: the tabs of the ones before it that are over close,
    /// each once its results are saved, unless you're using it or it still has something going.
    private func closeFinished(before run: ScheduledRun) {
        for old in runs where old.task == run.task && old.id != run.id && (old.state == .finished || old.state == .failed) {
            guard let surface = surface(for: old) else { continue }
            let tab = tab(of: old, in: surface)
            TestHooks.note("finished run's tab: \(tab)")
            guard tab.mayClose else { continue }
            let agent = MainActor.assumeIsolated { surface.surfaceModel?.foregroundPID }.flatMap(Int32.init(exactly:))
            Self.queue.async { [weak self, weak surface] in
                let processes = ProcessProbe.userPIDs().compactMap(ProcessProbe.bsdInfo)
                let running = agent.map { RunResults.isRunningSomething(agent: $0, processes: processes) }
                TestHooks.note("finished run's agent is running something: \(String(describing: running))")
                // Not known counts as yes.
                guard running == false else { return }
                DispatchQueue.main.async {
                    guard let self, let surface else { return }
                    self.saveResults(of: old.id, in: surface) { saved in
                        // Asked again: you may have come to it in the meantime.
                        guard saved, self.surface(for: old) === surface, self.tab(of: old, in: surface).mayClose else { return }
                        TerminalWindows.close(surface)
                        self.surfaces[old.id] = nil
                        self.askedAtEnd[old.id] = nil
                        self.objectWillChange.send()
                        Self.log.notice("Closed a finished run's tab; its results are saved")
                    }
                }
            }
        }
    }

    private func tab(of run: ScheduledRun, in surface: Ghostty.SurfaceView) -> RunResults.Tab {
        let window = surface.window, controller = TerminalWindows.controller(for: surface)
        return RunResults.Tab(
            idle: AgentInbox.readiness(of: surface, anyAgent: true) == .ready,
            takenOver: surface.lastTyped != nil || (VerticalTabsAgents.shared.info(for: surface)?.task ?? "") != askedAtEnd[run.id],
            onShow: window == nil || window?.tabGroup == nil || window?.tabGroup?.selectedWindow === window,
            split: controller?.surfaceTree.count != 1,
            needed: !AgentInbox.shared.waiting(for: surface).isEmpty || LocalhostSessions.shared.session(for: surface) != nil,
            running: false,
            panes: controller.map(Self.hasPanes) ?? true)
    }

    /// Something of yours is open beside the terminal, or an editor you closed is kept behind it.
    static func hasPanes(_ controller: BaseTerminalController) -> Bool {
        EditorPanel.shared.isOpened(in: controller) || VisualFixPanel.shared.isVisible(controller) || ReviewPane.shared.isVisible(controller)
            || SimulatorPane.shared.isVisible(controller) || CommandBlocksPanel.shared.isVisible(controller)
    }

    /// The file with what a run came to, while it's there.
    func results(of run: ScheduledRun) -> URL? {
        guard run.saved == true else { return nil }
        return RunResults.saved(for: run)
    }

    /// Goes on with a run whose tab has closed: its agent's session, in a new tab.
    func resume(_ run: ScheduledRun) {
        guard let line = run.resumeLine, FileManager.default.fileExists(atPath: run.folder),
              let ghostty = (NSApp.delegate as? AppDelegate)?.ghostty else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = run.folder
        config.initialInput = line
        TerminalWindows.newTerminal(ghostty, from: nil, config: config, title: run.name)
    }

    /// The note left when a run's agent is done.
    static func finished(_ run: ScheduledRun) -> String {
        run.why == "Run now" ? "\(run.name) finished." : "\(run.name) finished (\(run.why))."
    }

    /// The feature was switched off in Settings.
    func turnedOff() {
        draft = nil
        AgentToolWindows.close(id: ScheduledWindow.windowID)
        AgentToolWindows.close(id: StandingAgentsWindow.windowID)
    }

    #if TELLURION_TEST_HOOKS
    /// Test-only: a task for scripts, started at once in a plain terminal.
    func testRun(name: String, prompt: String, folder: String, character: String? = nil, purpose: String = "") {
        var task = ScheduledTask(name: name, folder: folder, prompt: prompt)
        task.agent = "terminal"
        task.worktree = false
        task.character = character
        task.purpose = purpose
        save(task)
        begin(task, why: "Run now", item: nil, byHand: true)
    }

    /// The first agent's chat in the window. A test's agent runs on a plain terminal, so it's
    /// put on Claude Code first (`TELLURION_TEST_CHAT` stands in for the program).
    func testPane(say text: String) {
        guard var task = tasks.first(where: \.isAgent) else { return }
        // "hermes" alone puts the agent on Hermes, whose chat is read differently.
        let engine = text == "hermes" ? "hermes" : AgentChats.inPane(task) ? task.agent : "claude"
        if task.agent != engine {
            task.agent = engine
            save(task)
        }
        if text == "hermes" { return }
        AgentChats.shared.open(task, over: SidebarPages.frontHost?.window ?? TerminalWindows.front?.window)
        // "new" alone starts a new chat, as the menu does.
        if text == "new" { return AgentChats.shared.chat(for: task).clear() }
        if text == "stop" { return AgentChats.shared.stopAll() }
        // Written and not sent, as if you had typed it and looked away.
        if text == "draft" { AgentChats.shared.chat(for: task).draft = ""; return }
        if text.hasPrefix("draft ") { AgentChats.shared.chat(for: task).draft = String(text.dropFirst(6)); return }
        // Said while it is working, it waits its turn, as Return does in the message box.
        let chat = AgentChats.shared.chat(for: task)
        if chat.busy { return chat.queue(text) }
        if !text.isEmpty { chat.send(text, to: task) }
    }
    #endif
}
#endif
