#if os(macOS)
import AppKit
import Combine
import CryptoKit

/// How a project's check went, or that it's running.
struct CheckResult: Equatable {
    enum State { case running, passed, failed, timedOut }

    var state: State
    /// The command that ran, as the user saved it.
    var command: String
    var started: Date
    var finished: Date?
    /// One short line: usually the last thing the command printed.
    var summary: String
}

/// Done means verified: when an agent finishes a turn that changed the project, the project's
/// own check (`npm test`, `swift build`, `make lint`) runs, and the agent's card says whether
/// it passed.
///
/// A project is a git repository, and its check is whatever the user saved for it in the
/// Checks window (see `ProjectCheckStore`); nothing in the repository can set or change it.
/// The command runs in the project's root through the user's login shell, off the main
/// thread, one run per project at a time (see `CheckScheduler`). Agents working in the same
/// project share its result.
///
/// Everything here is used from the main thread.
final class ProjectChecks: ObservableObject {
    static let shared = ProjectChecks()

    /// Posted on the main thread, with the pane as the object, whenever `result(for:)` may
    /// have changed for it.
    static let didChange = Notification.Name("com.steventsvik.ghostty-extreme.projectCheckDidChange")
    static let windowID = "checks"

    /// A check's latest run, with what the card and the log window say about it.
    struct Run: Equatable {
        var result: CheckResult
        /// The command's exit status, once it has one.
        var exitStatus: Int32?
        /// What set it off: "Codex's turn: fix the login form", "Run by hand".
        var triggeredBy: String
        /// Seconds the command was given.
        var timeout: TimeInterval
        /// The pane whose agent's finished turn set it off; nil for one run by hand.
        var pane: UUID?
        /// The paths the check was saved with when it ran.
        var paths: [String] = []
        /// The project's files when the command started; nil when git couldn't say.
        var files: CheckFiles?
        /// Set when a later turn kept this result without running the command again.
        var reused: Reused?
    }

    /// A later turn that kept a pass (see `CheckReuse`).
    struct Reused: Equatable {
        var at: Date
        /// The turn it was kept for: "Codex's turn: fix the readme".
        var by: String
        /// The files that had changed since the run, none of which the check depends on.
        var unaffected: [String]
    }

    /// What asked for a run.
    struct Trigger {
        /// The pane whose agent finished a turn, or that the run was asked for from.
        weak var surface: Ghostty.SurfaceView?
        let label: String
        /// Set off by a finished turn, not by a button: only these send failures back by themselves.
        let automatic: Bool

        /// The pane whose turn it was, for a run a finished turn set off.
        var pane: UUID? { automatic ? surface?.id : nil }
    }

    @Published private(set) var store: ProjectCheckStore
    @Published private(set) var runs: [String: Run] = [:]
    /// Panes whose agent has started a new turn since their project's last result: that
    /// result isn't about their work any more.
    /// Not published by itself: most panes it changes for have no result showing.
    private var stale: Set<ObjectIdentifier> = []

    private var scheduler = CheckScheduler<Trigger>()
    private var rounds = AutoSendRounds<ObjectIdentifier>(limit: ProjectChecks.autoSendLimit)
    private var lastActivity: [ObjectIdentifier: VerticalTabAgentActivity] = [:]
    /// The project's files when a pane's current turn started.
    private var turnStart: [ObjectIdentifier: CheckFiles] = [:]
    /// Counts a pane's turn starts and ends, so a late answer about an old turn is dropped.
    private var turnSerial: [ObjectIdentifier: Int] = [:]
    /// Folders whose repository is known.
    private var roots = BoundedCache<String, String>(limit: 1024)
    /// The checkout git named for each repository that is neither saved nor in the worktree
    /// list: another one's for a worktree, its own top folder for any other.
    private var mainCheckouts = BoundedCache<String, String>(limit: 1024)
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.checks", qos: .utility)
    private var cancellables: Set<AnyCancellable> = []

    /// How many failures in a row go back to an agent by themselves.
    static let autoSendLimit = 3

    /// Starts listening for agent turns. Called once at launch.
    static func start() { _ = shared }

