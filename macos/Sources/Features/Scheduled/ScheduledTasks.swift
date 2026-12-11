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
    /// Newest first.
    @Published private(set) var runs: [ScheduledRun] = []

    private var store: ScheduledStore
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    /// The tab each running run is in.
    private var surfaces: [UUID: Weak<Ghostty.SurfaceView>] = [:]
    private var lookedAt: [UUID: Date] = [:]
    private var looking: Set<UUID> = []
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.scheduled", qos: .utility)

    private init() {
        store = ScheduledStore()
        tasks = store.tasks
        runs = store.runs
    }

    /// Called at launch and whenever the tasks or the feature's switch change.
    func start() {
        let wanted = TellurionSettings.isOn(.scheduled) && tasks.contains(where: \.enabled)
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
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            let old = tasks[index]
            // A changed time counts from now, and a changed GitHub question starts over.
            if old.trigger != task.trigger || old.enabled != task.enabled { task.anchor = Date() }
            if old.trigger != task.trigger || old.folder != task.folder {
                task.seen = []
                task.primed = false
                lookedAt[task.id] = nil
            }
            tasks[index] = task
        } else {
            task.anchor = Date()
            tasks.append(task)
        }
        persist()
        start()
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        guard var task = tasks.first(where: { $0.id == id }), task.enabled != enabled else { return }
        task.enabled = enabled
        save(task)
    }

    func remove(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        lookedAt[id] = nil
        persist()
        start()
    }

    func clearRuns() {
        runs.removeAll { $0.state != .started }
        persist()
    }

    /// Starts it now, whatever its schedule says.
    func runNow(_ id: UUID) {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        begin(task, why: "Run now", item: nil)
    }

    func surface(for run: ScheduledRun) -> Ghostty.SurfaceView? {
        guard let surface = surfaces[run.id]?.value, TerminalWindows.controller(for: surface) != nil else { return nil }
        return surface
    }

    private func persist() {
        store.tasks = tasks
        store.runs = runs
        store.save()
    }

    // MARK: The clock

    private func step(now: Date = Date()) {
        guard TellurionSettings.isOn(.scheduled) else { return }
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
                record(task, why: task.trigger.summary(), state: .notStarted, note: "Tellurion wasn't open at the time.")
            case .run:
                moveOn(task.id, now: now)
                begin(task, why: task.trigger.summary(), item: nil)
            }
        }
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
    }

    // MARK: GitHub

    private func look(_ task: ScheduledTask, now: Date) {
        guard !looking.contains(task.id), now.timeIntervalSince(lookedAt[task.id] ?? .distantPast) >= Self.gitHubGap,
              let arguments = ScheduledGitHub.arguments(for: task.trigger) else { return }
        looking.insert(task.id)
        lookedAt[task.id] = now
        let id = task.id, folder = task.folder, kind = task.trigger.kind
        let needsDefault = kind == .failedRun && task.trigger.branch.isEmpty
        queue.async { [weak self] in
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
            DispatchQueue.main.async { self?.looked(id, items: items) }
        }
    }

    /// `items` is nil when GitHub couldn't be asked (no `gh`, not signed in, no network): the
    /// task waits for the next look as it was.
    private func looked(_ id: UUID, items: [ScheduledGitHub.Item]?) {
        looking.remove(id)
        guard let items, let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].enabled else { return }
        let decided = ScheduledGitHub.decide(items, seen: tasks[index].seen, primed: tasks[index].primed)
        tasks[index].seen = decided.seen
        tasks[index].primed = true
        persist()
        let task = tasks[index]
        for item in decided.start { begin(task, why: item.title, item: item) }
    }

    // MARK: Running

    /// Why no run may start right now, or nil.
    static func refusal(_ task: ScheduledTask, runs: [ScheduledRun], open: Int, now: Date = Date(),
                        calendar: Calendar = .current) -> String? {
        if let problem = task.problem { return problem }
        if open >= openLimit { return "\(openLimit) scheduled sessions are already open." }
        let today = runs.filter { $0.task == task.id && $0.state != .notStarted && calendar.isDate($0.date, inSameDayAs: now) }.count
        if today >= ScheduledTask.runsADay { return "It has already run \(ScheduledTask.runsADay) times today." }
        return nil
    }

    private func begin(_ task: ScheduledTask, why: String, item: ScheduledGitHub.Item?) {
        sweep()
        let openNow = runs.filter { $0.state == .started }.count
        if let refusal = Self.refusal(task, runs: runs, open: openNow) {
            record(task, why: why, state: .notStarted, note: refusal)
            return
        }
        guard FileManager.default.fileExists(atPath: task.folder) else {
            record(task, why: why, state: .notStarted, note: "The project's folder is gone.")
            return
        }
        let prompt = task.prompt(for: item)
        guard task.worktree else {
            open(task, why: why, prompt: prompt, folder: task.folder, branch: nil)
            return
        }
        let name = AgentWorktrees.slug(String(task.name.prefix(40)), fallback: "scheduled")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = AgentWorktrees.create(group: name, agents: [task.agent], folder: task.folder)
            DispatchQueue.main.async {
                guard let self else { return }
                switch made {
                case .failure(let failure):
                    self.record(task, why: why, state: .notStarted, note: failure.message)
                case .success(let records):
                    guard let record = records.first else { return }
                    AgentWorktreeList.shared.add(records)
                    self.open(task, why: why, prompt: prompt, folder: record.start ?? record.path, branch: record.branch)
                }
            }
        }
    }

    private func open(_ task: ScheduledTask, why: String, prompt: String, folder: String, branch: String?) {
        guard let ghostty = (NSApp.delegate as? AppDelegate)?.ghostty else {
            record(task, why: why, state: .notStarted, note: "Tellurion couldn't open a tab.")
            return
        }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = folder
        config.initialInput = AgentControl.line(agent: task.agent, prompt: prompt)
        // Whatever you were doing stays in front; the sidebar shows the new session.
        let key = NSApp.keyWindow
        let owner = TerminalWindows.all.first { $0.window === key } ?? TerminalWindows.all.first
        let shown = owner?.window?.tabGroup?.selectedWindow ?? owner?.window
        guard let surface = TerminalWindows.newTerminal(ghostty, from: owner, config: config, title: task.name) else {
            record(task, why: why, state: .notStarted, note: "Tellurion couldn't open a tab.")
            return
        }
        // The tab you were looking at stays the one shown, and the keyboard stays where it was.
        if let shown, shown !== surface.window, let group = shown.tabGroup, group.selectedWindow !== shown {
            group.selectedWindow = shown
        }
        if let key, key !== surface.window, NSApp.keyWindow !== key { key.makeKeyAndOrderFront(nil) }
        if let dollars = task.dollars, dollars > 0, TellurionSettings.isOn(.budgets) {
            AgentBudgets.shared.setBudget(AgentBudget(dollars: dollars, tokens: nil, action: .pause, since: Date()), for: surface)
        }
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index].lastRun = Date() }
        let run = record(task, why: why, state: .started, branch: branch, folder: folder)
        surfaces[run.id] = Weak(surface)
        VerticalTabs.setNeedsRefresh()
        Self.log.notice("Started a scheduled task (\(task.agent, privacy: .public))")
    }

    @discardableResult
    private func record(_ task: ScheduledTask, why: String, state: ScheduledRun.State, branch: String? = nil,
                        folder: String? = nil, note: String = "") -> ScheduledRun {
        let run = ScheduledRun(task: task.id, name: task.name, date: Date(), why: why, state: state, branch: branch,
                               folder: folder ?? task.folder, note: note)
        runs.insert(run, at: 0)
        if runs.count > ScheduledStore.kept { runs.removeLast(runs.count - ScheduledStore.kept) }
        persist()
        return run
    }

    /// A scheduled session's agent said something: its run is over when its turn is.
    private func agentChanged(_ surface: Ghostty.SurfaceView) {
        guard let id = surfaces.first(where: { $0.value.value === surface })?.key,
              let index = runs.firstIndex(where: { $0.id == id }), runs[index].state == .started,
              let info = VerticalTabsAgents.shared.info(for: surface) else { return }
        switch info.activity {
        case .done:
            runs[index].state = .finished
            AgentControl.shared.leave(Self.finished(runs[index]), agent: "Scheduled",
                                      project: (runs[index].folder as NSString).lastPathComponent, surface: surface)
        case .failed:
            runs[index].state = .failed
            runs[index].note = "Its agent reported an error."
        case .working, .ready, .needsPermission, .needsInput:
            return
        }
        persist()
    }

    /// The note left when a run's agent is done.
    static func finished(_ run: ScheduledRun) -> String {
        run.why == "Run now" ? "\(run.name) finished." : "\(run.name) finished (\(run.why))."
    }

    /// The feature was switched off in Settings.
    func turnedOff() {
        start()
        AgentToolWindows.close(id: ScheduledWindow.windowID)
    }

    #if TELLURION_TEST_HOOKS
    /// Test-only: a task for scripts, started at once in a plain terminal.
    func testRun(name: String, prompt: String, folder: String) {
        var task = ScheduledTask(name: name, folder: folder, prompt: prompt)
        task.agent = "terminal"
        task.worktree = false
        save(task)
        begin(task, why: "Run now", item: nil)
    }
    #endif
}
#endif
