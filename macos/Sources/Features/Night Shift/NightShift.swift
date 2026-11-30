#if os(macOS)
import Foundation
import os

/// One piece of work on a night shift's list, and how it went.
struct NightTask: Codable, Identifiable, Equatable {
    enum State: String, Codable {
        /// Not started yet.
        case waiting
        /// Its agent is on it.
        case working
        /// Its agent has finished and the project's check is running.
        case checking
        /// Done, and the check passed if the project has one.
        case finished
        /// Done as far as the agent is concerned, but the check still fails.
        case checkFailed
        /// The agent stopped to ask something and nobody was there.
        case needsYou
        /// The agent reported an error, or couldn't be started.
        case failed
        /// It reached the cap on what one task may cost and was frozen there.
        case overBudget
        /// The shift ended first.
        case stopped

        /// Whether it's over, one way or another.
        var isSettled: Bool { self != .waiting && self != .working && self != .checking }
        /// Whether an agent is on it.
        var isActive: Bool { self == .working || self == .checking }
    }

    var id = UUID()
    /// What was asked, as it was written.
    var text: String
    var state: State = .waiting
    /// The agent that took it ("claude", "codex").
    var agent: String?
    var worktree: AgentWorktrees.Record?
    var started: Date?
    var ended: Date?
    /// What it changed, against where its worktree started.
    var files = 0
    var added = 0
    var removed = 0
    /// Nil when the project has no check, or it never got to run.
    var checkPassed: Bool?
    var checkSummary = ""
    /// How many times a failed check was sent back to the agent.
    var rounds = 0
    /// At API prices. Nil when it couldn't be read or priced.
    var dollars: Double?
    var tokens = 0
    /// Why it ended the way it did, when that needs saying.
    var note = ""

    /// The first line, short enough for a row or a commit subject.
    var title: String {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? "Task"
        return line.count > 72 ? String(line.prefix(71)) + "…" : line
    }

    init(text: String) { self.text = text }
}

/// A list of tasks worked through unattended: each by its own agent in its own worktree,
/// under a cap, with the project's check deciding what counts as done.
struct NightShift: Codable, Identifiable, Equatable {
    enum State: String, Codable {
        /// Being put together.
        case draft
        case running
        /// Every task is settled.
        case done
        /// The user stopped it.
        case stopped
        /// Tellurion was quit while it ran.
        case interrupted
    }

    /// Which agent takes the tasks.
    enum Agent: String, Codable, CaseIterable, Identifiable {
        /// Whichever the race scoreboard says wins this kind of task here, else Claude Code.
        case best
        case claude
        case codex

        var id: String { rawValue }
        var title: String {
            switch self {
            case .best: return "Best for each task"
            case .claude: return "Claude Code"
            case .codex: return "Codex"
            }
        }
    }

    struct Settings: Codable, Equatable {
        var agent: Agent = .best
        /// How many tasks are worked on at the same time.
        var atOnce = 2
        /// The cap on one task, in dollars at API prices. Nil: none.
        var taskDollars: Double? = 5
        /// No new task is started once the shift has spent this much. Nil: no limit.
        var totalDollars: Double?
        /// No new task is started after this many hours. Nil: no limit.
        var hours: Double?

        static let atOnceRange = 1...4
    }

    var id = UUID()
    /// The repository the tasks are for.
    var root: String
    var tasks: [NightTask] = []
    var settings = Settings()
    var state: State = .draft
    var started: Date?
    var ended: Date?

    var repoName: String { (root as NSString).lastPathComponent }

    /// What the settled and running tasks have cost so far, where that's known.
    var spent: Double { tasks.compactMap(\.dollars).reduce(0, +) }

    func count(_ state: NightTask.State) -> Int { tasks.filter { $0.state == state }.count }

    /// "4 of 6 finished", for a notification or a heading.
    var headline: String {
        let finished = count(.finished)
        var parts = ["\(finished) of \(tasks.count) finished"]
        let failing = count(.checkFailed)
        if failing > 0 { parts.append("\(failing) with a failing check") }
        let waitingOnUser = count(.needsYou)
        if waitingOnUser > 0 { parts.append("\(waitingOnUser) waiting for you") }
        let other = count(.failed) + count(.overBudget) + count(.stopped)
        if other > 0 { parts.append("\(other) not done") }
        return parts.joined(separator: ", ")
    }