    private init() {
        store = ProjectCheckStore()
        NotificationCenter.default.publisher(for: VerticalTabsAgents.didChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                if let surface = note.object as? Ghostty.SurfaceView { self?.agentChanged(surface) }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let controller = TerminalWindows.controller(of: note.object as? NSWindow) else { return }
                for surface in controller.surfaceTree { self?.forget(ObjectIdentifier(surface)) }
            }
            .store(in: &cancellables)
    }

    // MARK: Results

    /// The check result that covers `surface`'s agent's latest finished turn. Nil when the
    /// feature is off, its project has no check or hasn't run it, or the agent has started a
    /// new turn since.
    func result(for surface: Ghostty.SurfaceView) -> CheckResult? {
        run(for: surface)?.result
    }

    /// `result(for:)` with what set the run off and its exit status.
    func run(for surface: Ghostty.SurfaceView) -> Run? {
        guard TellurionSettings.isOn(.checks), !stale.contains(ObjectIdentifier(surface)),
              let root = project(of: surface) else { return nil }
        return runs[root]
    }

    /// Whether a check covers the repository `folder` is in: its own, or for a worktree its
    /// project's.
    func hasCheck(forFolder folder: String) -> Bool {
        guard TellurionSettings.isOn(.checks), let root = root(forFolder: folder) else { return false }
        return check(forRun: root) != nil
    }

    /// The repository a pane is in, if it's one that's known: a repository found before, a
    /// folder inside a project with a saved check, or a worktree Tellurion made. Its check
    /// runs there, and its result is keyed by it.
    func project(of surface: Ghostty.SurfaceView) -> String? {
        surface.pwd.flatMap(root(forFolder:))
    }

    func root(forFolder folder: String) -> String? {
        roots.peek(folder) ?? store.root(containing: folder) ?? CheckOwner.worktree(containing: folder, in: knownWorktrees)?.path
    }

    /// The check that runs in the repository whose top folder is `root`: the one saved for
    /// it, or for a worktree the one saved for its project.
    func check(forRun root: String) -> ProjectCheck? {
        owner(of: root).flatMap { store.check(for: $0) }
    }

    /// The folder whose saved check covers `root`.
    func owner(of root: String) -> String? {
        let key = ProjectCheckStore.key(root)
        return CheckOwner.project(of: key, saved: { self.store.check(for: $0) != nil }, worktrees: knownWorktrees,
                                  main: mainCheckouts.peek(key), refereed: CheckOwner.isInside(key, anyOf: refereedFolders))
    }

    /// The copies of every race still kept and the worktrees of the night shift: their own
    /// runner checks them.
    private var refereedFolders: [String] {
        AgentRaces.shared.races.flatMap { $0.contestants.map(\.worktree) }
            + (NightShiftRunner.shared.shift?.tasks.compactMap { $0.worktree?.path } ?? [])
    }

    /// The worktrees Tellurion made. Asked for by every pane, so made again only when the
    /// list changed (two copies of one array compare at once).
    private var knownWorktrees: [CheckOwner.Worktree] {
        let records = AgentWorktreeList.shared.records
        if records != listed.records { listed = (records, records.map { CheckOwner.Worktree(project: $0.root, path: $0.path) }) }
        return listed.worktrees
    }
    private var listed: (records: [AgentWorktrees.Record], worktrees: [CheckOwner.Worktree]) = ([], [])

    /// Where a project's log is kept: `~/.ghostty-extreme/checks/logs/<name>-<hash>.log`.
    static func logFile(for root: String, in folder: URL = ProjectCheckStore.folder) -> URL {
        let key = ProjectCheckStore.key(root)
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let name = (key as NSString).lastPathComponent.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return folder.appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("\(name.isEmpty ? "project" : String(name.prefix(40)))-\(hash).log")
    }

    // MARK: Settings

