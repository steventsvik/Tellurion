#if os(macOS)
import Foundation
import os

/// What the judge made of a race: the entry to keep, and why.
struct AgentRaceVerdict: Codable, Equatable {
    struct Note: Codable, Equatable {
        var good: String
        var risks: String
    }

    /// The contestant to keep, or nil when none of them should be.
    var winner: String?
    var reason: String
    /// By contestant id.
    var notes: [String: Note] = [:]
    /// Who judged: "Claude Code", "Codex", or "the project's check" when that settled it alone.
    var judge: String
    var date = Date()
    /// The state of the entries it was given, so new work makes it out of date.
    var signature = ""
}

/// Asking a model which entry of a race to keep, and reading its answer.
///
/// The judge never learns which agent wrote which entry: they're handed over as "Entry A",
/// "Entry B" in a shuffled order, so a model can't favour its own maker.
enum AgentRaceJudge {
    struct Entry: Equatable {
        let id: String
        let diff: String
        let files: Int
        /// The project's check in this entry's copy; nil when there's no check or it didn't run.
        let checkPassed: Bool?
        var checkSummary = ""
    }

    /// The most of one entry's diff the judge is given, in characters.
    static let diffLimit = 60_000

    static let instructions = """
    You are judging a contest between coding agents. Each was given the same task in its own copy of \
    a project. You see the task and each entry's changes as a diff, with the result of the project's \
    own check where there is one. Decide which single entry the user should keep.

    Judge on, in this order: whether it does what the task asks, correctness (bugs, missed cases), \
    whether the project's check passes, and how little it changes beyond what was needed. A smaller \
    correct change beats a larger one. An entry whose check failed should not win unless every \
    entry's did. If no entry is worth keeping, say so.

    Answer with JSON only: {"winner": "A", "reason": "...", "entries": [{"entry": "A", "good": "...", \
    "risks": "..."}]}. "winner" is an entry's letter, or "none". Keep "reason" to two sentences and \
    each "good" and "risks" to one. Plain words, no markdown.
    """

    static let schema = """
    {"type":"object","properties":{"winner":{"type":"string"},"reason":{"type":"string"},\
    "entries":{"type":"array","items":{"type":"object","properties":{"entry":{"type":"string"},\
    "good":{"type":"string"},"risks":{"type":"string"}},"required":["entry","good","risks"]}}},\
    "required":["winner","reason","entries"]}
    """

