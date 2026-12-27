#if os(macOS)
import Foundation

/// An experiment, from its first measurement to its last, as it's kept on disk.
struct ExperimentRun: Codable, Equatable, Identifiable {
    enum State: String, Codable { case ready, running, stopped, finished }

    var id: UUID
    var plan: ExperimentPlan
    /// The project, and the copy of it everything happens in.
    var root: String
    var worktree: String
    /// Where in the copy commands run: the same place the experiment was started from.
    var folder: String
    var branch: String
    /// The commit it started from, and the best one so far.
    var base: String
    var best: String
    var start: ExperimentNumber
    var bestNumber: ExperimentNumber
    var attempts: [ExperimentAttempt] = []
    var spend = ExperimentSpend()
    var state = State.ready
    /// What it's doing now, or why it ended.
    var note = ""
    /// The start and the best measured again, one after the other, at the end.
    var confirmed: Confirmed?
    var created = Date()
    /// The app closed in the middle of an attempt, so the copy may hold half of one.
    var cutOff: Bool?

    /// Whether this is something the app could have written: it's read from a file any program
    /// of yours can write, and these become git arguments and folders that are reset or removed.
    func isSound(within directory: URL = AgentWorktrees.directory) -> Bool {
        ExperimentRunner.isOurs(worktree: worktree, branch: branch, root: root, directory: directory)
            && (folder == worktree || AgentWorktrees.isInside(folder, worktree))
            && AgentWorktrees.isCommit(base) && AgentWorktrees.isCommit(best)
    }

    struct Confirmed: Codable, Equatable {
        var start: ExperimentNumber
        var best: ExperimentNumber
        var holds: Bool
    }
}

/// Runs an experiment: an agent tries something in a copy of the project, the number is
/// measured, and the change is kept or taken back. Measuring and judging never use a model.
/// Everything here blocks: call it off the main thread.
final class ExperimentRunner {
    struct Turn {
        var text: String
        var dollars: Double?
        var error: String?
    }

    /// One attempt by an agent in `folder`, spending at most `dollars`.
    typealias Agent = (_ prompt: String, _ folder: String, _ dollars: Double?, _ runner: ExperimentRunner) -> Turn

    static let samples = 3
    /// How long one run of a command may take.
    static let commandLimit: TimeInterval = 600
    /// The same, for this runner.
    var commandLimit = ExperimentRunner.commandLimit
    /// How long an agent may work on one attempt.
    static let attemptLimit: TimeInterval = 1800
    /// The same, for this runner.
    var attemptLimit = ExperimentRunner.attemptLimit
    /// An attempt gets at least this long, however little is left: less would only be wasted.
    static let shortestAttempt: TimeInterval = 60

    /// How long the next attempt's agent may work: never far past the time that was agreed.
    static func limit(_ most: TimeInterval, _ spend: ExperimentSpend, _ plan: ExperimentPlan) -> TimeInterval {
        min(most, max(Double(plan.minutes) * 60 - spend.seconds, shortestAttempt))
    }
    /// How much a command may print before it's ended: it would fill the disk otherwise.
    static let printLimit = 100 * 1024 * 1024
    /// The same, for this runner.
    var printLimit = ExperimentRunner.printLimit
    /// How many changed files are kept with an attempt, to look at.
    static let mostFiles = 200
    /// Attempts in a row that couldn't be made or measured before it stops by itself.
    static let mostFailures = 3

    private let lock = NSLock()
    private var process: Process?
    private var stopped = false

    var isStopped: Bool { lock.withLock { stopped } }

    /// Ends what's running now, and nothing more is started.
    func stop() {
        let current = lock.withLock { () -> Process? in
            stopped = true
            return process
        }
        end(current)
    }

    /// `stop` for an app that's about to be gone: waits a moment for what's running to end, then
    /// makes it.
    func quit() {
        stop()
        guard let current = lock.withLock({ process }) else { return }
        for _ in 0..<25 where Self.signal(current, 0) { usleep(20_000) }
        Self.signal(current, SIGKILL)
    }