    /// Saves (or, with nil or an empty command, removes) a project's check. Returns whether
    /// it could be written.
    @discardableResult
    func save(_ check: ProjectCheck?, for root: String) -> Bool {
        let key = ProjectCheckStore.key(root)
        let before = store.check(for: key).map { [$0.command] + $0.paths }
        // The worktrees whose check this is, while it still is.
        let worktrees = runs.keys.filter { $0 != key && owner(of: $0) == key }
        let saved = store.set(check, for: key)
        let after = store.check(for: key).map { [$0.command] + $0.paths }
        if after == nil { scheduler.dropWaiting(key) }
        // A result is about the command that ran, and the paths it was saved with. (A run
        // that's still going is left to end.)
        if after != before, !scheduler.isRunning(key) { runs.removeValue(forKey: key) }
        announce(key)
        // The worktrees whose check this is: a result is about the command that ran there too.
        for root in worktrees {
            if after == nil { scheduler.dropWaiting(root) }
            if after != before, !scheduler.isRunning(root) { runs.removeValue(forKey: root) }
            announce(root)
        }
        return saved
    }

    /// Records that `folder` is in the repository at `root` (found by the Checks window).
    func remember(root: String, forFolder folder: String) {
        roots[folder] = ProjectCheckStore.key(root)
    }

    // MARK: Following agents

    private func agentChanged(_ surface: Ghostty.SurfaceView) {
        let key = ObjectIdentifier(surface)
        let info = VerticalTabsAgents.shared.info(for: surface)
        let previous = lastActivity[key]
        lastActivity[key] = info?.activity
        guard TellurionSettings.isOn(.checks), let info, info.kind != .hermes, let folder = surface.pwd else { return }
        let wasBusy = previous == .working || previous == .needsPermission
        if info.activity == .working, !wasBusy {
            turnStarted(surface, folder: folder, prompt: info.task)
        } else if info.activity == .done, wasBusy {
            turnFinished(surface, folder: folder, info: info)
        }
    }

    private func turnStarted(_ surface: Ghostty.SurfaceView, folder: String, prompt: String?) {
        let key = ObjectIdentifier(surface)
        rounds.turnStarted(by: key, prompt: prompt)
        turnStart.removeValue(forKey: key)
        let turn = (turnSerial[key] ?? 0) + 1
        turnSerial[key] = turn
        // Whatever the last check said, it wasn't about the work starting now.
        if run(for: surface) != nil {
            objectWillChange.send()
            stale.insert(key)
            NotificationCenter.default.post(name: Self.didChange, object: surface)
        } else {
            stale.insert(key)
        }
        withRoot(of: folder) { [weak self] root in
            guard let self, let root, self.check(forRun: root) != nil else { return }
            self.queue.async {
                let files = CheckFiles.take(root)
                DispatchQueue.main.async {
                    guard self.turnSerial[key] == turn else { return }
                    self.turnStart[key] = files
                }
            }
        }
    }

    private func turnFinished(_ surface: Ghostty.SurfaceView, folder: String, info: VerticalTabAgentInfo) {
        let key = ObjectIdentifier(surface)
        let before = turnStart.removeValue(forKey: key)
        let turn = (turnSerial[key] ?? 0) + 1
        turnSerial[key] = turn
        let label = Self.label(agent: info.name, task: info.task)
        withRoot(of: folder) { [weak self, weak surface] root in
            guard let self, let surface, let root, self.check(forRun: root) != nil else { return }
            let trigger = Trigger(surface: surface, label: label, automatic: true)
            let last = self.runs[root]
            self.queue.async { [weak surface] in
                let after = CheckFiles.take(root)
                // Since the pass the project has, when it has one: what a kept result goes by.
                var changed: [String]?
                if after != before, let last, last.result.state == .passed, let then = last.files, let after {
                    changed = CheckFiles.changed(in: root, from: then, to: after)
                }
                DispatchQueue.main.async {
                    guard let surface else { return }
                    let current = self.turnSerial[key] == turn
                    if let before, after == before {
                        // The turn changed no files: the last result still stands.
                        guard current, self.stale.contains(key) else { return }
                        self.objectWillChange.send()
                        self.stale.remove(key)
                        NotificationCenter.default.post(name: Self.didChange, object: surface)
                    } else {
                        self.settle(root, trigger, last: last, changed: changed, current: current)
                    }
                }
            }
        }
    }