    /// The letter each entry goes by, in the order given: A, B, C…
    static func letters(_ ids: [String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
            (String(UnicodeScalar(UInt8(65 + index % 26))), id)
        })
    }

    static func prompt(task: String, entries: [Entry]) -> String {
        var text = "The task:\n\(task)\n"
        for (index, entry) in entries.enumerated() {
            let letter = String(UnicodeScalar(UInt8(65 + index % 26)))
            let check: String
            switch entry.checkPassed {
            case true?: check = "passed"
            case false?: check = "FAILED" + (entry.checkSummary.isEmpty ? "" : " (\(entry.checkSummary))")
            case nil: check = "not run"
            }
            text += """

            ===== Entry \(letter) =====
            Files changed: \(entry.files). The project's check: \(check).
            \(entry.diff.isEmpty ? "(no changes)" : AgentTools.clip(entry.diff, diffLimit))

            """
        }
        return text
    }

    private struct Answer: Decodable {
        struct Entry: Decodable {
            let entry: String
            let good: String?
            let risks: String?
        }
        let winner: String
        let reason: String?
        let entries: [Entry]?
    }

    /// The verdict in the judge's JSON, with its letters turned back into contestants. Nil
    /// when the answer isn't one, or names a winner that wasn't an entry.
    static func verdict(from json: Data, entries: [Entry], judge: String) -> AgentRaceVerdict? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json) else { return nil }
        let ids = letters(entries.map(\.id))
        func id(_ letter: String) -> String? {
            let cleaned = letter.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "Entry ", with: "", options: [.caseInsensitive]).uppercased()
            return ids[cleaned]
        }
        let named = answer.winner.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let none = named.isEmpty || named == "none" || named == "null"
        let winner = none ? nil : id(answer.winner)
        if !none, winner == nil { return nil }
        var verdict = AgentRaceVerdict(winner: winner, reason: tidy(answer.reason ?? ""), judge: judge)
        for entry in answer.entries ?? [] {
            guard let contestant = id(entry.entry) else { continue }
            verdict.notes[contestant] = .init(good: tidy(entry.good ?? ""), risks: tidy(entry.risks ?? ""))
        }
        return verdict
    }

    private static func tidy(_ text: String) -> String {
        AgentTools.clip(text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces), 600)
    }

    /// What can be said without asking anyone: nothing to judge, or the check left one entry
    /// standing. Nil when a judge is needed.
    static func settled(_ entries: [Entry]) -> AgentRaceVerdict? {
        let changed = entries.filter { $0.files > 0 }
        let judge = "the project's check"
        guard !changed.isEmpty else {
            return AgentRaceVerdict(winner: nil, reason: "No entry changed anything.", judge: "nobody")
        }
        let passed = changed.filter { $0.checkPassed == true }
        let failed = changed.filter { $0.checkPassed == false }
        if passed.count == 1, failed.count == changed.count - 1, !failed.isEmpty {
            return AgentRaceVerdict(winner: passed[0].id,
                                    reason: "It is the only entry the project's check passed for.", judge: judge)
        }
        if changed.count == 1, changed[0].checkPassed != false {
            return AgentRaceVerdict(winner: changed[0].id, reason: "It is the only entry that changed anything.",
                                    judge: "nobody")
        }
        return nil
    }

    /// The entries a judge should choose between: those that changed something, without the
    /// ones whose check failed, unless every one's did.
    static func contenders(_ entries: [Entry]) -> [Entry] {
        let changed = entries.filter { $0.files > 0 }
        let standing = changed.filter { $0.checkPassed != false }
        return standing.isEmpty ? changed : standing
    }
}

/// The automatic part of a race: when its agents finish, the project's check runs in each
/// copy, and a judge recommends which one to keep. The user still presses Keep.
///
/// Main thread only. The check and the judge run on its own queue.
final class AgentRaceReferee: ObservableObject {
    static let shared = AgentRaceReferee()

    enum Check: Equatable {
        case running
        case passed
        case failed(String)

        var passed: Bool? {
            switch self {
            case .running: return nil
            case .passed: return true
            case .failed: return false
            }
        }
    }

    /// The project's check in each contestant's copy, by race id + contestant id.
    @Published private(set) var checks: [String: Check] = [:]
    /// By race id.
    @Published private(set) var verdicts: [String: AgentRaceVerdict] = [:]
    @Published private(set) var judging: Set<String> = []
    /// Why the last attempt to judge a race didn't give a verdict.
    @Published private(set) var problems: [String: String] = [:]

