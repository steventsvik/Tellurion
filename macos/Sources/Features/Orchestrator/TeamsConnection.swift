#if os(macOS)
import Combine
import Foundation

/// The saved teams as the Teams page asks for them.
final class TeamsConnection: SavedTeamsSource {
    private let library: SavedTeamLibrary
    private let all: ClassicOrchestrators
    /// The agents on this Mac, once known, stay known.
    private var known = false

    init(library: SavedTeamLibrary = .shared, all: ClassicOrchestrators = .shared) {
        self.library = library
        self.all = all
    }

    /// Once, as the app starts.
    static func connect() {
        guard SavedTeams.source == nil else { return }
        SavedTeamActions.managerName = { $0.name }
        SavedTeamActions.setManagerName = { $1.setName($0) }
        SavedTeams.source = TeamsConnection()
        SavedTeamLibrary.shared.lookUp()
    }

    var changes: AnyPublisher<Void, Never> { library.changes }

    /// A plan is only answered once the agents have been looked up.
    var isReady: Bool {
        if !known, let first = library.rows().first { known = (try? library.plan(first.id)) != nil }
        return known
    }

    func rows() -> [SavedTeamRow] {
        library.rows().map { SavedTeamRow(id: $0.id, name: $0.name, folder: $0.folder, members: $0.members, isOpen: $0.isOpen, lastOpened: $0.lastOpened) }
    }

    func leftOut(root: String, name: String) -> [String] { library.leftOut(root: root, name: name) }
    func capture(root: String, name: String) throws -> [String] { try library.capture(root: root, name: name) }

    func open(_ id: UUID, from tab: TerminalController?) throws -> [String] {
        // A team brings its own members. Made here first, its manager takes on none of the agents
        // already in the folder, so none has to be let go and listed as one you removed.
        if try library.plan(id).refusal == nil, let folder = library.rows().first(where: { $0.id == id })?.folder {
            all.open(root: folder, from: tab, adopting: false)
        }
        return try library.open(id, from: tab)
    }

    func closing(_ id: UUID) -> SavedTeamQuestion? {
        library.closing(id).map { asked in
            SavedTeamQuestion(title: asked.title, tabs: asked.items.map(\.label), message: asked.message, button: asked.button) { [library] in
                try library.close(id, asked: asked)
            }
        }
    }

    func rename(_ id: UUID, to name: String) throws { try library.rename(id, to: name) }
    func duplicate(_ id: UUID) throws { try library.duplicate(id) }
    func delete(_ id: UUID) throws { try library.delete(id) }
}
#endif