    /// The tasks in what was typed: one per line. Blank lines turn it into paragraphs, each
    /// one task however many lines it has, except a paragraph that is a list ("-", "*" or
    /// "1." on every line), which is still one task per line. The list markers are dropped.
    static func tasks(in text: String) -> [NightTask] {
        let marker = #"^\s*([-*•]|\d+[.)])\s+"#
        func unmarked(_ line: String) -> String {
            var line = line
            if let found = line.range(of: marker, options: .regularExpression) { line.removeSubrange(found) }
            return line.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var paragraphs: [[String]] = [[]]
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if paragraphs.last?.isEmpty == false { paragraphs.append([]) }
            } else {
                paragraphs[paragraphs.count - 1].append(line)
            }
        }
        paragraphs.removeAll(where: \.isEmpty)
        var tasks: [String] = []
        for lines in paragraphs {
            let isList = lines.allSatisfy { $0.range(of: marker, options: .regularExpression) != nil }
            if isList || paragraphs.count == 1 {
                tasks += lines.map(unmarked)
            } else {
                tasks.append(lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n"))
            }
        }
        return tasks.filter { !$0.isEmpty }.map { NightTask(text: $0) }
    }
}

/// What a running shift should do next. Pure: the runner does what it says.
enum NightShiftPlan {
    enum Step: Equatable {
        /// Start these tasks now.
        case start([UUID])
        /// Nothing to start; agents are still working.
        case wait
        /// Nothing more will be started and nobody is working: the shift is over. Tasks
        /// still waiting are marked stopped, with this as the reason.
        case finish(String)
    }

    /// Why no new task may be started, if that's so.
    static func closed(_ shift: NightShift, now: Date) -> String? {
        if let cap = shift.settings.totalDollars, cap > 0, shift.spent >= cap {
            return "The shift reached its limit of \(money(cap))."
        }
        if let hours = shift.settings.hours, hours > 0, let started = shift.started,
           now.timeIntervalSince(started) >= hours * 3600 {
            return hours == 1 ? "The shift's hour was up." : "The shift's \(number(hours)) hours were up."
        }
        return nil
    }

    static func next(_ shift: NightShift, now: Date) -> Step {
        guard shift.state == .running else { return .wait }
        let active = shift.tasks.filter { $0.state.isActive }.count
        let waiting = shift.tasks.filter { $0.state == .waiting }
        if waiting.isEmpty { return active == 0 ? .finish("") : .wait }
        if let why = closed(shift, now: now) { return active == 0 ? .finish(why) : .wait }
        let slots = min(max(shift.settings.atOnce, NightShift.Settings.atOnceRange.lowerBound),
                        NightShift.Settings.atOnceRange.upperBound) - active
        guard slots > 0 else { return .wait }
        return .start(waiting.prefix(slots).map(\.id))
    }

    static func money(_ dollars: Double) -> String {
        dollars >= 100 || dollars == dollars.rounded() ? String(format: "$%.0f", dollars) : String(format: "$%.2f", dollars)
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}

/// What a task's agent is told, around the task itself.
enum NightShiftPrompt {
    static func prompt(for task: NightTask, branch: String, check: String?) -> String {
        """
        \(task.text)

        ---
        You are working unattended: this is a night shift, and nobody will read or answer anything \
        until it's over. So:
        - Don't ask questions. Where something is unclear, make the sensible choice and say which one \
        you made in your summary.
        - You are in your own git worktree, on the branch \(branch). Work only inside it.
        - When the work is done, commit it on this branch with a clear message. Don't push, don't \
        merge, and don't switch branches.
        \(check.map { "- The project's check is `\($0)`. It will be run when you finish, and you'll be told if it fails. Run it yourself first." } ?? "- Run the project's tests or build before you finish, if it has them.")
        - Finish with a short summary: what you changed, what you chose where it was unclear, and \
        anything that still needs a person.
        """
    }

    /// The commit message for work an agent left uncommitted.
    static func commitMessage(for task: NightTask) -> String {
        "Night shift: \(task.title)"
    }
}

/// The morning report, as Markdown: what each task came to.
enum NightShiftReport {
    static func label(_ state: NightTask.State) -> String {
        switch state {
        case .waiting: return "Waiting"
        case .working: return "Working"
        case .checking: return "Checking"
        case .finished: return "Finished"
        case .checkFailed: return "Check failing"
        case .needsYou: return "Waiting for you"
        case .failed: return "Failed"
        case .overBudget: return "Stopped at its cap"
        case .stopped: return "Not started"
        }
    }

