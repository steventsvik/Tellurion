#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Best-of-N: several agents take the same task at once, each in its own git worktree (a
/// separate copy of the project on its own branch), so they can't interfere with each other
/// or with the user's files. Their results are compared side by side, and the chosen one's
/// changes are applied to the real project.
struct AgentRace: Codable, Identifiable, Equatable {
    struct Contestant: Codable, Identifiable, Equatable {
        /// e.g. "claude-1".
        let id: String
        let agent: String
        let worktree: String
        let branch: String
        /// Commit holding the starting point (HEAD plus any uncommitted changes that were copied in).
        let baseline: String

        var kind: VerticalTabAgentKind { VerticalTabAgentKind(id: agent) }
        var name: String {
            let number = id.split(separator: "-").last.map(String.init) ?? ""
            return "\(kind.displayName) \(number)"
        }
    }

    let id: String
    let task: String
    let repoRoot: String
    let directory: String
    let created: Date
    let contestants: [Contestant]

    var repoName: String { (repoRoot as NSString).lastPathComponent }

    /// Whether a race read from `folder` is one this app could have written there. The file
    /// is plain JSON any program running as you can write, and what's in it becomes git
    /// arguments and the folder that Clean Up deletes: its folder is the one it was found
    /// in, the copies are inside that, and commits and branches are what they say they are.
    func isSound(in folder: URL) -> Bool {
        let home = folder.path.hasSuffix("/") ? String(folder.path.dropLast()) : folder.path
        guard id == folder.lastPathComponent, directory == home || directory == home + "/",
              repoRoot.hasPrefix("/"), (1...12).contains(contestants.count),
              Set(contestants.map(\.id)).count == contestants.count else { return false }
        return contestants.allSatisfy { contestant in
            AgentWorktrees.isCommit(contestant.baseline) && AgentWorktrees.isValidBranch(contestant.branch)
                && AgentWorktrees.isInside(contestant.worktree, home)
                && contestant.id.range(of: #"^[a-z0-9]+-[0-9]{1,3}\z"#, options: .regularExpression) != nil
        }
    }
}

/// Changes one contestant has made since the baseline.
struct AgentRaceDiff: Equatable {
    var files: [(path: String, added: Int, removed: Int)] = []
    var text = ""
    var error: String?

    var added: Int { files.reduce(0) { $0 + $1.added } }
    var removed: Int { files.reduce(0) { $0 + $1.removed } }

    static func == (a: AgentRaceDiff, b: AgentRaceDiff) -> Bool {
        a.text == b.text && a.error == b.error && a.files.map(\.path) == b.files.map(\.path)
    }
}

final class AgentRaces: ObservableObject {
    static let shared = AgentRaces()

    @Published private(set) var races: [AgentRace] = []
    /// Contestant terminals (tabs, or tiles on a board) opened in this run of the app, by race
    /// id + contestant id.
    private var tabs: [String: Weak<Ghostty.SurfaceView>] = [:]
    /// The kind of task each race is, where the user corrected it in the race window.
    @Published private(set) var corrected: [String: AgentRaceCategory] = [:]
    /// What the wording of each race's task says it is, worked out once.
    private var classified: [String: AgentRaceCategory] = [:]
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.races", qos: .userInitiated)

    static var directory: URL { AgentTools.root.appendingPathComponent("races", isDirectory: true) }

    private init() {
        load()
    }

    /// Races survive restarts (their worktrees are on disk), so they can still be compared and cleaned up.
    /// Read on the race queue: a folder per race, and this runs as the app starts.
    private func load() {
        queue.async {
            let saved = Self.saved()
            DispatchQueue.main.async {
                // A race started before the read finished is already in the list.
                let known = Set(self.races.map(\.id))
                self.races = (self.races + saved.filter { !known.contains($0.id) }).sorted { $0.created > $1.created }
            }
        }
    }