    /// Ends what's running now; the experiment goes on.
    func endCurrent() { end(lock.withLock { process }) }

    /// Asks `process` and everything it started to stop, and makes them if they don't.
    private func end(_ process: Process?) {
        guard let process else { return }
        Self.signal(process, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + ProcessRunner.stopGrace) { [self] in
            guard lock.withLock({ self.process === process }) else { return }
            Self.signal(process, SIGKILL)
        }
    }

    /// Signals the process group that `Process` gives each program it starts. False when
    /// there's nothing left in it, or it was never started.
    @discardableResult
    private static func signal(_ process: Process, _ signal: Int32) -> Bool {
        // Before it's started its id is 0, which would mean the app's own group.
        let id = process.processIdentifier
        return id > 1 && killpg(id, signal) == 0
    }

    /// Makes `process` the one `stop` ends.
    func hold(_ process: Process?) {
        let end = lock.withLock { () -> Bool in
            self.process = process
            return stopped
        }
        if end { self.end(process) }
    }

    struct Failure: Error, Equatable { var message: String }

    // MARK: Starting

    /// Makes the copy and measures where things stand. This runs the plan's commands, so it's
    /// only called once the user has seen them and asked for it. `made` is told of the copy
    /// before anything runs in it.
    func prepare(_ plan: ExperimentPlan, folder: String, directory: URL = AgentWorktrees.directory,
                 made: (AgentWorktrees.Record) -> Void = { _ in }) -> Result<ExperimentRun, Failure> {
        let record: AgentWorktrees.Record
        switch AgentWorktrees.create(group: "experiment", agents: ["lab"], folder: folder, directory: directory) {
        case .success(let copies):
            guard let first = copies.first else { return .failure(Failure(message: "The project's copy couldn't be made.")) }
            record = first
        case .failure(let failure): return .failure(Failure(message: failure.message))
        }
        made(record)
        let inside = record.start ?? record.path
        func fail(_ message: String) -> Result<ExperimentRun, Failure> {
            Self.remove(worktree: record.path, branch: record.branch, root: record.root, directory: directory)
            return .failure(Failure(message: isStopped ? "Stopped." : message))
        }
        if let broken = brokenGuard(plan, in: inside) {
            return fail("\(broken) doesn't hold in a fresh copy of the project, before anything was changed.")
        }
        switch measure(plan, in: inside) {
        case .failure(let failure): return fail(failure.message)
        case .success(let number):
            guard clean(record.path, record.branch, to: record.base) else { return fail("The project's copy couldn't be put back after measuring.") }
            return .success(ExperimentRun(id: UUID(), plan: plan, root: record.root, worktree: record.path, folder: inside,
                                          branch: record.branch, base: record.base, best: record.base, start: number, bestNumber: number))
        }
    }

    // MARK: The loop

