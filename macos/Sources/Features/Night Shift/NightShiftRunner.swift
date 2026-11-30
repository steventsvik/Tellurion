#if os(macOS)
import AppKit
import Combine
import UserNotifications
import os

/// Which agent takes a task. Pure, so the choice can be checked on its own.
enum NightShiftAgents {
    /// A plan's limit counts as used up from here: starting a long task on the last few
    /// percent only gets it cut off.
    static let fullAt = 95.0

    /// The agents whose plan has no room left, from the usage the sidebar shows, and when
    /// the first of them gets room again.
    static func full(_ entries: [UsageEntry], now: Date) -> (kinds: Set<VerticalTabAgentKind>, until: Date?) {
        var kinds = Set<VerticalTabAgentKind>()
        var until: Date?
        for entry in entries {
            let exhausted = entry.windows.filter { window in
                // A window that has already reset is only stale, not full.
                window.usedPercent >= fullAt && (window.resetsAt.map { $0 > now } ?? true)
            }
            guard !exhausted.isEmpty else { continue }
            kinds.insert(entry.agent)
            // This agent is free again when the last of its full windows resets.
            if let reset = exhausted.compactMap(\.resetsAt).max() {
                until = until.map { min($0, reset) } ?? reset
            }
        }
        return (kinds, until)
    }

    /// The agent for a task: the one chosen, or with "best", the one the race record favours
    /// for this kind of task, then Claude Code, then Codex. One with no room in its plan is
    /// passed over when the choice is open, and gives nil (hold the task) when it isn't.
    static func choose(_ setting: NightShift.Agent, advised: String?, installed: [VerticalTabAgentKind],
                       full: Set<VerticalTabAgentKind>) -> VerticalTabAgentKind? {
        let free = installed.filter { !full.contains($0) }
        switch setting {
        case .claude: return free.contains(.claude) ? .claude : nil
        case .codex: return free.contains(.codex) ? .codex : nil
        case .best:
            if let advised, let kind = free.first(where: { $0.rawValue == advised }) { return kind }
            return [VerticalTabAgentKind.claude, .codex].first(where: free.contains)
        }
    }
}

/// Runs a night shift: starts each task's agent in its own worktree, watches it, runs the
/// project's check when it finishes, and writes down how each task came out.
///
/// Main thread only; git, the check and the meters run on its own queue.
final class NightShiftRunner: ObservableObject {
    static let shared = NightShiftRunner()

    /// The shift on screen: being put together, running, or the last one.
    @Published private(set) var shift: NightShift?
    /// Earlier shifts, newest first.
    @Published private(set) var history: [NightShift] = []
    /// Why nothing new is being started right now, when that's a plan's limit.
    @Published private(set) var held: String?

    /// How long an agent may sit waiting for an answer before its task is given up on.
    static let patience: TimeInterval = 10 * 60
    /// How many times a failing check goes back to the agent.
    static let checkRounds = 2

