#if os(macOS)
import Foundation

/// What's kept about a project's orchestrator between launches: its goal, turn limit, engine,
/// controls and which panes were wired with which roles. Its log and whether it was running aren't
/// kept: an orchestrator always comes back stopped.
struct ClassicOrchestratorRecord: Codable, Equatable {
    struct Member: Codable, Equatable {
        /// The pane's terminal id; restored windows keep their panes' ids.
        var pane: String
        var role: String?
        /// What it was called, for when its terminal is gone.
        var name: String?
        /// The agent that started it, if one did.
        var startedBy: Starter?
        /// When its terminal was first found gone (seconds since 1970): it's forgotten a week on.
        var missingSince: Double?
    }

    /// An agent that started another: its pane, and what it was called then.
    struct Starter: Codable, Equatable {
        var pane: String
        var name: String

        var checked: Starter? {
            guard let id = UUID(uuidString: pane), let name = ManagerName.clean(name) else { return nil }
            return Starter(pane: id.uuidString, name: name)
        }
    }

    var goal: String?
    var turns: Int?
    /// `HeadlessAgent.Engine`'s name.
    var engine: String?
    var members: [Member]?
    /// The model its brain runs on and what it may start by itself.
    var controls: OrchestratorControls?
    /// The run it's on (see `OrchestratorJournal`), so it comes back with its log.
    var run: String?
    /// The panes you stopped it managing, so it doesn't take them on again by itself after a relaunch.
    var leftOut: [String]?
    /// What you call it.
    var name: String?
    /// When you or the manager last said or did something here (seconds since 1970).
    var active: Double?
    /// Where its run stood when that was last written, so the list can say so without reading the run.
    var last: Last?

    struct Last: Codable, Equatable {
        /// The run this is about.
        var run: String
        /// "done" or "stopped"; nil for a run that was still going, or was cut short.
        var ending: String?
        var turn: Int
        /// A plan was waiting for you.
        var plan: Bool?
        /// The manager's last words.
        var says: String?

        var checked: Last? {
            guard let id = UUID(uuidString: run) else { return nil }
            return Last(run: id.uuidString, ending: ending.flatMap { ["done", "stopped"].contains($0) ? $0 : nil }, turn: min(max(turn, 0), 10_000),
                        plan: plan == true ? true : nil, says: says.map { OrchestratorTeams.clip($0, 200) })
        }
    }

    /// A time from the file, unless it's no time at all or one that hasn't come yet.
    static func time(_ seconds: Double?, now: Date = Date()) -> Double? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return min(seconds, now.timeIntervalSince1970)
    }

    /// The turn limits on offer.
    static let turnChoices = [4, 8, 12, 20, 40]

    /// The record as it's safe to use: the file is plain JSON that any program running as
    /// you can write, so texts are cut to size, the limit is one of ours and the engine and
    /// pane ids must be real.
    var checked: ClassicOrchestratorRecord {
        var record = self
        record.goal = goal.map { OrchestratorTeams.clip($0.trimmingCharacters(in: .whitespacesAndNewlines), 4000) }
        if record.goal?.isEmpty == true { record.goal = nil }
        record.turns = turns.flatMap { Self.turnChoices.contains($0) ? $0 : nil }
        record.engine = engine.flatMap { HeadlessAgent.Engine(rawValue: $0)?.rawValue }
        var seen = Set<String>()
        record.members = members?.prefix(OrchestratorTeams.maxAgents).compactMap { member in
            guard let id = UUID(uuidString: member.pane), seen.insert(id.uuidString).inserted else { return nil }
            let role = member.role.map { OrchestratorTeams.clip($0.trimmingCharacters(in: .whitespacesAndNewlines), 60) }
            return Member(pane: id.uuidString, role: role?.isEmpty == false ? role : nil, name: ManagerName.clean(member.name),
                          startedBy: member.startedBy?.checked, missingSince: Self.time(member.missingSince))
        }
        if record.members?.isEmpty == true { record.members = nil }
        record.controls = controls.map(\.checked).flatMap { $0.isEmpty ? nil : $0 }
        record.run = run.flatMap { UUID(uuidString: $0)?.uuidString }
        // In the order they were taken off; past the limit the latest are kept.
        var out = Set<String>()
        record.leftOut = leftOut.map { ids in
            Array(ids.compactMap { UUID(uuidString: $0)?.uuidString }.filter { out.insert($0).inserted }.suffix(200))
        }
        if record.leftOut?.isEmpty == true { record.leftOut = nil }
        record.name = ManagerName.clean(name)
        record.active = Self.time(active)
        // Only about the run it's on.
        record.last = last?.checked.flatMap { $0.run == record.run ? $0 : nil }
        return record
    }

    /// A date alone keeps nothing: there's a team only while there's something else to it.
    var isEmpty: Bool { goal == nil && turns == nil && engine == nil && members == nil && controls == nil && run == nil && leftOut == nil && name == nil }
}

/// The file the records are in, keyed by project root.
struct ClassicOrchestratorStore {
    private struct File: Codable {
        var projects: [String: ClassicOrchestratorRecord]
    }

    let file: URL
    private static let log = StoredFile.logger("Orchestrator")

    static var standard: ClassicOrchestratorStore {
        ClassicOrchestratorStore(file: AgentTools.root.appendingPathComponent("orchestrators.json"))
    }

    /// Every project's record. A file that can't be read is set aside (see StoredFile.load)
    /// and this starts empty.
    func load() -> [String: ClassicOrchestratorRecord] {
        let loaded = StoredFile.load(File.self, from: file, what: "the orchestrators", log: Self.log)
        return (loaded.value?.projects ?? [:]).mapValues(\.checked).filter { !$0.value.isEmpty }
    }

    @discardableResult
    func save(_ records: [String: ClassicOrchestratorRecord]) -> Bool {
        StoredFile.write(json: File(projects: records.filter { !$0.value.isEmpty }), to: file, what: "the orchestrators", log: Self.log)
    }
}
#endif