    func run(_ run: ExperimentRun, agent: Agent, update: (ExperimentRun) -> Void) -> ExperimentRun {
        var run = run
        // Its copy may have been removed since it was made, by hand or from the worktrees list.
        guard FileManager.default.fileExists(atPath: run.folder) else {
            run.state = .finished
            run.note = "The experiment's copy of the project is gone."
            update(run)
            return run
        }
        // Between runs the copy is the user's to look at, and may hold work of theirs.
        if run.state != .ready, run.cutOff != true, let theirs = othersWork(run) {
            run.state = .stopped
            run.note = theirs
            update(run)
            return run
        }
        guard clean(run) else {
            run.state = .stopped
            run.note = Self.lost
            update(run)
            return run
        }
        run.cutOff = nil
        run.confirmed = nil
        run.state = .running
        var failures = 0
        let longest = attemptLimit
        defer { attemptLimit = longest }
        while !isStopped {
            if let reason = run.spend.reached(run.plan) {
                run.note = reason
                break
            }
            let id = (run.attempts.last?.id ?? 0) + 1
            run.note = "Attempt \(id)"
            update(run)
            let begun = DispatchTime.now()
            attemptLimit = Self.limit(longest, run.spend, run.plan)
            var attempt = self.attempt(id, run, agent)
            attempt.seconds = Self.seconds(begun, .now())
            run.spend.seconds += attempt.seconds
            run.spend.dollars += attempt.dollars ?? 0
            // One that was cut off by Stop is neither a result nor a used attempt.
            if isStopped {
                clean(run)
                break
            }
            run.spend.attempts += 1
            if attempt.outcome == .kept, let commit = attempt.commit, let number = attempt.number {
                run.best = commit
                run.bestNumber = number
            }
            let isBack = clean(run)
            run.attempts.append(attempt)
            update(run)
            guard isBack else {
                run.note = Self.lost
                break
            }
            failures = attempt.outcome == .failed ? failures + 1 : 0
            if failures >= Self.mostFailures {
                run.note = "\(failures) attempts in a row failed: \(attempt.reason)"
                break
            }
        }
        if isStopped {
            run.state = .stopped
            run.note = "Stopped."
        } else {
            let reason = run.note
            if run.best != run.base {
                run.note = "Measuring the start and the best again"
                update(run)
                run.confirmed = confirm(run)
            }
            run.state = isStopped ? .stopped : .finished
            run.note = reason
        }
        update(run)
        return run
    }

    private func attempt(_ id: Int, _ run: ExperimentRun, _ agent: Agent) -> ExperimentAttempt {
        let turn = agent(Self.prompt(run), run.folder, run.plan.dollars.map { max($0 - run.spend.dollars, 0.01) }, self)
        var attempt = ExperimentAttempt(id: id, outcome: .failed, idea: Self.idea(turn.text), reason: "", dollars: turn.dollars, seconds: 0)
        if let error = turn.error {
            attempt.reason = CheckOutput.short(error, 300)
            return attempt
        }
        guard let changed = changes(run) else {
            attempt.reason = "Git couldn't say what changed."
            return attempt
        }
        attempt.files = Array(changed.prefix(Self.mostFiles))
        // Nothing of an attempt that broke the agreement is run.
        var broken: String?
        var number: ExperimentNumber?
        if !changed.isEmpty, run.plan.offLimits(changed).isEmpty {
            // Committed before anything is run, so what's kept is what the agent wrote and
            // not what the measuring left behind.
            guard let commit = commit(run.worktree, "Attempt \(id): \(attempt.idea)") else {
                attempt.reason = "The change couldn't be saved."
                return attempt
            }
            attempt.commit = commit
            broken = brokenGuard(run.plan, in: run.folder)
            if broken == nil {
                switch measure(run.plan, in: run.folder) {
                case .success(let measured): number = measured
                case .failure(let failure):
                    attempt.reason = failure.message
                    return attempt
                }
            }
        }
        attempt.number = number
        (attempt.outcome, attempt.reason) = ExperimentAttempt.judge(run.plan, changed: changed, brokenGuard: broken, number: number, best: run.bestNumber)
        return attempt
    }

    /// The best of many attempts is partly luck. Measuring both again, close together, says
    /// whether the gain is still there.
    private func confirm(_ run: ExperimentRun) -> ExperimentRun.Confirmed? {
        defer { clean(run) }
        guard clean(run.worktree, run.branch, to: run.base), let before = try? measure(run.plan, in: run.folder).get(),
              clean(run), let after = try? measure(run.plan, in: run.folder).get() else { return nil }
        return .init(start: before, best: after, holds: after.beats(before, run.plan.better))
    }

    // MARK: Measuring

