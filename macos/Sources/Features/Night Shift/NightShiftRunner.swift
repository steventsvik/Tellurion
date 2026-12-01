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
    /// How long an agent has to report in after its tab opens. One that hasn't is sitting at
    /// a sign-in, trust or update prompt, or was never there.
    static let startGrace: TimeInterval = 3 * 60
    /// How long a task may go without a word from its agent (every tool it finishes is one)
    /// before it is given up on.
    static let quiet: TimeInterval = 45 * 60

    private var store = NightShiftStore()
    private var surfaces: [UUID: Weak<Ghostty.SurfaceView>] = [:]
    private var askingSince: [UUID: Date] = [:]
    /// When each task's tab was opened, and when its agent was last heard from.
    private var opened: [UUID: Date] = [:]
    private var heard: [UUID: Date] = [:]
    /// Keeps the Mac from going to sleep by itself while a shift runs.
    private var awake: NSObjectProtocol?
    /// Each task's transcript as read so far; only touched on `meterQueue`.
    private var meters: [UUID: SessionMeter] = [:]
    private let meterQueue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.night-shift-meters", qos: .utility)
    /// One merge at a time: two at once fight over the index, and one's undo undoes the other.
    private let mergeQueue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.night-shift-merge", qos: .userInitiated)
    private weak var owner: BaseTerminalController?
    private var installed: [VerticalTabAgentKind] = []
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.night-shift", qos: .utility,
                                      attributes: .concurrent)
    private static let log = StoredFile.logger("NightShift")

    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.woke()
        }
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
        opened = [:]
        heard = [:]
        meterQueue.async { [weak self] in self?.meters = [:] }
        held = nil
        save()
        // An idle Mac would otherwise sleep in the middle of the night and take the shift
        // with it. Closing the lid still sleeps it; nothing an app does prevents that.
        if awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .suddenTerminationDisabled, .automaticTerminationDisabled],
                reason: "A night shift is running")
        }
        // The one thing the shift has to tell you is that it's over.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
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

    /// Takes a finished shift off the list, with its report and its checks' logs. Its
    /// worktrees and branches stay.
    func forget(_ id: UUID) {
        guard shift?.id != id || !isRunning else { return }
        if let gone = history.first(where: { $0.id == id }) {
            let files = [Self.reportFile(gone)] + gone.tasks.map { Self.checkLog($0.id) }
            queue.async { files.forEach { StoredFile.remove($0, what: "a forgotten night shift's file", log: Self.log) } }
        }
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

    static func checkLog(_ task: UUID) -> URL {
        NightShiftStore.folder.appendingPathComponent("logs/\(task.uuidString).log")
    }

    /// Shows a shift's report in the Finder, writing it first if it isn't there (a shift cut
    /// short by quitting never got to).
    func revealReport(_ shift: NightShift) {
        let file = Self.reportFile(shift), report = NightShiftReport.markdown(shift)
        queue.async {
            if !FileManager.default.fileExists(atPath: file.path) {
                StoredFile.write(Data(report.utf8), to: file, what: "the night shift's report", log: Self.log)
            }
            DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
    }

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
        // Held with no word on when the limit resets and nobody working: there is nothing
        // to wait for, and a shift that never ends never reports.
        if holding, full.until == nil, self.shift?.tasks.contains(where: { $0.state.isActive }) == false {
            end(.done, because: "The plan's limit was used up, with no word on when it resets.")
        }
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
                // Whatever became of the shift meanwhile, a worktree that was made is listed,
                // so it can be found and removed.
                if case .success(let records) = made { AgentWorktreeList.shared.add(records) }
                guard let self, self.shift?.id == shift.id else { return }
                if case .success(let records) = made, let record = records.first {
                    self.change(id) { $0.worktree = record }
                    self.save()
                }
                guard self.isRunning else { return }
                switch made {
                case .failure(let failure):
                    self.settle(id, .failed, note: "Couldn't make its worktree: \(failure.message)")
                case .success(let records):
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
        config.initialInput = Self.command(kind, promptFile: file, unattended: shift.settings.unattended)
        AgentTrust.prepare(folder: record.path, agent: kind, worktreeOf: shift.root)
        let front = NSApp.keyWindow
        guard let surface = TerminalWindows.newTerminal(owner.ghostty, from: owner, config: config, title: "Night · \(number)") else {
            settle(id, .failed, note: "Couldn't open a tab for it.")
            return
        }
        // The window you were in stays in front.
        front?.makeKeyAndOrderFront(nil)
        surfaces[id] = Weak(surface)
        opened[id] = Date()
        if let dollars = shift.settings.taskDollars, dollars > 0, TellurionSettings.isOn(.budgets) {
            var budget = AgentBudget()
            budget.dollars = dollars
            budget.action = .pause
            AgentBudgets.shared.setBudget(budget, for: surface)
        }
        save()
    }

    /// The line that starts a task's agent. Unattended, the agent is told not to stop and
    /// ask: Claude Code skips its permission prompts, and Codex may write inside its worktree
    /// and never asks for more. Flight rules still stop what they forbid either way.
    static func command(_ kind: VerticalTabAgentKind, promptFile: URL, unattended: Bool) -> String {
        let plain = AgentTools.agentCommand(kind, promptFile: promptFile)
        guard unattended else { return plain }
        let binary = kind == .codex ? "codex" : "claude"
        let flags = kind == .codex ? "--sandbox workspace-write --ask-for-approval never" : "--dangerously-skip-permissions"
        guard plain.hasPrefix(binary + " ") else { return plain }
        return binary + " " + flags + plain.dropFirst(binary.count)
    }

    private func agentChanged(_ surface: Ghostty.SurfaceView) {
        guard let shift, shift.state == .running,
              let id = surfaces.first(where: { $0.value.value === surface })?.key,
              let index = index(of: id) else { return }
        heard[id] = Date()
        guard let info = VerticalTabsAgents.shared.info(for: surface) else { return }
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
            let cap = shift.settings.taskDollars ?? 0
            if let since = askingSince[task.id], now.timeIntervalSince(since) >= Self.patience {
                let asked = info?.detail.map { " It asked: \($0)" } ?? ""
                settle(task.id, .needsYou, note: "It stopped to ask and nobody was there.\(asked) Its tab is still open.")
            } else if AgentBudgets.shared.status(for: surface)?.state == .paused {
                settle(task.id, .overBudget, note: "It reached the cap for one task and was frozen there. Its tab is still open: raise its budget on its card to carry on with it yourself.")
            } else if cap > 0, let dollars = task.dollars, dollars >= cap {
                // Budgets is switched off, so nothing else holds it to the cap.
                let pane = surface.id
                BoardPause.queue.async { BoardPause.set(true, surfaces: [pane]) }
                settle(task.id, .overBudget, note: "It reached the cap for one task and was frozen there. Its tab is still open.")
            } else if cap > 0, task.dollars == nil, task.tokens >= Self.tokens(for: cap) {
                // Its model has no price here, so dollars can't be counted and neither the
                // cap above nor Budgets would ever stop it: the cap holds as tokens instead.
                let pane = surface.id
                BoardPause.queue.async { BoardPause.set(true, surfaces: [pane]) }
                settle(task.id, .overBudget, note: "Its model has no price Tellurion knows, so its cap was counted in tokens (\(Self.tokens(for: cap) / 1_000_000) million) and it was frozen there. Its tab is still open.")
            } else if let silence = Self.silence(opened: opened[task.id], heard: heard[task.id], hasAgent: info != nil, now: now) {
                settle(task.id, .failed, note: silence)
            } else if let path = info?.transcriptPath {
                meter(task.id, transcript: path, kind: info?.kind ?? .claude)
            }
        }
        step()
    }

    /// A dollar cap as tokens, for a model whose price isn't known: a million tokens to the
    /// dollar, which is about what an agent's mix of fresh and cached tokens costs.
    static func tokens(for dollars: Double) -> Int { Int((dollars * 1_000_000).rounded()) }

    /// The Mac slept (a closed lid; nothing an app does prevents that). The time asleep
    /// isn't time an agent kept quiet or a question went unanswered: start counting again,
    /// or every running task would be given up on at once and new ones started beside them.
    private func woke() {
        let now = Date()
        for id in opened.keys { opened[id] = now }
        for id in heard.keys { heard[id] = now }
        for id in askingSince.keys { askingSince[id] = now }
    }

    /// Why a task whose tab is open is given up on for want of a word from its agent, or nil
    /// while there's still reason to wait.
    static func silence(opened: Date?, heard: Date?, hasAgent: Bool, now: Date) -> String? {
        guard let opened else { return nil }
        if !hasAgent {
            if heard != nil { return "Its agent exited before the task was finished. Its tab is still open." }
            guard now.timeIntervalSince(opened) >= startGrace else { return nil }
            return "Its agent never reported in: it may be waiting at a sign-in, trust or update prompt, or Tellurion's hooks aren't connected to it. Its tab is still open."
        }
        guard now.timeIntervalSince(heard ?? opened) >= quiet else { return nil }
        return "Nothing was heard from its agent for \(Int(quiet / 60)) minutes. Its tab is still open."
    }

    private func meter(_ id: UUID, transcript: String, kind: VerticalTabAgentKind) {
        meterQueue.async { [weak self] in
            guard let self else { return }
            // What was read stays read: only what's new in the transcript is gone through.
            var reading = self.meters[id]
            if reading?.transcript.path != transcript {
                reading = SessionMeter(transcript: URL(fileURLWithPath: transcript), format: kind == .codex ? .codex : .claude)
            }
            guard var reading else { return }
            reading.read()
            self.meters[id] = reading
            let usage = reading.usage(BudgetPrices(codex: APIPricing.codexRates))
            DispatchQueue.main.async { [weak self] in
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
        let log = Self.checkLog(id)
        let transcript = info.transcriptPath, kind = info.kind
        queue.async { [weak self] in
            // Before the check, so what it leaves behind (coverage, a build folder) isn't
            // swept onto the branch as the agent's work.
            let swept = Self.commitLeftovers(of: task, in: record)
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
                    self.heard[id] = Date()
                    self.save()
                }
                return
            }
            let stats = Self.changes(in: record)
            let usage = transcript.map { Self.usage(transcript: $0, kind: kind) }
            DispatchQueue.main.async {
                guard let self, let index = self.index(of: id) else { return }
                // The shift ended while the check ran: the task stays as the ending left
                // it, with what is now known about it.
                guard self.isRunning, self.shift?.tasks[index].state == .checking else {
                    self.measured(id, stats: stats, usage: usage)
                    return
                }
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
                let ending = Self.ending(swept: swept, checkPassed: outcome.map { $0.state == .passed }, files: stats.files)
                self.settle(id, ending.state, note: ending.note)
            }
        }
    }

    /// What sweeping up after an agent came to: whether its branch now holds all of its
    /// work, and a word about anything left out or not committed.
    struct Swept: Equatable {
        var note: String?
        var committed = true
    }

    /// How a task whose agent is done ends. Work that couldn't be committed isn't on the
    /// branch, so the task has failed whatever its check said: a merge of that branch
    /// would bring in none of it, or only part.
    static func ending(swept: Swept, checkPassed: Bool?, files: Int) -> (state: NightTask.State, note: String) {
        guard swept.committed else { return (.failed, swept.note ?? "") }
        let note = files == 0 ? "It finished without changing anything." : swept.note ?? ""
        return (checkPassed ?? true ? .finished : .checkFailed, note)
    }

    /// Commits what the agent left uncommitted, so the branch holds all of the work: its
    /// changes to files git knows, and its new files except those that look like secrets or
    /// are very large (`NightShiftLeftovers`). The note says what was left out, or that the
    /// commit couldn't be made. Off the main thread.
    static func commitLeftovers(of task: NightTask, in record: AgentWorktrees.Record,
                                git: AgentWorktrees.Git = AgentWorktrees.house) -> Swept {
        let failed = Swept(note: "Its changes aren't committed: the commit didn't go through. They're in its worktree, "
            + "not on its branch, so there is nothing whole to merge. Commit them there, then merge the branch yourself.",
                           committed: false)
        guard git(["add", "-u"], record.path).ok else { return failed }
        // A list that couldn't be had isn't an empty one: new files would stay behind unseen.
        let listed = git(["ls-files", "--others", "--exclude-standard", "-z"], record.path)
        guard listed.ok else { return failed }
        let untracked = listed.output.split(separator: "\0").map(String.init)
        let sorted = NightShiftLeftovers.sort(untracked) { path in
            let file = (record.path as NSString).appendingPathComponent(path)
            return ((try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? NSNumber)?.intValue ?? 0
        }
        var start = 0
        while start < sorted.add.count {
            let some = Array(sorted.add[start..<min(start + 200, sorted.add.count)])
            guard git(["add", "--"] + some, record.path).ok else { return failed }
            start += 200
        }
        let left = Swept(note: NightShiftLeftovers.note(leaving: sorted.leave))
        // Exit 0: nothing is staged, so there's nothing to commit.
        if git(["diff", "--cached", "--quiet"], record.path).ok { return left }
        guard git(["commit", "-q", "-m", NightShiftPrompt.commitMessage(for: task)], record.path).ok else { return failed }
        return left
    }

    /// Fills in what a task changed and cost when it ended some other way than by finishing
    /// (set aside, at its cap, cut short): the work is still there to be looked at. Nothing
    /// is committed, as its agent may still be at it.
    private func measure(_ id: UUID) {
        guard let index = index(of: id), let task = shift?.tasks[index], let record = task.worktree else { return }
        let info = surface(for: task).flatMap { VerticalTabsAgents.shared.info(for: $0) }
        let transcript = info?.transcriptPath, kind = info?.kind ?? .claude
        queue.async { [weak self] in
            let stats = Self.changes(in: record)
            let usage = transcript.map { Self.usage(transcript: $0, kind: kind) }
            DispatchQueue.main.async { self?.measured(id, stats: stats, usage: usage) }
        }
    }

    private func measured(_ id: UUID, stats: (files: Int, added: Int, removed: Int), usage: BudgetUsage?) {
        guard index(of: id) != nil else { return }
        change(id) {
            $0.files = stats.files
            $0.added = stats.added
            $0.removed = stats.removed
            if let usage {
                $0.dollars = usage.spent ?? $0.dollars
                $0.tokens = max($0.tokens, usage.tokens)
            }
        }
        save()
        // A report already written gets what was learned since.
        if !isRunning { writeReport() }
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
        if state != .finished, state != .checkFailed { measure(id) }
        // On the next turn of the run loop: this may have been called from inside a step.
        DispatchQueue.main.async { [weak self] in self?.step() }
    }

    private func end(_ state: NightShift.State, because why: String) {
        guard var shift else { return }
        var cutShort: [UUID] = []
        for index in shift.tasks.indices where !shift.tasks[index].state.isSettled {
            let active = shift.tasks[index].state.isActive
            if active { cutShort.append(shift.tasks[index].id) }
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
        if let awake {
            ProcessInfo.processInfo.endActivity(awake)
            self.awake = nil
        }
        save()
        writeReport()
        cutShort.forEach(measure)
        if state == .done { Self.notify(shift) }
    }

    private func writeReport() {
        guard let shift else { return }
        let report = NightShiftReport.markdown(shift)
        let file = Self.reportFile(shift)
        queue.async { StoredFile.write(Data(report.utf8), to: file, what: "the night shift's report", log: Self.log) }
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
        // As the task is now, not as the row that asked last saw it.
        if let refusal = Self.mergeRefusal(index(of: task.id).map { shift.tasks[$0] } ?? task) { return done(refusal) }
        let root = shift.root, shiftID = shift.id
        mergeQueue.async { [weak self] in
            let problem = Self.merge(record.branch, into: root)
            DispatchQueue.main.async {
                if problem == nil { self?.markMerged(task.id, in: shiftID) }
                done(problem)
            }
        }
    }

    /// Why a task's branch isn't offered for merging, or nil when it is: only a task that
    /// finished has all of its work on its branch.
    static func mergeRefusal(_ task: NightTask) -> String? {
        if task.merged { return "This task's branch is already merged." }
        if task.state == .finished || task.state == .checkFailed { return nil }
        return "This task didn't finish, so its branch may not hold all of its work, and merging it could "
            + "leave changes behind in its worktree. Look at the worktree, commit what you want to keep, "
            + "then merge the branch yourself."
    }

    private func markMerged(_ task: UUID, in shiftID: UUID) {
        guard shift?.id == shiftID, index(of: task) != nil else { return }
        change(task) { $0.merged = true }
        save()
        if !isRunning { writeReport() }
    }

    /// Merges `branch` into what is checked out in `root`. Nil when it went through; otherwise
    /// why not, with the project left as it was. Off the main thread.
    static func merge(_ branch: String, into root: String, git: AgentWorktrees.Git = AgentWorktrees.house) -> String? {
        // From the saved shift, which any program running as you can write: a branch's name,
        // never something git would read as an option or another kind of revision.
        guard AgentWorktrees.isValidBranch(branch) else { return "\u{201C}\(branch)\u{201D} isn't a branch name, so it wasn't merged." }
        guard git(["symbolic-ref", "-q", "HEAD"], root).ok else {
            return "The project isn't on a branch right now (a detached HEAD), so there is nothing to merge into. Check a branch out first."
        }
        if git(["rev-parse", "-q", "--verify", "MERGE_HEAD"], root).ok {
            return "The project is in the middle of another merge. Finish or abort that one first."
        }
        let dirty = git(["status", "--porcelain", "--untracked-files=no"], root)
        if !dirty.ok || !dirty.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "The project has uncommitted changes. Commit or stash them first, then merge."
        }
        let merged = git(["merge", "--no-edit", branch], root)
        if merged.ok { return nil }
        let why = AgentTools.clip((merged.error.isEmpty ? merged.output : merged.error)
            .trimmingCharacters(in: .whitespacesAndNewlines), 600)
        // Only a merge that got as far as starting is there to take back.
        guard git(["rev-parse", "-q", "--verify", "MERGE_HEAD"], root).ok else {
            return "The merge didn't start; nothing changed.\n\n\(why)\n\nThe work is still on \(branch)."
        }
        _ = git(["merge", "--abort"], root)
        return "The merge had conflicts and was taken back; nothing changed.\n\n\(why)\n\nThe work is still on \(branch)."
    }
}
#endif
