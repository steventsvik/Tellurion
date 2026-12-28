#if os(macOS)
import Combine
import Foundation

/// A saved team: a manager (an orchestrator) with its name, goal and settings, the folder it
/// works in, and its members as they'd be started again. Opening one starts and wires what
/// isn't running yet; nothing in it starts by itself. Both editions read the same record.
struct SavedTeam: Codable, Identifiable, Equatable {
    struct Member: Codable, Identifiable, Equatable {
        var id = UUID()
        /// The agent's program ("claude", "codex", …), or `OrchestratorControls.shell`.
        var program: String
        var role: String?
        /// Its tab's name.
        var name: String?
        /// Where it runs, when that isn't the team's folder.
        var folder: String?
        /// The account profile it ran on (`BoardAccount`'s id); nil for your usual sign-in.
        var account: String?
        var model: String?
        /// The session it was on when the team was saved.
        var session: String?

        /// What it's called where it's listed: its tab's name, or its agent's.
        var title: String { name ?? SavedTeam.title(ofProgram: program) }
    }

    var id = UUID()
    /// The team's name.
    var name: String
    /// What you call its manager; nil for a plain "Manager".
    var manager: String?
    /// The project it works in: its manager is that folder's orchestrator.
    var folder: String
    var goal: String?
    var turns: Int?
    /// `HeadlessAgent.Engine`'s name.
    var engine: String?
    var controls: OrchestratorControls?
    var members: [Member] = []
    /// When it was last opened.
    var opened: Date?

    static let maxSetups = 200
    static let defaultName = "Team"

    init(id: UUID = UUID(), name: String, manager: String? = nil, folder: String, goal: String? = nil, turns: Int? = nil,
         engine: String? = nil, controls: OrchestratorControls? = nil, members: [Member] = []) {
        self.id = id
        self.name = name
        self.manager = manager
        self.folder = folder
        self.goal = goal
        self.turns = turns
        self.engine = engine
        self.controls = controls
        self.members = members
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, manager, folder, goal, turns, engine, controls, members, opened
    }

    /// A member that can't be decoded is left out; the team still loads.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? Self.defaultName
        manager = try? values.decodeIfPresent(String.self, forKey: .manager)
        folder = try values.decode(String.self, forKey: .folder)
        goal = try? values.decodeIfPresent(String.self, forKey: .goal)
        turns = try? values.decodeIfPresent(Int.self, forKey: .turns)
        engine = try? values.decodeIfPresent(String.self, forKey: .engine)
        controls = try? values.decodeIfPresent(OrchestratorControls.self, forKey: .controls)
        members = (try? values.decodeIfPresent(LossyArray<Member>.self, forKey: .members))?.elements ?? []
        opened = try? values.decodeIfPresent(Date.self, forKey: .opened)
    }

    // MARK: Checking

    /// One line, trimmed and cut to `length`; nil when nothing is left.
    static func line(_ text: String?, _ length: Int) -> String? {
        guard let text else { return nil }
        let flat = text.components(separatedBy: .newlines).joined(separator: " ")
            .components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.isEmpty ? nil : OrchestratorTeams.clip(flat, length)
    }

    /// A folder as it's safe to start something in: a full path, tidied; nil for anything else.
    static func path(_ text: String?) -> String? {
        guard let text, text.hasPrefix("/"), text.utf8.count <= 1024,
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let tidy = (text as NSString).standardizingPath
        return tidy.hasPrefix("/") ? tidy : nil
    }

    static func title(ofProgram program: String) -> String {
        AgentCLI.catalog.first { $0.binary == program }?.kind.displayName ?? "Terminal"
    }

    /// The team as it's safe to use, or nil when it has no folder to work in. The file is plain
    /// JSON that any program running as you can write, so texts are one line and cut to size,
    /// programs are ones we know, and ids, sessions and models have to look like what they are.
    var checked: SavedTeam? {
        guard let folder = Self.path(folder) else { return nil }
        var setup = self
        setup.folder = folder
        setup.name = Self.line(name, 60) ?? Self.defaultName
        setup.manager = Self.line(manager, 40)
        setup.goal = goal.map { OrchestratorTeams.clip($0.trimmingCharacters(in: .whitespacesAndNewlines), 4000) }
        if setup.goal?.isEmpty == true { setup.goal = nil }
        setup.turns = turns.flatMap { ClassicOrchestratorRecord.turnChoices.contains($0) ? $0 : nil }
        setup.engine = engine.flatMap { HeadlessAgent.Engine(rawValue: $0)?.rawValue }
        setup.controls = controls.map(\.checked).flatMap { $0.isEmpty ? nil : $0 }
        var seen = Set<UUID>()
        setup.members = members.compactMap { member -> Member? in
            guard OrchestratorControls.startable.contains(member.program), seen.insert(member.id).inserted else { return nil }
            var next = member
            next.role = Self.line(member.role, 60)
            next.name = Self.line(member.name, 40)
            next.folder = Self.path(member.folder).flatMap { $0 == folder ? nil : $0 }
            next.account = member.account.flatMap { UUID(uuidString: $0)?.uuidString }
            next.model = member.model.flatMap { OrchestratorControls.isModelName($0) ? $0 : nil }
            next.session = member.session.flatMap { UUID(uuidString: $0)?.uuidString }
            return next
        }
        setup.members = Array(setup.members.prefix(OrchestratorTeams.maxAgents))
        return setup
    }
}