    func measure(_ plan: ExperimentPlan, in folder: String) -> Result<ExperimentNumber, Failure> {
        var values: [Double] = []
        for _ in 0..<Self.samples {
            let result = command(plan.measure, in: folder)
            guard !isStopped else { return .failure(Failure(message: "Stopped.")) }
            guard result.ok else { return .failure(Failure(message: "The measuring command failed: \(result.summary)")) }
            switch plan.reading {
            case .seconds: values.append(result.seconds)
            case .printed:
                guard let value = ExperimentNumber.read(result.printed) else {
                    return .failure(Failure(message: "The measuring command's last line has to hold one number. It was: \(result.summary)"))
                }
                values.append(value)
            }
        }
        guard let number = ExperimentNumber(values) else { return .failure(Failure(message: "The number couldn't be measured.")) }
        return .success(number)
    }

    /// The name of the first thing that no longer holds.
    private func brokenGuard(_ plan: ExperimentPlan, in folder: String) -> String? {
        for item in plan.guards where !isStopped && !command(item.command, in: folder).ok { return item.name }
        return nil
    }

    private struct Ran {
        var ok: Bool
        var printed: String
        var summary: String
        var seconds: TimeInterval
    }

    /// Time the Mac was awake, which setting its clock doesn't change.
    private static func seconds(_ from: DispatchTime, _ to: DispatchTime) -> TimeInterval {
        to > from ? Double(to.uptimeNanoseconds - from.uptimeNanoseconds) / 1_000_000_000 : 0
    }

    /// When a command ended, noted the moment it does rather than when that's next looked at.
    private final class Ending {
        private let lock = NSLock()
        private var time: DispatchTime?
        private var tooLong = false
        var at: DispatchTime? { lock.withLock { time } }
        var printedTooMuch: Bool { lock.withLock { tooLong } }
        func note() { lock.withLock { time = .now() } }
        func flood() { lock.withLock { tooLong = true } }
    }

    /// Runs one of the agreed commands the way a project's check is run. Nothing it started is
    /// left running: a server left over from one attempt would answer for the next.
    private func command(_ command: String, in folder: String) -> Ran {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("tellurion-experiment-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            return Ran(ok: false, printed: "", summary: "its output couldn't be kept", seconds: 0)
        }
        defer { try? FileManager.default.removeItem(at: log) }
        let process = CheckRunner.process(command: command, root: folder, shell: CheckRunner.loginShell, log: log)
        // The same for the first measurement as for every later one, whoever asks.
        process.qualityOfService = .userInitiated
        let ending = Ending()
        process.terminationHandler = { _ in ending.note() }
        hold(process)
        defer { hold(nil) }
        guard !isStopped else { return Ran(ok: false, printed: "", summary: "stopped", seconds: 0) }
        let size = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        size.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        size.setEventHandler { [self] in
            var file = stat()
            guard !ending.printedTooMuch, stat(log.path, &file) == 0, file.st_size > printLimit else { return }
            ending.flood()
            end(process)
        }
        size.resume()
        let begun = DispatchTime.now()
        let output = ProcessRunner.run(process, timeout: commandLimit)
        let seconds = Self.seconds(begun, ending.at ?? .now())
        size.cancel()
        Self.signal(process, SIGKILL)
        if ending.printedTooMuch { return Ran(ok: false, printed: "", summary: "it printed too much", seconds: seconds) }
        let printed = String(decoding: CheckOutput.tail(of: log) ?? Data(), as: UTF8.self)
        let outcome = CheckRunner.outcome(of: output, printed: printed, timeout: commandLimit)
        return Ran(ok: output.ok, printed: printed, summary: outcome.summary, seconds: seconds)
    }

    // MARK: The copy

    static let lost = "The experiment's copy of the project isn't as it was made, so nothing more is done in it."

    /// Git in the copy. Never in a repository around it: without its `.git` the copy would
    /// otherwise pass for a folder of one your home folder is kept in.
    private static func git(_ arguments: [String], in worktree: String) -> AgentTools.Result {
        AgentTools.git(arguments, in: worktree, environment: ["GIT_CEILING_DIRECTORIES": (worktree as NSString).deletingLastPathComponent])
    }