    /// The races on disk.
    private static func saved() -> [AgentRace] {
        OffMain.require("reading the saved races")
        let dirs = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("race.json")),
                  let race = try? decoder.decode(AgentRace.self, from: data), race.isSound(in: dir) else { return nil }
            return race
        }
    }

    /// The contestant's terminal, while it's open.
    func surface(for race: AgentRace, _ contestant: AgentRace.Contestant) -> Ghostty.SurfaceView? {
        guard let surface = tabs["\(race.id)/\(contestant.id)"]?.value,
              TerminalWindows.controller(for: surface) != nil else { return nil }
        return surface
    }

    func activity(for race: AgentRace, _ contestant: AgentRace.Contestant) -> VerticalTabAgentInfo? {
        surface(for: race, contestant).flatMap { VerticalTabsAgents.shared.info(for: $0) }
    }

    /// The kind of task the race is, for the scoreboard: the user's correction, or else what
    /// the task's wording says.
    func category(of race: AgentRace) -> AgentRaceCategory {
        if let category = corrected[race.id] ?? classified[race.id] { return category }
        let category = AgentRaceCategory.classify(race.task)
        classified[race.id] = category
        return category
    }

    func setCategory(_ category: AgentRaceCategory, for race: AgentRace) {
        corrected[race.id] = category
    }

    /// What's known about each contestant right now, by contestant id, for the scoreboard.
    private func facts(of race: AgentRace) -> [String: AgentRaceFacts] {
        var facts: [String: AgentRaceFacts] = [:]
        for contestant in race.contestants {
            guard let surface = surface(for: race, contestant) else { continue }
            // The check as it ran in this contestant's own copy; a pane's own result is about
            // the project the race was started from, not this copy.
            let passed = AgentRaceReferee.shared.check(for: race, contestant)?.passed
            facts[contestant.id] = AgentRaceFacts(info: VerticalTabsAgents.shared.info(for: surface),
                                                  checkPassed: passed ?? AgentRaceScores.checkPassed(surface))
        }
        return facts
    }

    /// The scoreboard's record of the race as it stands. Runs git and reads the ends of the
    /// transcripts, so it's for the race queue.
    private static func scoreRecord(_ race: AgentRace, category: AgentRaceCategory, winner: String?,
                                    facts: [String: AgentRaceFacts]) -> AgentRaceRecord {
        var diffs: [String: AgentRaceDiff] = [:]
        for contestant in race.contestants {
            diffs[contestant.id] = computeDiff(contestant, binary: true).diff
        }
        return AgentRaceRecord(race: race, category: category, winner: winner,
                               facts: facts.mapValues { $0.resolvingModel() }, diffs: diffs)
    }

    /// A race terminal: a purple tab, or a tile when the race was started from a board.
    private func open(_ config: Ghostty.SurfaceConfiguration, title: String, from owner: BaseTerminalController) -> Ghostty.SurfaceView? {
        guard let surface = TerminalWindows.newTerminal(owner.ghostty, from: owner, config: config, title: title) else { return nil }
        (TerminalWindows.controller(for: surface)?.window as? TerminalWindow)?.tabColor = .purple
        return surface
    }

    // MARK: Starting

    /// Creates a worktree per contestant, then opens a tab for each running its agent on the task.
    func start(task: String, folder: String, counts: [VerticalTabAgentKind: Int], includeChanges: Bool,
               from owner: BaseTerminalController, completion: @escaping (Result<AgentRace, RaceError>) -> Void) {
        queue.async {
            let result = Self.prepare(task: task, folder: folder, counts: counts, includeChanges: includeChanges)
            DispatchQueue.main.async {
                if case .success(let race) = result {
                    self.races.insert(race, at: 0)
                    self.openTabs(for: race, from: owner)
                }
                completion(result)
            }
        }
    }

    struct RaceError: Error { let message: String }

    private static func prepare(task: String, folder: String, counts: [VerticalTabAgentKind: Int],
                                includeChanges: Bool) -> Result<AgentRace, RaceError> {
        guard let root = AgentTools.repoRoot(of: folder) else {
            return .failure(RaceError(message: "This folder isn't in a git repository. Races need git to make separate copies (run `git init` and make a commit first)."))
        }
        let head = AgentTools.git(["rev-parse", "HEAD"], in: root)
        guard head.ok else {
            return .failure(RaceError(message: "The repository has no commits yet. Make a first commit, then start the race."))
        }
        let headSHA = head.output.trimmingCharacters(in: .whitespacesAndNewlines)

        // Uncommitted work: tracked changes as a stash commit, untracked files copied over.
        let stash = includeChanges
            ? AgentTools.git(["stash", "create"], in: root).output.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let untracked = includeChanges
            ? AgentTools.git(["ls-files", "--others", "--exclude-standard", "-z"], in: root).output
                .split(separator: "\0").map(String.init) : []

        let stamp = AgentTools.timestamp()
        let id = "\((root as NSString).lastPathComponent)-\(stamp)"
        let dir = directory.appendingPathComponent(id, isDirectory: true)
        let fm = FileManager.default
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            return .failure(RaceError(message: "Couldn't create \(dir.path): \(error.localizedDescription)"))
        }

        var contestants: [AgentRace.Contestant] = []
        for kind in AgentHandoff.targets {
            for n in 0..<(counts[kind] ?? 0) {
                let cid = "\(kind.rawValue)-\(n + 1)"
                let worktree = dir.appendingPathComponent(cid).path
                let branch = "race/\(stamp)/\(cid)"
                let add = AgentTools.git(["worktree", "add", "-q", "-b", branch, worktree, headSHA], in: root)
                guard add.ok else {
                    return .failure(RaceError(message: "git worktree failed: \(add.error)"))
                }
                if !stash.isEmpty {
                    AgentTools.git(["stash", "apply", "--quiet", stash], in: worktree)
                }
                for path in untracked {
                    let target = (worktree as NSString).appendingPathComponent(path)
                    try? fm.createDirectory(atPath: (target as NSString).deletingLastPathComponent,
                                            withIntermediateDirectories: true)
                    try? fm.copyItem(atPath: (root as NSString).appendingPathComponent(path), toPath: target)
                }
                // Commit the starting point so each agent's diff shows only its own work.
                AgentTools.git(["add", "-A"], in: worktree)
                AgentTools.git(["-c", "user.name=Tellurion", "-c", "user.email=race@ghostty-extreme.local",
                                "commit", "-q", "--no-verify", "--allow-empty", "-m", "Race baseline"], in: worktree)
                let baseline = AgentTools.git(["rev-parse", "HEAD"], in: worktree).output
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                contestants.append(.init(id: cid, agent: kind.rawValue, worktree: worktree, branch: branch, baseline: baseline))
            }
        }

        let prompt = """
        \(task)

        (You're one of several agents working on this same task independently, each in a separate copy of the \
        project. Work only inside this folder. When you're done, give a short summary of what you changed and why.)
        """
        try? prompt.write(to: dir.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)

        let race = AgentRace(id: id, task: task, repoRoot: root, directory: dir.path, created: Date(), contestants: contestants)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        StoredFile.write(json: race, to: dir.appendingPathComponent("race.json"), what: "an agent race",
                         log: StoredFile.logger("Race"), encoder: encoder)
        return .success(race)
    }

    private func openTabs(for race: AgentRace, from owner: BaseTerminalController) {
        let promptFile = URL(fileURLWithPath: race.directory).appendingPathComponent("task.md")
        for contestant in race.contestants {
            var config = Ghostty.SurfaceConfiguration()
            config.workingDirectory = contestant.worktree
            config.initialInput = AgentTools.agentCommand(contestant.kind, promptFile: promptFile)
            AgentTrust.prepare(folder: contestant.worktree, agent: contestant.kind, worktreeOf: race.repoRoot)
            guard let surface = open(config, title: "Race · \(contestant.name)", from: owner) else { continue }
            tabs["\(race.id)/\(contestant.id)"] = Weak(surface)
        }
        // Stay on the tab the race was started from; the compare window shows progress.
        owner.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Comparing

    /// Everything the contestant changed since the baseline, including new files. Doesn't touch
    /// git's index, so it's safe while the agent is still working.
    func diff(_ contestant: AgentRace.Contestant, completion: @escaping (AgentRaceDiff) -> Void) {
        queue.async {
            let result = Self.computeDiff(contestant, binary: false)
            DispatchQueue.main.async { completion(result.diff) }
        }
    }

    private static func computeDiff(_ c: AgentRace.Contestant, binary: Bool) -> (diff: AgentRaceDiff, patch: String) {
        var diff = AgentRaceDiff()
        guard FileManager.default.fileExists(atPath: c.worktree) else {
            diff.error = "This copy was deleted."
            return (diff, "")
        }
        let flags = (binary ? ["--binary"] : ["--no-color"]) + AgentTools.diffGuards
        var patch = AgentTools.git(["diff"] + flags + [c.baseline], in: c.worktree).output
        for line in AgentTools.git(["diff"] + AgentTools.diffGuards + ["--numstat", c.baseline], in: c.worktree).output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 2)
            guard parts.count == 3 else { continue }
            diff.files.append((String(parts[2]), Int(parts[0]) ?? 0, Int(parts[1]) ?? 0))
        }
        let untracked = AgentTools.git(["ls-files", "--others", "--exclude-standard", "-z"], in: c.worktree).output
            .split(separator: "\0").map(String.init)
        for path in untracked.prefix(200) {
            let added = AgentTools.git(["diff", "--no-index"] + flags + ["--", "/dev/null", path], in: c.worktree).output
            patch += added
            let lines = added.split(separator: "\n").filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count
            diff.files.append((path, lines, 0))
        }
        diff.text = binary ? "" : AgentTools.clip(patch, 400_000)
        return (diff, patch)
    }

    /// Applies the contestant's changes to the real project's working tree. When that works,
    /// the race is decided and goes on the scoreboard with this contestant as the winner.
    func keep(_ contestant: AgentRace.Contestant, of race: AgentRace, completion: @escaping (String?) -> Void) {
        let facts = self.facts(of: race)
        let category = self.category(of: race)
        queue.async {
            let patch = Self.computeDiff(contestant, binary: true).patch
            guard !patch.isEmpty else {
                DispatchQueue.main.async { completion("\(contestant.name) hasn't changed anything yet.") }
                return
            }
            let file = URL(fileURLWithPath: race.directory).appendingPathComponent("\(contestant.id).patch")
            try? patch.write(to: file, atomically: true, encoding: .utf8)
            let result = AgentTools.git(["apply", "--whitespace=nowarn", file.path], in: race.repoRoot)
            let record = result.ok ? Self.scoreRecord(race, category: category, winner: contestant.id, facts: facts) : nil
            DispatchQueue.main.async {
                if let record { AgentRaceScores.shared.record(record) }
                completion(result.ok ? nil : """
                The changes don't apply cleanly to your project (it probably changed since the race started).

                \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))

                The patch is saved at \(file.path), and the work is on branch \(contestant.branch).
                """)
            }
        }
    }

    /// Opens Claude Code in the project with a prompt to compare every contestant's work.
    func judge(_ race: AgentRace, from owner: BaseTerminalController) {
        let entries = race.contestants.map {
            "- \($0.name): folder \($0.worktree), compare with `git -C \(AgentTools.shellQuote($0.worktree)) diff \($0.baseline)` plus any new untracked files"
        }.joined(separator: "\n")
        let prompt = """
        Several coding agents each solved the same task independently, in separate copies of this project.

        The task:
        \(race.task)

        Their work:
        \(entries)

        Compare the solutions. For each one, say what it does well and what's wrong or risky (bugs, missing edge \
        cases, unnecessary changes). Then recommend which one to keep and why, and anything worth borrowing from \
        the others. Don't modify any files.
        """
        guard let file = AgentTools.writePrompt(prompt, folder: "races/\(race.id)", name: "judge.md") else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = race.repoRoot
        config.initialInput = AgentTools.agentCommand(.claude, promptFile: file)
        _ = open(config, title: "Race · Judge", from: owner)
    }

    /// Closes the race's tabs, deletes its worktrees and branches, and forgets it. A race
    /// nobody was kept from goes on the scoreboard as one without a winner, if anyone finished.
    func cleanUp(_ race: AgentRace) {
        let undecided = !AgentRaceScores.shared.isDecided(race.id)
        let facts = undecided ? self.facts(of: race) : [:]
        let category = self.category(of: race)
        corrected.removeValue(forKey: race.id)
        classified.removeValue(forKey: race.id)
        AgentRaceReferee.shared.forget(race)
        for contestant in race.contestants {
            if let surface = surface(for: race, contestant) { TerminalWindows.close(surface) }
            tabs.removeValue(forKey: "\(race.id)/\(contestant.id)")
        }
        races.removeAll { $0.id == race.id }
        queue.async {
            if undecided, facts.values.contains(where: { $0.activity == .done }) {
                let record = Self.scoreRecord(race, category: category, winner: nil, facts: facts)
                if record.countsWithoutWinner {
                    DispatchQueue.main.async { AgentRaceScores.shared.record(record) }
                }
            }
            for contestant in race.contestants {
                AgentTools.git(["worktree", "remove", "--force", contestant.worktree], in: race.repoRoot)
                AgentTools.git(["branch", "-D", contestant.branch], in: race.repoRoot)
            }
            AgentTools.git(["worktree", "prune"], in: race.repoRoot)
            try? FileManager.default.removeItem(atPath: race.directory)
        }
    }
}
#endif