/// The file the saved teams are in.
struct SavedTeamStore {
    let file: URL
    private static let log = StoredFile.logger("Teams")

    static var standard: SavedTeamStore {
        SavedTeamStore(file: AgentTools.root.appendingPathComponent("teams.json"))
    }

    /// Every saved team. A file that can't be read is set aside and this starts empty; a team
    /// that can't be decoded is skipped (the file as it was is kept beside it), the rest load.
    func load() -> [SavedTeam] {
        let loaded = StoredFile.loadList(SavedTeam.self, from: file, what: "the saved teams", log: Self.log).value ?? []
        var seen = Set<UUID>()
        return Array(loaded.compactMap(\.checked).filter { seen.insert($0.id).inserted }.prefix(SavedTeam.maxSetups))
    }

    @discardableResult
    func save(_ setups: [SavedTeam]) -> Bool {
        StoredFile.write(json: setups, to: file, what: "the saved teams", log: Self.log)
    }
}

/// Your saved teams: the list, and saving, renaming, duplicating and deleting one. None of it
/// touches a terminal or a manager; that's `SavedTeamActions`.
final class SavedTeamList: ObservableObject {
    static let shared = SavedTeamList(store: .standard)

    @Published private(set) var list: [SavedTeam]
    /// The team each folder's manager was last opened from or saved as, while the app runs.
    @Published private(set) var current: [String: UUID] = [:]

    private let store: SavedTeamStore

    init(store: SavedTeamStore) {
        self.store = store
        list = store.load()
    }

    func team(_ id: UUID) -> SavedTeam? { list.first { $0.id == id } }

    /// The team with this name, whatever its capitals: asked before one is saved over.
    func team(named name: String) -> SavedTeam? {
        guard let name = SavedTeam.line(name, 60) else { return nil }
        return list.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    /// The team a folder's manager is running as, if it was opened from one that's still saved.
    func current(for folder: String) -> SavedTeam? { current[folder].flatMap(team) }

    func noteCurrent(_ id: UUID?, for folder: String) {
        guard current[folder] != id else { return }
        current[folder] = id
    }

    /// A team was just opened in its folder: it's the folder's team now, and when is kept.
    /// One that isn't saved (any more) only stops being the folder's.
    func opened(_ id: UUID, in folder: String, at date: Date = Date()) {
        guard team(id) != nil else { return noteCurrent(nil, for: folder) }
        _ = change(id) { $0.opened = date }
        noteCurrent(id, for: folder)
    }

    /// Saves a team: over the one with its id, or as a new one. Returns it as it was kept, or
    /// nil when it can't be (no folder, the list is full, or the file couldn't be written).
    @discardableResult
    func save(_ setup: SavedTeam) -> SavedTeam? {
        guard let checked = setup.checked else { return nil }
        var next = list
        if let index = next.firstIndex(where: { $0.id == checked.id }) {
            next[index] = checked
        } else {
            guard next.count < SavedTeam.maxSetups else { return nil }
            next.append(checked)
        }
        return write(next) ? checked : nil
    }

    @discardableResult
    func rename(_ id: UUID, to name: String) -> Bool {
        guard let name = SavedTeam.line(name, 60) else { return false }
        return change(id) { $0.name = name }
    }

    /// What its manager is called; an empty name goes back to plain "Manager".
    @discardableResult
    func renameManager(_ id: UUID, to name: String?) -> Bool {
        change(id) { $0.manager = SavedTeam.line(name, 40) }
    }

    /// A copy with a name of its own ("Review 2"), right after the one it was made from.
    @discardableResult
    func duplicate(_ id: UUID) -> SavedTeam? {
        guard let index = list.firstIndex(where: { $0.id == id }), list.count < SavedTeam.maxSetups else { return nil }
        var copy = list[index]
        copy.id = UUID()
        copy.name = Self.freeName(like: copy.name, taken: list.map(\.name))
        // Members get ids of their own; the sessions stay with the team they were saved in.
        copy.members = copy.members.map { member in
            var next = member
            next.id = UUID()
            next.session = nil
            return next
        }
        copy.opened = nil
        var next = list
        next.insert(copy, at: index + 1)
        return write(next) ? copy : nil
    }

    /// Takes a team off the list. Nothing that's running is touched.
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard list.contains(where: { $0.id == id }) else { return false }
        guard write(list.filter { $0.id != id }) else { return false }
        current = current.filter { $0.value != id }
        return true
    }

    /// "Review" → "Review 2" → "Review 3": the first that no team has.
    static func freeName(like name: String, taken: [String]) -> String {
        let taken = Set(taken.map { $0.lowercased() })
        var base = name
        // "Review 2" copies to "Review 3", not "Review 2 2".
        if let space = name.lastIndex(of: " "), Int(name[name.index(after: space)...]) != nil {
            base = String(name[..<space])
        }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    private func change(_ id: UUID, _ change: (inout SavedTeam) -> Void) -> Bool {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return false }
        var next = list
        change(&next[index])
        return write(next)
    }

    /// The list only changes once it's in the file.
    private func write(_ next: [SavedTeam]) -> Bool {
        guard store.save(next) else { return false }
        list = next
        return true
    }
}
#endif