    /// Makes sure that git in the copy changes the experiment's own branch. What the commands run
    /// can switch branches, and resetting or committing would then move one of yours.
    private func onOwnBranch(_ worktree: String, _ branch: String) -> Bool {
        let place = Self.git(["rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir", "--symbolic-full-name", "HEAD"], in: worktree)
        let lines = place.output.split(separator: "\n").map(String.init)
        // The project itself has one folder for both; a copy has its own inside the project's.
        guard lines.count >= 2, lines[0].hasPrefix(lines[1] + "/worktrees/") else { return false }
        let own = "refs/heads/\(branch)"
        return place.ok && lines.last == own || Self.git(["symbolic-ref", "HEAD", own], in: worktree).ok
    }

    /// The files that differ from the best commit, from the folder the commands run in.
    private func changes(_ run: ExperimentRun) -> [String]? {
        guard onOwnBranch(run.worktree, run.branch), Self.git(["add", "-A"], in: run.worktree).ok else { return nil }
        // Against the best commit, not HEAD: an agent may have committed by itself.
        let diff = Self.git(["diff", "--cached", "--name-only", "--no-renames", "-z", run.best], in: run.worktree)
        return diff.ok ? diff.output.split(separator: "\0").map { Self.path(String($0), from: run) } : nil
    }

    /// `file`, given from the copy's top, as seen from the experiment's folder in it.
    static func path(_ file: String, from run: ExperimentRun) -> String {
        guard run.folder.hasPrefix(run.worktree + "/") else { return file }
        let inside = run.folder.dropFirst(run.worktree.count + 1) + "/"
        return file.hasPrefix(inside) ? String(file.dropFirst(inside.count))
            : String(repeating: "../", count: inside.split(separator: "/").count) + file
    }

    /// Why going on would lose something the user did in the copy; nil when it wouldn't.
    private func othersWork(_ run: ExperimentRun) -> String? {
        let status = Self.git(["status", "--porcelain=v1", "-z", "--untracked-files=all"], in: run.worktree)
        let tip = Self.git(["rev-parse", "--verify", "--quiet", "refs/heads/\(run.branch)"], in: run.worktree)
        guard status.ok, tip.ok else { return Self.lost }
        if tip.output.trimmingCharacters(in: .whitespacesAndNewlines) != run.best {
            return "The experiment's branch has commits that aren't the experiment's. Move them to a branch of your own, then go on."
        }
        let files = CheckFingerprint.paths(inStatus: status.output).filter { ($0 as NSString).lastPathComponent != ".DS_Store" }
        guard let first = files.first else { return nil }
        return "The copy has changes that aren't the experiment's (\(CheckOutput.short(first, 80))\(files.count > 1 ? " and \(files.count - 1) more" : "")). Commit them to a branch of your own or undo them, then go on."
    }

