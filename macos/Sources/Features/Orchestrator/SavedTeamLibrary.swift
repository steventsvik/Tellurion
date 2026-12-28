#if os(macOS)
import Combine
import Foundation

/// Why something asked of the saved teams wasn't done, in words for the person who asked.
struct SavedTeamError: LocalizedError, Equatable {
    let message: String
    /// The team did open; the message says who was left out of it.
    var opened = false
    var errorDescription: String? { message }

    static let gone = SavedTeamError(message: "That saved team isn't there any more.")
    static let notSaved = SavedTeamError(message: "The team couldn't be saved.")
}

/// The saved teams as a page asks for them: rows to list, and each thing you can do with one,
/// by its id. Every call is on the main thread; what can't be done is thrown, said plainly.
final class SavedTeamLibrary {
    /// A saved team in a list.
    struct Row: Identifiable, Equatable {
        let id: UUID
        var name: String
        var manager: String?
        /// The team's root.
        var folder: String
        var members: Int
        /// Its folder's manager is up and was opened from it (or saved as it).
        var isOpen: Bool
        var lastOpened: Date?
    }

    static let shared = SavedTeamLibrary(setups: .shared, all: .shared)

    private let setups: SavedTeamList
    private let all: ClassicOrchestrators
    /// The agent programs on this Mac, once they've been found.
    private var installed: Set<String>?
    private var looking = false

    init(setups: SavedTeamList, all: ClassicOrchestrators, installed: Set<String>? = nil) {
        self.setups = setups
        self.all = all
        self.installed = installed
    }

    /// After any change to the saved teams, or to which one a folder is running.
    var changes: AnyPublisher<Void, Never> {
        setups.objectWillChange.receive(on: RunLoop.main).eraseToAnyPublisher()
    }

    /// Cheap: nothing is read from disk.
    func rows() -> [Row] {
        lookUp()
        return setups.list.map { setup in
            Row(id: setup.id, name: setup.name, manager: setup.manager, folder: setup.folder, members: setup.members.count,
                isOpen: running(setup) != nil, lastOpened: setup.opened)
        }
    }

    /// Finds the agent programs, once, off the main thread: opening needs to know them.
    func lookUp() {
        guard installed == nil, !looking else { return }
        looking = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Set(AgentCLI.installed().map(\.binary))
            DispatchQueue.main.async {
                self?.installed = found
                self?.looking = false
            }
        }
    }

    /// The manager running a saved team right now.
    private func running(_ setup: SavedTeam) -> ClassicOrchestrator? {
        guard setups.current(for: setup.folder)?.id == setup.id else { return nil }
        return all.orchestrator(root: setup.folder)
    }

    private func saved(_ id: UUID) throws -> SavedTeam {
        guard let setup = setups.team(id) else { throw SavedTeamError.gone }
        return setup
    }

    /// Saves the team open in a folder under a name: over the saved one it's running as when
    /// the name is the same, as a new one otherwise.
    func capture(root: String, name: String) throws {
        _ = try captured(root: root, name: name)
    }

    /// The same, answering with the saved team's id.
    func captured(root: String, name: String) throws -> UUID {
        guard let orchestrator = all.orchestrator(root: root) else {
            throw SavedTeamError(message: "There's no team open in that folder to save.")
        }
        let wanted = SavedTeam.line(name, 60) ?? SavedTeam.defaultName
        let same = setups.current(for: root).flatMap { current in
            current.name.compare(wanted, options: .caseInsensitive) == .orderedSame ? current.id : nil
        }
        guard let kept = SavedTeamActions.save(orchestrator, name: name, replacing: same, in: setups) else {
            throw SavedTeamError.notSaved
        }
        return kept.id
    }

    /// What opening it would do, with nothing done: for a question before, when it would
    /// replace the manager's goal or settings.
    func plan(_ id: UUID) throws -> SavedTeamOpening {
        let setup = try saved(id)
        guard let installed else {
            lookUp()
            throw SavedTeamError(message: "Still finding the agents on this Mac. Try again in a moment.")
        }
        return SavedTeamActions.plan(setup, installed: installed, in: all)
    }

    /// Opens it. Thrown when nothing could be done, and also when it opened with someone left
    /// out: the error then says who started, who didn't and why (`opened` is true), so showing
    /// it as it is tells the whole of it.
    func open(_ id: UUID, from tab: TerminalController?) throws {
        let report = try openReporting(id, from: tab)
        if !report.isClean { throw SavedTeamError(message: report.lines.joined(separator: "\n"), opened: true) }
    }

    /// The same, answering with what happened: thrown only when nothing could be done.
    func openReporting(_ id: UUID, from tab: TerminalController?) throws -> SavedTeamReport {
        let setup = try saved(id)
        guard let installed else {
            lookUp()
            throw SavedTeamError(message: "Still finding the agents on this Mac. Try again in a moment.")
        }
        let report = SavedTeamActions.open(setup, from: tab, installed: installed, in: all, setups: setups)
        if let refusal = report.refusal { throw SavedTeamError(message: refusal) }
        return report
    }

    /// What closing it would stop: every tab by name. Nil when it isn't open.
    func closing(_ id: UUID) -> SavedTeamClosing? {
        setups.team(id).flatMap(running).map { SavedTeamActions.closing($0, setups: setups) }
    }

    /// The names of its members still working, for the question before it's closed.
    func working(in id: UUID) -> [String] {
        closing(id)?.items.filter(\.working).map(\.label) ?? []
    }

    /// Closes its tabs and stops its manager. It doesn't ask: whoever calls it has.
    func close(_ id: UUID) throws {
        let setup = try saved(id)
        guard let orchestrator = running(setup) else {
            throw SavedTeamError(message: "That team isn't open.")
        }
        SavedTeamActions.close(SavedTeamActions.closing(orchestrator, setups: setups), of: orchestrator)
    }

    func rename(_ id: UUID, to name: String) throws {
        _ = try saved(id)
        guard SavedTeam.line(name, 60) != nil else { throw SavedTeamError(message: "A team needs a name.") }
        guard setups.rename(id, to: name) else { throw SavedTeamError.notSaved }
    }

    func renameManager(_ id: UUID, to name: String?) throws {
        _ = try saved(id)
        guard setups.renameManager(id, to: name) else { throw SavedTeamError.notSaved }
    }

    func duplicate(_ id: UUID) throws {
        _ = try duplicated(id)
    }

    /// The same, answering with the copy's id.
    func duplicated(_ id: UUID) throws -> UUID {
        _ = try saved(id)
        guard let copy = setups.duplicate(id) else { throw SavedTeamError.notSaved }
        return copy.id
    }

    /// The saved team only: nothing that's running is touched.
    func delete(_ id: UUID) throws {
        _ = try saved(id)
        guard setups.delete(id) else { throw SavedTeamError.notSaved }
    }
}
#endif
