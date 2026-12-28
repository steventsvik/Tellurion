#if os(macOS)
import Combine
import Foundation

/// The saved teams as the Teams page asks for them.
final class TeamsConnection: SavedTeamsSource {
    private let library: SavedTeamLibrary
    private let setups: SavedTeamList
    private let all: ClassicOrchestrators

    init(library: SavedTeamLibrary = .shared, setups: SavedTeamList = .shared, all: ClassicOrchestrators = .shared) {
        self.library = library
        self.setups = setups
        self.all = all
    }

    /// Once, as the app starts.
    static func connect() {
        guard SavedTeams.source == nil else { return }
        connectNames()
        SavedTeams.source = TeamsConnection()
        SavedTeamLibrary.shared.lookUp()
    }

    /// Saved teams read and set the manager's name through these.
    static func connectNames() {
        SavedTeamActions.managerName = { $0.name }
        SavedTeamActions.setManagerName = { $1.setName($0) }
    }

    var changes: AnyPublisher<Void, Never> { library.changes }

    var isReady: Bool { library.isReady }

    func rows() -> [SavedTeamRow] {
        library.rows().map { SavedTeamRow(id: $0.id, name: $0.name, folder: $0.folder, members: $0.members, isOpen: $0.isOpen, lastOpened: $0.lastOpened) }
    }

    func leftOut(root: String, name: String) -> [String] { library.leftOut(root: root, name: name) }
    func capture(root: String, name: String) throws -> [String] { try library.capture(root: root, name: name) }

    func open(_ id: UUID, from tab: TerminalController?, keeping: Bool) throws -> [String] {
        // A team brings its own members. Made here first, its manager takes on none of the agents
        // already in the folder, so none has to be let go and listed as one you removed.
        let before = setups.team(id)
        var manager: ClassicOrchestrator?
        if try library.plan(id).refusal == nil, let before { manager = all.open(root: before.folder, from: tab, adopting: false) }
        let own = manager.map { (settings: SavedTeamActions.settings(of: $0), name: $0.name) }
        let lines = try library.open(id, from: tab)
        if keeping, let manager, let own { Self.putBack(own.settings, name: own.name, on: manager, in: all) }
        // Its members have their tabs again: the ones they had before a relaunch aren't agents to wait for.
        if let before { all.forget(Self.replaced(all.away(root: before.folder), by: before.members), root: before.folder) }
        return lines
    }

    /// Gives the manager its own goal, settings and name again, each only where it had one and
    /// it was changed. Your latest choices, which a new manager starts with, stay what they were.
    static func putBack(_ own: SavedTeam.Settings, name: String?, on manager: ClassicOrchestrator, in all: ClassicOrchestrators) {
        let now = SavedTeamActions.settings(of: manager), last = all.lastChoices
        if let name, name != manager.name { manager.setName(name) }
        if let goal = own.goal, goal != now.goal { manager.setGoal(goal, for: manager.id) }
        if let turns = own.turns, turns != now.turns { manager.setTurns(turns) }
        if let engine = own.engine.flatMap(HeadlessAgent.Engine.init(rawValue:)), engine.rawValue != now.engine { manager.setEngine(engine) }
        if let controls = own.controls, controls != now.controls { manager.setControls { $0 = controls } }
        guard SavedTeamActions.settings(of: manager) != now else { return }
        let kept = ClassicOrchestratorRecord(turns: last?.turns, engine: last?.engine, controls: last?.controls)
        all.choicesChanged(ClassicOrchestrator(root: manager.root, record: kept))
    }

    /// Which agents without a terminal are these members as they were: in the terminal a member
    /// was last in, or going by its name.
    static func replaced(_ away: [ClassicOrchestratorRecord.Member], by members: [SavedTeam.Member]) -> Set<UUID> {
        let tabs = Set(members.compactMap(\.tab)), names = Set(members.map(\.title))
        return Set(away.filter { tabs.contains($0.pane) || $0.name.map(names.contains) == true }.compactMap { UUID(uuidString: $0.pane) })
    }

    func replacing(_ id: UUID) -> [String] {
        guard let setup = setups.team(id), let plan = try? library.plan(id), plan.refusal == nil else { return [] }
        let name = all.orchestrator(root: setup.folder)?.name ?? all.record(root: setup.folder)?.name
        let renamed = setup.manager != nil && name != nil && name != setup.manager && name != ManagerName.standard(folder: setup.folder)
        return plan.replaces + (renamed ? ["manager's name"] : [])
    }

    func closing(_ id: UUID) -> SavedTeamQuestion? {
        library.closing(id).map { asked in
            SavedTeamQuestion(title: asked.title, tabs: asked.items.map(\.label), message: asked.message, button: asked.button) { [library, setups, all] in
                let manager = setups.team(id).flatMap { all.orchestrator(root: $0.folder) }
                let mine = asked.items.map(\.pane).filter { manager?.isWired($0) == true }
                try library.close(id, asked: asked)
                // At once, not when the tabs are seen to be gone: opened again or quit right
                // after, the team would still count them. One that moved to another team since stays there.
                all.release(mine)
            }
        }
    }

    func rename(_ id: UUID, to name: String) throws { try library.rename(id, to: name) }
    func duplicate(_ id: UUID) throws { try library.duplicate(id) }
    func delete(_ id: UUID) throws { try library.delete(id) }
}
#endif