    private func commit(_ worktree: String, _ message: String) -> String? {
        guard Self.git(["-c", "user.name=Tellurion", "-c", "user.email=experiments@tellurion.local", "-c", "commit.gpgsign=false",
                              "commit", "-q", "--no-verify", "--allow-empty", "-m", message], in: worktree).ok else { return nil }
        let head = Self.git(["rev-parse", "HEAD"], in: worktree)
        return head.ok ? head.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    @discardableResult
    private func clean(_ run: ExperimentRun) -> Bool { clean(run.worktree, run.branch, to: run.best) }

    /// Puts the copy back to `commit`. Only ever the copy this experiment made. The second `f`
    /// is for a repository that was made inside it, which git leaves alone otherwise.
    private func clean(_ worktree: String, _ branch: String, to commit: String) -> Bool {
        onOwnBranch(worktree, branch) && Self.git(["reset", "-q", "--hard", commit], in: worktree).ok
            && Self.git(["clean", "-ffdq"], in: worktree).ok
    }

    /// Whether these name a copy the app made, and not a folder or a branch of the user's.
    static func isOurs(worktree: String, branch: String, root: String, directory: URL) -> Bool {
        AgentWorktrees.isInside(worktree, ours: directory) && AgentWorktrees.isValidBranch(branch) && branch.hasPrefix("tellurion")
            && root.hasPrefix("/")
    }

    /// Takes the copy and its branch away. Whether the copy is gone: one that isn't has to be
    /// remembered, to try again.
    @discardableResult
    static func remove(worktree: String, branch: String, root: String, directory: URL = AgentWorktrees.directory) -> Bool {
        guard isOurs(worktree: worktree, branch: branch, root: root, directory: directory) else { return false }
        let removed = AgentTools.git(["worktree", "remove", "--force", worktree], in: root)
        AgentTools.git(["branch", "-D", branch], in: root)
        AgentTools.git(["worktree", "prune"], in: root)
        AgentWorktrees.removeEmptyFolders(above: worktree, within: directory)
        let isGone = !FileManager.default.fileExists(atPath: worktree)
        if !isGone { AgentWorktrees.log.error("Couldn't remove an experiment's copy: \(AgentWorktrees.clean(removed.error), privacy: .public)") }
        return isGone
    }

    // MARK: What the agent is told

    static func prompt(_ run: ExperimentRun) -> String {
        let plan = run.plan
        func show(_ number: ExperimentNumber) -> String { ExperimentFormat.value(number.typical, plan.unit) }
        var lines = [
            "Goal: \(plan.goal)",
            "The number: \(plan.number). \(plan.better == .lower ? "Lower" : "Higher") is better. It started at \(show(run.start)) and the best so far is \(show(run.bestNumber)).",
            "It's measured with: \(plan.measure)",
            "You may change only: \(plan.mayChange.joined(separator: ", ")). An attempt that touches anything else is thrown away.",
        ]
        if !plan.guards.isEmpty { lines.append("These must keep working: " + plan.guards.map { "\($0.name) (\($0.command))" }.joined(separator: "; ")) }
        if !run.attempts.isEmpty {
            lines.append("\nTried so far:")
            lines += run.attempts.suffix(15).map { attempt in
                "- \(attempt.outcome.rawValue)\(attempt.number.map { " at \(show($0))" } ?? ""): \(attempt.idea) (\(attempt.reason))"
            }
        }
        lines.append("""

        The folder holds the best version so far. Make one focused change that you expect to improve the number, different \
        from what was dropped. Improve the real thing: never special-case the measurement. It's measured for you afterwards, \
        so don't measure or commit. End with one short sentence, 20 words at most, that says what you changed.
        """)
        return lines.joined(separator: "\n")
    }

    /// The last paragraph of a reply, as one line.
    static func idea(_ text: String) -> String {
        let last = CheckOutput.clean(text).components(separatedBy: "\n\n").last { !$0.allSatisfy(\.isWhitespace) } ?? ""
        let line = last.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? "No description" : String(line.prefix(300))
    }
}

enum ExperimentFormat {
    /// `1,204 KB`, `0.413 s`: as many decimals as its size calls for.
    static func value(_ value: Double, _ unit: String) -> String {
        let size = abs(value)
        let decimals = size >= 100 || value == value.rounded() ? 0 : size >= 10 ? 1 : size >= 1 ? 2 : 3
        let text = value.formatted(.number.precision(.fractionLength(0...decimals)).locale(Locale(identifier: "en_US")))
        return unit.isEmpty ? text : unit == "%" ? text + unit : "\(text) \(unit)"
    }

    /// `$5`, or `$0.50` when it isn't whole.
    static func dollars(_ value: Double) -> String { String(format: value == value.rounded() ? "$%.0f" : "$%.2f", value) }
}
#endif