    /// The files each copy had when its check last ran.
    private var checked: [String: String] = [:]
    /// The files each copy has now, as of the last look.
    private var fingerprints: [String: String] = [:]
    private var looking: Set<String> = []
    private var loaded: Set<String> = []
    private var runs: [String: HeadlessAgent.Run] = [:]
    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.race-referee", qos: .utility,
                                      attributes: .concurrent)
    private static let log = StoredFile.logger("Races")

    static let autoKey = "RaceAutoJudge"
    /// Whether races are judged by themselves once everyone has finished. On unless turned off.
    static var judgesAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoKey) }
    }

    private static func key(_ race: AgentRace, _ contestant: AgentRace.Contestant) -> String {
        "\(race.id)/\(contestant.id)"
    }

    private static func verdictFile(_ race: AgentRace) -> URL {
        URL(fileURLWithPath: race.directory).appendingPathComponent("verdict.json")
    }

    func check(for race: AgentRace, _ contestant: AgentRace.Contestant) -> Check? {
        checks[Self.key(race, contestant)]
    }

    /// Follows the agents, so a race is refereed whether or not its window is open.
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: VerticalTabsAgents.didChange, object: nil,
                                                          queue: .main) { [weak self] _ in
            guard TellurionSettings.isOn(.races) else { return }
            for race in AgentRaces.shared.races { self?.look(at: race) }
        }
    }

    /// Runs the check for whoever has finished since the last look, and asks the judge when
    /// everyone has and the race is to be judged by itself.
    func look(at race: AgentRace) {
        guard TellurionSettings.isOn(.races) else { return }
        load(race)
        let races = AgentRaces.shared
        let check = TellurionSettings.isOn(.checks) ? ProjectChecks.shared.store.check(for: race.repoRoot) : nil
        for contestant in race.contestants {
            let key = Self.key(race, contestant)
            guard races.activity(for: race, contestant)?.activity == .done, !looking.contains(key),
                  checks[key] != .running else { continue }
            looking.insert(key)
            queue.async { [weak self] in
                let fingerprint = CheckFingerprint.take(contestant.worktree) ?? ""
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.looking.remove(key)
                    self.fingerprints[key] = fingerprint
                    if let check, self.checked[key] != fingerprint {
                        self.run(check, for: contestant, of: race, at: fingerprint)
                    } else {
                        self.judgeIfReady(race)
                    }
                }
            }
        }
    }

    private func run(_ check: ProjectCheck, for contestant: AgentRace.Contestant, of race: AgentRace, at fingerprint: String) {
        let key = Self.key(race, contestant)
        checks[key] = .running
        checked[key] = fingerprint
        let log = URL(fileURLWithPath: race.directory).appendingPathComponent("\(contestant.id)-check.log")
        queue.async { [weak self] in
            let outcome = CheckRunner.run(command: check.command, in: contestant.worktree, timeout: check.timeout, log: log)
            DispatchQueue.main.async {
                guard let self, AgentRaces.shared.races.contains(where: { $0.id == race.id }) else { return }
                self.checks[key] = outcome.state == .passed ? .passed : .failed(outcome.summary)
                self.judgeIfReady(race)
            }
        }
    }

    /// The state of every entry's files, for telling whether a verdict still describes them.
    private func signature(of race: AgentRace) -> String {
        race.contestants.map { fingerprints[Self.key(race, $0)] ?? "" }.joined(separator: "\u{1}")
    }

    private func judgeIfReady(_ race: AgentRace) {
        guard Self.judgesAutomatically, !judging.contains(race.id) else { return }
        let races = AgentRaces.shared
        let open = race.contestants.filter { races.surface(for: race, $0) != nil }
        let settled = open.allSatisfy {
            let activity = races.activity(for: race, $0)?.activity
            return activity == .done || activity == .failed
        }
        let finished = open.filter { races.activity(for: race, $0)?.activity == .done }
        guard settled, !finished.isEmpty,
              finished.allSatisfy({ fingerprints[Self.key(race, $0)] != nil }),
              !race.contestants.contains(where: { checks[Self.key(race, $0)] == .running }),
              verdicts[race.id]?.signature != signature(of: race) else { return }
        judge(race)
    }

    /// Asks the judge now, whatever the setting. The verdict replaces any earlier one.
    func judge(_ race: AgentRace) {
        guard !judging.contains(race.id) else { return }
        judging.insert(race.id)
        problems.removeValue(forKey: race.id)
        let signature = self.signature(of: race)
        let group = DispatchGroup()
        var diffs: [String: AgentRaceDiff] = [:]
        for contestant in race.contestants {
            group.enter()
            AgentRaces.shared.diff(contestant) { diff in
                diffs[contestant.id] = diff
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            // Shuffled, so the order the agents were started in tells the judge nothing.
            let entries = race.contestants.shuffled().map { contestant -> AgentRaceJudge.Entry in
                let check = self.checks[Self.key(race, contestant)]
                var summary = ""
                if case .failed(let why)? = check { summary = why }
                return AgentRaceJudge.Entry(id: contestant.id, diff: diffs[contestant.id]?.text ?? "",
                                            files: diffs[contestant.id]?.files.count ?? 0,
                                            checkPassed: check?.passed, checkSummary: summary)
            }
            if let settled = AgentRaceJudge.settled(entries) {
                self.finish(race, verdict: settled, signature: signature)
                return
            }
            self.ask(race, entries: AgentRaceJudge.contenders(entries), signature: signature)
        }
    }

    private func ask(_ race: AgentRace, entries: [AgentRaceJudge.Entry], signature: String) {
        let run = HeadlessAgent.Run()
        runs[race.id] = run
        queue.async { [weak self] in
            // Claude Code when it's here, otherwise Codex: the entries carry no names either way.
            let engine = HeadlessAgent.Engine.installed().first
            let tool = engine.flatMap { ToolPath.find($0.rawValue) }
            var verdict: AgentRaceVerdict?
            var problem: String?
            if let engine, let tool {
                let arguments = HeadlessAgent.arguments(engine, instructions: AgentRaceJudge.instructions,
                                                        schema: AgentRaceJudge.schema, session: nil)
                let body = AgentRaceJudge.prompt(task: race.task, entries: entries)
                let prompt = HeadlessAgent.prompt(engine, instructions: AgentRaceJudge.instructions, session: nil, body: body)
                let parsed = HeadlessAgent.parse(HeadlessAgent.run(run, tool: tool, arguments: arguments, input: Data(prompt.utf8)),
                                                 engine: engine)
                verdict = parsed.json.flatMap { AgentRaceJudge.verdict(from: $0, entries: entries, judge: engine.title) }
                if verdict == nil {
                    problem = run.isStopped ? "The judge was stopped or took too long." :
                        (parsed.error ?? "The judge's answer couldn't be read.")
                }
            } else {
                problem = "Judging needs Claude Code or Codex installed."
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.runs.removeValue(forKey: race.id)
                if let verdict {
                    self.finish(race, verdict: verdict, signature: signature)
                } else {
                    self.judging.remove(race.id)
                    self.problems[race.id] = problem
                }
            }
        }
    }

    private func finish(_ race: AgentRace, verdict: AgentRaceVerdict, signature: String) {
        judging.remove(race.id)
        guard AgentRaces.shared.races.contains(where: { $0.id == race.id }) else { return }
        var verdict = verdict
        verdict.signature = signature
        verdicts[race.id] = verdict
        let file = Self.verdictFile(race)
        queue.async { StoredFile.write(json: verdict, to: file, what: "a race's verdict", log: Self.log) }
    }

    /// A verdict from before the app was restarted.
    private func load(_ race: AgentRace) {
        guard loaded.insert(race.id).inserted else { return }
        let file = Self.verdictFile(race)
        queue.async { [weak self] in
            guard case .loaded(let verdict) = StoredFile.load(AgentRaceVerdict.self, from: file,
                                                              what: "a race's verdict", log: Self.log) else { return }
            DispatchQueue.main.async {
                guard let self, self.verdicts[race.id] == nil else { return }
                self.verdicts[race.id] = verdict
            }
        }
    }

    /// Whether the verdict was given for the entries as they are now.
    func isCurrent(_ verdict: AgentRaceVerdict, for race: AgentRace) -> Bool {
        let now = signature(of: race)
        // Nothing has been looked at since a restart: there is nothing newer to compare with.
        return verdict.signature == now || race.contestants.allSatisfy { fingerprints[Self.key(race, $0)] == nil }
    }

    /// The race is gone: its checks and verdict go with it.
    func forget(_ race: AgentRace) {
        runs.removeValue(forKey: race.id)?.stop()
        judging.remove(race.id)
        verdicts.removeValue(forKey: race.id)
        problems.removeValue(forKey: race.id)
        loaded.remove(race.id)
        for contestant in race.contestants {
            let key = Self.key(race, contestant)
            checks.removeValue(forKey: key)
            checked.removeValue(forKey: key)
            fingerprints.removeValue(forKey: key)
        }
    }
}
#endif