    /// A turn that changed files ended: runs the check, or keeps the pass the project has
    /// when nothing the check depends on changed since (see `CheckReuse`). `last` is the
    /// result `changed` was worked out against; `current`, that the pane hasn't started
    /// another turn meanwhile.
    private func settle(_ root: String, _ trigger: Trigger, last: Run?, changed: [String]?, current: Bool) {
        // A result that came or went while git was asked isn't the one that was compared.
        guard let check = check(forRun: root), let last, runs[root] == last, !scheduler.isRunning(root) else {
            request(root, trigger)
            return
        }
        let known = CheckReuse.Last(state: last.result.state, command: last.result.command, paths: last.paths)
        guard case .reuse(let unaffected) = CheckReuse.decide(forced: !trigger.automatic, last: known, check: check, changed: changed) else {
            request(root, trigger)
            return
        }
        var kept = last
        kept.reused = Reused(at: Date(), by: trigger.label, unaffected: unaffected)
        // The kept result covers this pane's latest turn.
        if current, let surface = trigger.surface { stale.remove(ObjectIdentifier(surface)) }
        runs[root] = kept
        announce(root)
        if let surface = trigger.surface { NotificationCenter.default.post(name: Self.didChange, object: surface) }
    }

    /// "Codex's turn: fix the login form".
    static func label(agent: String, task: String?) -> String {
        let task = task.map { CheckOutput.short($0, 60) } ?? ""
        return task.isEmpty ? "\(agent)'s turn" : "\(agent)'s turn: \(task)"
    }

    private func forget(_ key: ObjectIdentifier) {
        lastActivity.removeValue(forKey: key)
        turnStart.removeValue(forKey: key)
        turnSerial.removeValue(forKey: key)
        rounds.forget(key)
        stale.remove(key)
    }

    /// Finds the repository `folder` is in (asking git once per folder) and calls back on the
    /// main thread; right away when it's known. For a repository that is neither saved nor in
    /// the worktree list, git is also asked, once, which checkout it is a worktree of.
    private func withRoot(of folder: String, then: @escaping (String?) -> Void) {
        let known = roots.peek(folder)
        if let known, !needsMainCheckout(known) {
            then(known)
            return
        }
        let worktrees = knownWorktrees
        let saved = Set(store.checks.keys)
        queue.async {
            let root = known ?? AgentTools.repoRoot(of: folder).map(ProjectCheckStore.key)
            var main: String?
            if let root, !saved.contains(root), CheckOwner.worktree(containing: root, in: worktrees) == nil {
                let common = AgentTools.git(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: root)
                main = (common.ok ? CheckOwner.mainCheckout(commonDir: common.output) : nil) ?? root
            }
            DispatchQueue.main.async {
                if let root {
                    self.roots[folder] = root
                    if let main { self.mainCheckouts[root] = main }
                }
                then(root)
            }
        }
    }

    /// Whether git still has to say which checkout `root` belongs to: the Checks window
    /// remembers a folder's repository without asking.
    private func needsMainCheckout(_ root: String) -> Bool {
        mainCheckouts.peek(root) == nil && store.check(for: root) == nil && CheckOwner.worktree(containing: root, in: knownWorktrees) == nil
    }

    // MARK: Running

    /// Runs `root`'s saved check now (the Checks window's "Run now", the log's "Run again").
    /// Always a full run: a result is never kept in place of one asked for by hand.
    func runNow(_ root: String, from surface: Ghostty.SurfaceView? = nil) {
        let key = ProjectCheckStore.key(root)
        guard TellurionSettings.isOn(.checks), check(forRun: key) != nil else { return }
        request(key, Trigger(surface: surface, label: "Run by hand", automatic: false))
    }

    func isRunning(_ root: String) -> Bool {
        scheduler.isRunning(ProjectCheckStore.key(root))
    }

    private func request(_ root: String, _ trigger: Trigger) {
        // The run that's coming covers this pane's latest turn.
        if let surface = trigger.surface, stale.contains(ObjectIdentifier(surface)) {
            objectWillChange.send()
            stale.remove(ObjectIdentifier(surface))
        }
        if let now = scheduler.request(root, trigger) {
            begin(root, now)
        } else {
            announce(root)
        }
    }