    private var store = NightShiftStore()
    private var surfaces: [UUID: Weak<Ghostty.SurfaceView>] = [:]
    private var askingSince: [UUID: Date] = [:]
    private weak var owner: BaseTerminalController?
    private var installed: [VerticalTabAgentKind] = []
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.night-shift", qos: .utility,
                                      attributes: .concurrent)
    private static let log = StoredFile.logger("NightShift")

    private init() {
        history = store.shifts
        shift = store.shifts.first
    }

    var isRunning: Bool { shift?.state == .running }

    func surface(for task: NightTask) -> Ghostty.SurfaceView? {
        guard let surface = surfaces[task.id]?.value, TerminalWindows.controller(for: surface) != nil else { return nil }
        return surface
    }

    // MARK: Starting and stopping

    /// Starts a shift on `tasks` in the repository at `root`.
    func start(root: String, tasks: [NightTask], settings: NightShift.Settings, from owner: BaseTerminalController?) {
        guard !isRunning, !tasks.isEmpty, TellurionSettings.isOn(.nightShift) else { return }
        var shift = NightShift(root: root)
        shift.tasks = tasks
        shift.settings = settings
        shift.state = .running
        shift.started = Date()
        self.shift = shift
        self.owner = owner
        surfaces = [:]
        askingSince = [:]
        held = nil
        save()
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: VerticalTabsAgents.didChange, object: nil,
                                                              queue: .main) { [weak self] note in
                guard let surface = note.object as? Ghostty.SurfaceView else { return }
                self?.agentChanged(surface)
            }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.tick() }
        HeadlessAgent.lookUp { [weak self] engines, _ in
            self?.installed = engines.map(\.kind)
            self?.step()
        }
    }

    /// Stops the shift: nothing more is started. Agents already working are left to it in
    /// their tabs, but the shift no longer follows them.
    func stop() {
        guard isRunning else { return }
        end(.stopped, because: "You stopped the shift.")
    }

    /// Takes a finished shift off the list. Its worktrees and branches stay.
    func forget(_ id: UUID) {
        guard shift?.id != id || !isRunning else { return }
        store.remove(id)
        history = store.shifts
        if shift?.id == id { shift = history.first }
    }

    /// Shows an earlier shift.
    func show(_ id: UUID) {
        guard !isRunning, let found = history.first(where: { $0.id == id }) else { return }
        shift = found
    }

    private func save() {
        guard let shift else { return }
        store.save(shift)
        history = store.shifts
    }

    private func index(of id: UUID) -> Int? { shift?.tasks.firstIndex { $0.id == id } }

    private func change(_ id: UUID, _ edit: (inout NightTask) -> Void) {
        guard var current = shift, let index = current.tasks.firstIndex(where: { $0.id == id }) else { return }
        edit(&current.tasks[index])
        shift = current
    }

    // MARK: The loop

    private func step() {
        guard let shift, shift.state == .running else { return }
        let full = NightShiftAgents.full(UsageMonitor.shared.entries, now: Date())
        var holding = false
        switch NightShiftPlan.next(shift, now: Date()) {
        case .wait:
            break
        case .finish(let why):
            end(.done, because: why)
            return
        case .start(let ids):
            for id in ids {
                // Settling one task plans again, which may already have started a later one.
                guard let index = index(of: id), self.shift?.tasks[index].state == .waiting else { continue }
                let task = shift.tasks[index]
                let wanted = shift.settings.agent
                guard wanted == .best ? !installed.isEmpty : installed.contains(where: { $0.rawValue == wanted.rawValue }) else {
                    settle(id, .failed, note: wanted == .best ? "Neither Claude Code nor Codex is installed." : "\(wanted.title) isn't installed.")
                    continue
                }
                let advised = AgentRaceScores.advice(forTask: task.text, root: shift.root)?.leader
                guard let kind = NightShiftAgents.choose(wanted, advised: advised, installed: installed, full: full.kinds) else {
                    // Installed, but its plan's limit is used up: the task waits for room.
                    holding = true
                    continue
                }
                begin(id, number: index + 1, with: kind)
            }
        }
        let message: String? = holding ? Self.holdMessage(until: full.until) : nil
        if held != message { held = message }
    }

    private static func holdMessage(until: Date?) -> String {
        guard let until else { return "Waiting: the plan's limit is used up." }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return "Waiting for the plan's limit to reset at \(formatter.string(from: until))."
    }

    private func begin(_ id: UUID, number: Int, with kind: VerticalTabAgentKind) {
        guard let shift else { return }
        change(id) {
            $0.state = .working
            $0.started = Date()
            $0.agent = kind.rawValue
        }
        save()
        let root = shift.root
        let stamp = AgentTools.timestamp()
        queue.async { [weak self] in
            let made = AgentWorktrees.create(group: "night-\(stamp)", agents: ["task-\(number)"], folder: root, stamp: stamp)
            DispatchQueue.main.async {
                guard let self, self.shift?.id == shift.id, self.isRunning else { return }
                switch made {
                case .failure(let failure):
                    self.settle(id, .failed, note: "Couldn't make its worktree: \(failure.message)")
                case .success(let records):
                    AgentWorktreeList.shared.add(records)
                    guard let record = records.first else {
                        self.settle(id, .failed, note: "Couldn't make its worktree.")
                        return
                    }
                    self.open(id, number: number, kind: kind, record: record)
                }
            }
        }
    }

    private func open(_ id: UUID, number: Int, kind: VerticalTabAgentKind, record: AgentWorktrees.Record) {
        guard let shift, let index = index(of: id) else { return }
        change(id) { $0.worktree = record }
        let check = TellurionSettings.isOn(.checks) ? ProjectChecks.shared.store.check(for: shift.root) : nil
        let text = NightShiftPrompt.prompt(for: shift.tasks[index], branch: record.branch, check: check?.command)
        let owner = self.owner ?? TerminalWindows.front
        guard let owner,
              let file = AgentTools.writePrompt(text, folder: "night-shift/prompts", name: "\(id.uuidString).md") else {
            settle(id, .failed, note: owner == nil ? "No Tellurion window was open to start it in." : "Couldn't save its prompt.")
            return
        }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = record.startFolder
        config.initialInput = AgentTools.agentCommand(kind, promptFile: file)
        AgentTrust.prepare(folder: record.path, agent: kind, worktreeOf: shift.root)
        let front = NSApp.keyWindow
        guard let surface = TerminalWindows.newTerminal(owner.ghostty, from: owner, config: config, title: "Night · \(number)") else {
            settle(id, .failed, note: "Couldn't open a tab for it.")
            return
        }
        // The window you were in stays in front.
        front?.makeKeyAndOrderFront(nil)
        surfaces[id] = Weak(surface)
        if let dollars = shift.settings.taskDollars, dollars > 0, TellurionSettings.isOn(.budgets) {
            var budget = AgentBudget()
            budget.dollars = dollars
            budget.action = .pause
            AgentBudgets.shared.setBudget(budget, for: surface)
        }
        save()
    }

    private func agentChanged(_ surface: Ghostty.SurfaceView) {
        guard let shift, shift.state == .running,
              let id = surfaces.first(where: { $0.value.value === surface })?.key,
              let index = index(of: id), let info = VerticalTabsAgents.shared.info(for: surface) else { return }
        let task = shift.tasks[index]
        switch info.activity {
        case .working, .ready:
            askingSince.removeValue(forKey: id)
        case .needsPermission, .needsInput:
            if askingSince[id] == nil { askingSince[id] = Date() }
        case .done:
            askingSince.removeValue(forKey: id)
            if task.state == .working { turnFinished(id, surface: surface, info: info) }
        case .failed:
            if task.state == .working { settle(id, .failed, note: "Its agent reported an error.") }
        }
    }

    /// Every half minute: who has been asking too long, whose tab is gone, who is at their
    /// cap, what it has all cost, and whether there is room to start more.
    private func tick() {
        guard let shift, shift.state == .running else { return }
        let now = Date()
        for task in shift.tasks where task.state == .working {
            guard let surface = surface(for: task) else {
                // Still being set up: its worktree is on the way.
                if surfaces[task.id] != nil { settle(task.id, .failed, note: "Its tab was closed.") }
                continue
            }
            let info = VerticalTabsAgents.shared.info(for: surface)
            if let since = askingSince[task.id], now.timeIntervalSince(since) >= Self.patience {
                let asked = info?.detail.map { " It asked: \($0)" } ?? ""
                settle(task.id, .needsYou, note: "It stopped to ask and nobody was there.\(asked) Its tab is still open.")
            } else if AgentBudgets.shared.status(for: surface)?.state == .paused {
                settle(task.id, .overBudget, note: "It reached the cap for one task and was frozen there. Raise its budget on its card to let it carry on.")
            } else if let path = info?.transcriptPath {
                meter(task.id, transcript: path, kind: info?.kind ?? .claude)
            }
        }
        step()
    }

    private func meter(_ id: UUID, transcript: String, kind: VerticalTabAgentKind) {
        queue.async { [weak self] in
            let usage = Self.usage(transcript: transcript, kind: kind)
            DispatchQueue.main.async {
                guard let self, let index = self.index(of: id), self.shift?.tasks[index].state.isActive == true else { return }
                self.change(id) {
                    $0.dollars = usage.spent
                    $0.tokens = usage.tokens
                }
            }
        }
    }

    /// Reads a session's transcript: off the main thread.
    private static func usage(transcript: String, kind: VerticalTabAgentKind) -> BudgetUsage {
        var meter = SessionMeter(transcript: URL(fileURLWithPath: transcript), format: kind == .codex ? .codex : .claude)
        meter.read()
        return meter.usage(BudgetPrices(codex: APIPricing.codexRates))
    }

    // MARK: A finished turn

    private func turnFinished(_ id: UUID, surface: Ghostty.SurfaceView, info: VerticalTabAgentInfo) {
        guard let shift, let index = index(of: id), let record = shift.tasks[index].worktree else { return }
        let task = shift.tasks[index]
        change(id) { $0.state = .checking }
        let check = TellurionSettings.isOn(.checks) ? ProjectChecks.shared.store.check(for: shift.root) : nil
        let log = NightShiftStore.folder.appendingPathComponent("logs/\(id.uuidString).log")
        let transcript = info.transcriptPath, kind = info.kind
        queue.async { [weak self] in
            var outcome: CheckRunner.Outcome?
            if let check {
                outcome = CheckRunner.run(command: check.command, in: record.startFolder, timeout: check.timeout, log: log)
            }
            if let outcome, let check, outcome.state != .passed, task.rounds < Self.checkRounds {
                let printed = String(decoding: CheckOutput.tail(of: log) ?? Data(), as: UTF8.self)
                let ending: CheckOutput.Ending = outcome.state == .timedOut ? .timedOut(check.timeout) : .exit(outcome.status ?? 1)
                let message = CheckOutput.failurePrompt(command: check.command, ending: ending, output: printed)
                DispatchQueue.main.async {
                    guard let self, self.isRunning, self.index(of: id) != nil else { return }
                    self.change(id) {
                        $0.state = .working
                        $0.rounds += 1
                    }
                    _ = AgentInbox.shared.deliver(message, to: surface, label: "Night shift: the check failed")
                    self.save()
                }
                return
            }
            let committed = Self.commitLeftovers(of: task, in: record)
            let stats = Self.changes(in: record)
            let usage = transcript.map { Self.usage(transcript: $0, kind: kind) }
            DispatchQueue.main.async {
                guard let self, self.index(of: id) != nil else { return }
                self.change(id) {
                    $0.files = stats.files
                    $0.added = stats.added
                    $0.removed = stats.removed
                    $0.checkPassed = outcome.map { $0.state == .passed }
                    $0.checkSummary = outcome?.summary ?? ""
                    if let usage {
                        $0.dollars = usage.spent
                        $0.tokens = usage.tokens
                    }
                }
                var note = committed ?? ""
                if stats.files == 0 { note = "It finished without changing anything." }
                self.settle(id, outcome.map { $0.state == .passed } ?? true ? .finished : .checkFailed, note: note)
            }
        }
    }

    /// Commits what the agent left uncommitted, so the branch holds all of the work. Returns
    /// a note when that couldn't be done. Off the main thread.
    private static func commitLeftovers(of task: NightTask, in record: AgentWorktrees.Record) -> String? {
        let status = AgentTools.git(["status", "--porcelain", "--untracked-files=normal"], in: record.path)
        guard status.ok, !status.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard AgentTools.git(["add", "-A"], in: record.path).ok,
              AgentTools.git(["commit", "-q", "-m", NightShiftPrompt.commitMessage(for: task)], in: record.path).ok else {
            return "Its changes aren't committed: the commit didn't go through. They're in its worktree."
        }
        return nil
    }

    /// What the branch changed since it started. Off the main thread.
    static func changes(in record: AgentWorktrees.Record, git: AgentWorktrees.Git = AgentWorktrees.house) -> (files: Int, added: Int, removed: Int) {
        var files = 0, added = 0, removed = 0
        for line in git(["diff"] + AgentTools.diffGuards + ["--numstat", record.base], record.path).output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 2)
            guard parts.count == 3 else { continue }
            files += 1
            added += Int(parts[0]) ?? 0
            removed += Int(parts[1]) ?? 0
        }
        files += git(["ls-files", "--others", "--exclude-standard"], record.path).output
            .split(whereSeparator: \.isNewline).count
        return (files, added, removed)
    }

    // MARK: Endings

    private func settle(_ id: UUID, _ state: NightTask.State, note: String = "") {
        guard index(of: id) != nil else { return }
        change(id) {
            $0.state = state
            $0.ended = Date()
            if !note.isEmpty { $0.note = note }
        }
        askingSince.removeValue(forKey: id)
        save()
        // On the next turn of the run loop: this may have been called from inside a step.
        DispatchQueue.main.async { [weak self] in self?.step() }
    }

    private func end(_ state: NightShift.State, because why: String) {
        guard var shift else { return }
        for index in shift.tasks.indices where !shift.tasks[index].state.isSettled {
            let active = shift.tasks[index].state.isActive
            shift.tasks[index].state = .stopped
            shift.tasks[index].ended = active ? Date() : nil
            shift.tasks[index].note = active
                ? "The shift was stopped while this was being worked on. Its agent's tab is still open."
                : (why.isEmpty ? "Not started." : why)
        }
        shift.state = state
        shift.ended = Date()
        self.shift = shift
        held = nil
        timer?.invalidate()
        timer = nil
        save()
        let report = NightShiftReport.markdown(shift)
        let file = Self.reportFile(shift)
        queue.async { StoredFile.write(Data(report.utf8), to: file, what: "the night shift's report", log: Self.log) }
        if state == .done { Self.notify(shift) }
    }

    static func reportFile(_ shift: NightShift) -> URL {
        NightShiftStore.folder.appendingPathComponent("reports/\(shift.id.uuidString).md")
    }

    private static func notify(_ shift: NightShift) {
        let content = UNMutableNotificationContent()
        content.title = "Night shift finished: \(shift.repoName)"
        content.body = shift.headline + "."
        let request = UNNotificationRequest(identifier: "tellurion-night-shift", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { log.error("Couldn't post the night shift's notification: \(error.localizedDescription, privacy: .public)") }
        }
    }

    // MARK: The morning

    /// Merges a task's branch into whatever is checked out in the project. A merge that
    /// doesn't go through cleanly is taken back, and `done` gets why.
    func merge(_ task: NightTask, done: @escaping (String?) -> Void) {
        guard let shift, let record = task.worktree else { return done("There's no branch for this task.") }
        let root = shift.root
        queue.async {
            var problem: String?
            let dirty = AgentTools.git(["status", "--porcelain", "--untracked-files=no"], in: root)
            if !dirty.ok || !dirty.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problem = "The project has uncommitted changes. Commit or stash them first, then merge."
            } else {
                let merged = AgentTools.git(["merge", "--no-edit", record.branch], in: root)
                if !merged.ok {
                    AgentTools.git(["merge", "--abort"], in: root)
                    let why = (merged.error.isEmpty ? merged.output : merged.error).trimmingCharacters(in: .whitespacesAndNewlines)
                    problem = "The merge had conflicts and was taken back; nothing changed.\n\n\(AgentTools.clip(why, 600))\n\nThe work is still on \(record.branch)."
                }
            }
            DispatchQueue.main.async { done(problem) }
        }
    }
}
#endif
