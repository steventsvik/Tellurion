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
        if let current, current.isRunning { current.terminate() }
    }

    /// Ends what's running now; the experiment goes on.
    func endCurrent() {
        let current = lock.withLock { process }
        if let current, current.isRunning { current.terminate() }
    }

    /// Makes `process` the one `stop` ends.
    func hold(_ process: Process?) {
        let end = lock.withLock { () -> Bool in
            self.process = process
            return stopped
        }
        if end, let process, process.isRunning { process.terminate() }
    }

    struct Failure: Error, Equatable { var message: String }

    // MARK: Starting

    /// Makes the copy and measures where things stand. This runs the plan's commands, so it's
    /// only called once the user has seen them and asked for it.
    func prepare(_ plan: ExperimentPlan, folder: String, directory: URL = AgentWorktrees.directory) -> Result<ExperimentRun, Failure> {
        let record: AgentWorktrees.Record
        switch AgentWorktrees.create(group: "experiment", agents: ["lab"], folder: folder, directory: directory) {
        case .success(let made):
            guard let first = made.first else { return .failure(Failure(message: "The project's copy couldn't be made.")) }
            record = first
        case .failure(let failure): return .failure(Failure(message: failure.message))
        }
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
            clean(record.path, to: record.base)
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
        run.state = .running
        var failures = 0
        while !isStopped {
            if let reason = run.spend.reached(run.plan) {
                run.note = reason
                break
            }
            let id = (run.attempts.last?.id ?? 0) + 1
            run.note = "Attempt \(id)"
            update(run)
            let begun = Date()
            var attempt = self.attempt(id, run, agent)
            attempt.seconds = Date().timeIntervalSince(begun)
            run.spend.seconds += attempt.seconds
            run.spend.dollars += attempt.dollars ?? 0
            // One that was cut off by Stop is neither a result nor a used attempt.
            if isStopped {
                clean(run.worktree, to: run.best)
                break
            }
            run.spend.attempts += 1
            if attempt.outcome == .kept, let commit = attempt.commit, let number = attempt.number {
                run.best = commit
                run.bestNumber = number
            }
            clean(run.worktree, to: run.best)
            run.attempts.append(attempt)
            update(run)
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
            attempt.reason = error
            return attempt
        }
        guard let changed = changes(in: run.worktree, since: run.best) else {
            attempt.reason = "Git couldn't say what changed."
            return attempt
        }
        attempt.files = changed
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
        clean(run.worktree, to: run.base)
        let before = try? measure(run.plan, in: run.folder).get()
        clean(run.worktree, to: run.best)
        let after = try? measure(run.plan, in: run.folder).get()
        clean(run.worktree, to: run.best)
        guard let before, let after else { return nil }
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

    /// Runs one of the agreed commands the way a project's check is run.
    private func command(_ command: String, in folder: String) -> Ran {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("tellurion-experiment-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            return Ran(ok: false, printed: "", summary: "its output couldn't be kept", seconds: 0)
        }
        defer { try? FileManager.default.removeItem(at: log) }
        let process = CheckRunner.process(command: command, root: folder, shell: CheckRunner.loginShell, log: log)
        hold(process)
        defer { hold(nil) }
        guard !isStopped else { return Ran(ok: false, printed: "", summary: "stopped", seconds: 0) }
        let begun = Date()
        let output = ProcessRunner.run(process, timeout: commandLimit)
        let seconds = Date().timeIntervalSince(begun)
        let printed = String(decoding: CheckOutput.tail(of: log) ?? Data(), as: UTF8.self)
        let outcome = CheckRunner.outcome(of: output, printed: printed, timeout: commandLimit)
        return Ran(ok: output.ok, printed: printed, summary: outcome.summary, seconds: seconds)
    }

    // MARK: The copy

    private func changes(in worktree: String, since commit: String) -> [String]? {
        guard AgentTools.git(["add", "-A"], in: worktree).ok else { return nil }
        // Against the best commit, not HEAD: an agent may have committed by itself.
        let diff = AgentTools.git(["diff", "--cached", "--name-only", "--no-renames", "-z", commit], in: worktree)
        return diff.ok ? diff.output.split(separator: "\0").map(String.init) : nil
    }

    private func commit(_ worktree: String, _ message: String) -> String? {
        guard AgentTools.git(["-c", "user.name=Tellurion", "-c", "user.email=experiments@tellurion.local", "-c", "commit.gpgsign=false",
                              "commit", "-q", "--no-verify", "--allow-empty", "-m", message], in: worktree).ok else { return nil }
        let head = AgentTools.git(["rev-parse", "HEAD"], in: worktree)
        return head.ok ? head.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// Puts the copy back to `commit`. Only ever the copy this experiment made.
    private func clean(_ worktree: String, to commit: String) {
        AgentTools.git(["reset", "-q", "--hard", commit], in: worktree)
        AgentTools.git(["clean", "-fdq"], in: worktree)
    }

    /// Takes the copy and its branch away.
    static func remove(worktree: String, branch: String, root: String, directory: URL = AgentWorktrees.directory) {
        guard worktree.hasPrefix(directory.path + "/") else { return }
        AgentTools.git(["worktree", "remove", "--force", worktree], in: root)
        AgentTools.git(["branch", "-D", branch], in: root)
        AgentTools.git(["worktree", "prune"], in: root)
        AgentWorktrees.removeEmptyFolders(above: worktree, within: directory)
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
        let last = text.components(separatedBy: "\n\n").last { !$0.allSatisfy(\.isWhitespace) } ?? ""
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
}
#endif