    private func begin(_ root: String, _ trigger: Trigger) {
        guard let check = check(forRun: root) else {
            // Removed while it waited.
            scheduler.dropWaiting(root)
            _ = scheduler.finished(root)
            runs.removeValue(forKey: root)
            announce(root)
            return
        }
        let started = Date()
        runs[root] = Run(result: CheckResult(state: .running, command: check.command, started: started, finished: nil,
                                             summary: "Running…"),
                         exitStatus: nil, triggeredBy: trigger.label, timeout: check.timeout, pane: trigger.pane, paths: check.paths)
        announce(root)
        let log = Self.logFile(for: root)
        DispatchQueue.global(qos: .utility).async {
            // What the command is about to see: a later turn's changes are counted from here.
            let files = CheckFiles.take(root)
            let outcome = CheckRunner.run(command: check.command, in: root, timeout: check.timeout, log: log)
            DispatchQueue.main.async {
                self.ended(root, check: check, trigger: trigger, started: started, outcome: outcome, files: files)
            }
        }
    }

    private func ended(_ root: String, check: ProjectCheck, trigger: Trigger, started: Date, outcome: CheckRunner.Outcome,
                       files: CheckFiles?) {
        // Another turn finished meanwhile: only the run that follows counts.
        if let next = scheduler.finished(root) {
            begin(root, next)
            return
        }
        guard self.check(forRun: root) != nil else {
            runs.removeValue(forKey: root)
            announce(root)
            return
        }
        runs[root] = Run(result: CheckResult(state: outcome.state, command: check.command, started: started, finished: Date(),
                                             summary: outcome.summary),
                         exitStatus: outcome.status, triggeredBy: trigger.label, timeout: check.timeout, pane: trigger.pane,
                         paths: check.paths, files: files)
        announce(root)
        guard outcome.state == .failed || outcome.state == .timedOut, trigger.automatic,
              TellurionSettings.isOn(.checks), self.check(forRun: root)?.autoSend == true,
              let surface = trigger.surface, Self.canReceive(surface) else { return }
        let key = ObjectIdentifier(surface)
        // Not once the agent is on to something else, and not round after round.
        guard !stale.contains(key), rounds.take(for: key) else { return }
        sendFailure(of: root, to: surface, round: rounds.used(by: key))
    }

    /// Tells everything showing `root`'s result that it changed.
    private func announce(_ root: String) {
        for (_, surface) in TerminalWindows.surfaces where project(of: surface) == root {
            NotificationCenter.default.post(name: Self.didChange, object: surface)
        }
    }

    // MARK: Sending a failure back

    /// Whether a message can be typed to the agent in `surface` (see `AgentInbox`).
    static func canReceive(_ surface: Ghostty.SurfaceView) -> Bool {
        guard let kind = VerticalTabsAgents.shared.info(for: surface)?.kind else { return false }
        return kind == .claude || kind == .codex
    }

    /// Queues the failed run's command, exit status and last lines for the agent in `surface`
    /// (the log window's "Send to agent").
    func sendFailure(of root: String, to surface: Ghostty.SurfaceView) {
        rounds.sentByHand(to: ObjectIdentifier(surface))
        sendFailure(of: ProjectCheckStore.key(root), to: surface, round: nil)
    }

    private func sendFailure(of root: String, to surface: Ghostty.SurfaceView, round: Int?) {
        guard let run = runs[root], run.result.state == .failed || run.result.state == .timedOut else { return }
        let log = Self.logFile(for: root)
        queue.async { [weak surface] in
            let printed = String(decoding: CheckOutput.tail(of: log) ?? Data(), as: UTF8.self)
            DispatchQueue.main.async {
                guard let surface else { return }
                let ending: CheckOutput.Ending = run.result.state == .timedOut ? .timedOut(run.timeout) : .exit(run.exitStatus ?? -1)
                let text = CheckOutput.failurePrompt(command: run.result.command, ending: ending, output: printed)
                let label = round.map { "Check failed (auto \($0) of \(Self.autoSendLimit))" } ?? "Check failed"
                AgentInbox.shared.deliver(text, to: surface, label: label)
            }
        }
    }
}
#endif