    static func duration(_ task: NightTask) -> String? {
        guard let started = task.started, let ended = task.ended else { return nil }
        let minutes = Int((ended.timeIntervalSince(started) / 60).rounded())
        return minutes < 1 ? "under a minute" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// "3 files, +120 −14 · check passed · $1.20 · 14 min"
    static func facts(_ task: NightTask) -> String {
        var parts: [String] = []
        if task.files > 0 { parts.append("\(task.files) file\(task.files == 1 ? "" : "s"), +\(task.added) −\(task.removed)") }
        if let passed = task.checkPassed { parts.append(passed ? "check passed" : "check failed") }
        if let dollars = task.dollars { parts.append(NightShiftPlan.money((dollars * 100).rounded() / 100)) }
        if let time = duration(task) { parts.append(time) }
        return parts.joined(separator: " · ")
    }

    static func markdown(_ shift: NightShift) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        var text = "# Night shift: \(shift.repoName)\n\n"
        if let started = shift.started {
            text += "Started \(formatter.string(from: started))"
            if let ended = shift.ended { text += ", ended \(formatter.string(from: ended))" }
            text += ".\n"
        }
        text += "\(shift.headline). Spent \(NightShiftPlan.money((shift.spent * 100).rounded() / 100)) at API prices.\n"
        for (index, task) in shift.tasks.enumerated() {
            text += "\n## \(index + 1). \(task.title)\n\n**\(label(task.state))**"
            let facts = self.facts(task)
            if !facts.isEmpty { text += " · \(facts)" }
            text += "\n"
            if !task.note.isEmpty { text += "\n\(task.note)\n" }
            if task.checkPassed == false, !task.checkSummary.isEmpty { text += "\nThe check: \(task.checkSummary)\n" }
            if let worktree = task.worktree {
                text += "\nBranch `\(worktree.branch)`"
                if let agent = task.agent { text += ", by \(VerticalTabAgentKind(id: agent).displayName)" }
                text += ".\n"
            }
        }
        return text
    }
}

/// The shifts on disk: the one being put together or run, and the ones before it.
struct NightShiftStore {
    static var folder: URL { AgentTools.root.appendingPathComponent("night-shift", isDirectory: true) }
    static var defaultURL: URL { folder.appendingPathComponent("shifts.json") }
    /// How many finished shifts are kept.
    static let kept = 20

    private struct File: Codable {
        var shifts: [NightShift]
    }

    private static let log = StoredFile.logger("NightShift")

    let url: URL
    /// Newest first.
    private(set) var shifts: [NightShift] = []

    init(url: URL = NightShiftStore.defaultURL) {
        self.url = url
        if case .loaded(let file) = StoredFile.load(File.self, from: url, what: "the night shifts", log: Self.log) {
            shifts = file.shifts.map(Self.afterRestart)
        }
    }

    /// A shift read back from disk can't still be running: its agents' terminals went with
    /// the app. What was in progress is marked as cut short.
    static func afterRestart(_ shift: NightShift) -> NightShift {
        guard shift.state == .running else { return shift }
        var shift = shift
        shift.state = .interrupted
        shift.ended = shift.ended ?? Date()
        for index in shift.tasks.indices where !shift.tasks[index].state.isSettled {
            let wasActive = shift.tasks[index].state.isActive
            shift.tasks[index].state = .stopped
            shift.tasks[index].note = wasActive
                ? "Tellurion was quit while this was being worked on. What was done is in its worktree."
                : "Tellurion was quit before this was started."
        }
        return shift
    }

    @discardableResult
    mutating func save(_ shift: NightShift) -> Bool {
        var all = shifts.filter { $0.id != shift.id }
        all.insert(shift, at: 0)
        shifts = Array(all.prefix(Self.kept))
        return StoredFile.write(json: File(shifts: shifts), to: url, what: "the night shifts", log: Self.log)
    }

    @discardableResult
    mutating func remove(_ id: UUID) -> Bool {
        shifts.removeAll { $0.id == id }
        return StoredFile.write(json: File(shifts: shifts), to: url, what: "the night shifts", log: Self.log)
    }
}
#endif
