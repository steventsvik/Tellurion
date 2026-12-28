#if os(macOS)
import Combine
import Foundation

/// Why something asked of the saved teams wasn't done, in words for the person who asked.
struct SavedTeamError: LocalizedError, Equatable {
    let message: String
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
        /// Its folder's manager is up, was opened from it (or saved as it), and has a tab of its.
        var isOpen: Bool
        var lastOpened: Date?
    }

    static let shared = SavedTeamLibrary(setups: .shared, all: .shared)

    private let setups: SavedTeamList
    private let all: ClassicOrchestrators
    /// The agent programs on this Mac, once they've been found.
    private var installed: Set<String>?
    private var looking = false
    private var looked = Date.distantPast
    /// How long what was found is trusted: an agent installed meanwhile is noticed after it.
    private static let lookAgain: TimeInterval = 60
    private let found = PassthroughSubject<Void, Never>()
    /// Finds them; called off the main thread.
    private let find: () -> Set<String>

    init(setups: SavedTeamList, all: ClassicOrchestrators, installed: Set<String>? = nil,
         find: @escaping () -> Set<String> = { Set(AgentCLI.installed().map(\.binary)) }) {
        self.setups = setups
        self.all = all
        self.installed = installed
        self.find = find
        if installed != nil { looked = .distantFuture }
    }

    /// After any change to the saved teams, to which one a folder is running, or to which
    /// agents are on this Mac (so also once opening can work).
    var changes: AnyPublisher<Void, Never> {
        setups.objectWillChange.merge(with: found).receive(on: RunLoop.main).eraseToAnyPublisher()
    }

    /// Whether the agents on this Mac have been looked up. Until then nothing can be opened;
    /// `changes` is sent when they have.
    var isReady: Bool { installed != nil }

    /// Cheap: nothing is read from disk.
    func rows() -> [Row] {
        lookUp()
        return setups.list.map { setup in
            Row(id: setup.id, name: setup.name, manager: setup.manager, folder: setup.folder, members: setup.members.count,
                isOpen: running(setup) != nil, lastOpened: setup.opened)
        }
    }

    /// Finds the agent programs, off the main thread: opening needs to know them. Called with
    /// every `rows()`, and best once as the app starts, so the first Open doesn't have to wait.
    func lookUp() {
        guard !looking, Date().timeIntervalSince(looked) > Self.lookAgain else { return }
        looking = true
        DispatchQueue.global(qos: .utility).async { [weak self, find] in
            let found = find()
            DispatchQueue.main.async {
                guard let self else { return }
                self.looking = false
                self.looked = Date()
                guard self.installed != found else { return }
                self.installed = found
                self.found.send()
            }
        }
    }

    /// The manager running a saved team right now.
    private func running(_ setup: SavedTeam) -> ClassicOrchestrator? {
        guard setups.current(for: setup.folder)?.id == setup.id else { return nil }
        return all.orchestrator(root: setup.folder).flatMap { setup.isOpen(in: SavedTeamActions.panes(of: $0)) ? $0 : nil }
    }

    private func saved(_ id: UUID) throws -> SavedTeam {
        guard let setup = setups.team(id) else { throw SavedTeamError.gone }
        return setup
    }

    /// Saves the team open in a folder under a name: over that folder's saved team of the same
    /// name, as a new one otherwise. Returns what there is to say about it, a line each: who
    /// isn't in it any more, and what couldn't be kept. Usually nothing.
    @discardableResult
    func capture(root: String, name: String) throws -> [String] {
        let gone = leftOut(root: root, name: name)
        let panes = all.orchestrator(root: root).map(SavedTeamActions.panes(of:)) ?? []
        let plain = SavedTeam.savedAsPlain(panes, over: setups.team(named: name, in: root))
        let saved = try captured(root: root, name: name)
        let others = panes.filter(\.onOtherModel)
        return Self.notes(leftOut: gone, onOtherModel: others.map { $0.name ?? SavedTeam.title(ofProgram: $0.program ?? "") },
                          plain: plain, team: setups.team(saved)?.name ?? name)
    }

    static func notes(leftOut: [String], onOtherModel: [String], plain: [String] = [], team: String) -> [String] {
        var lines: [String] = []
        if !leftOut.isEmpty { lines.append("Not in \(team) any more, since they aren't on the team now: \(leftOut.joined(separator: ", ")).") }
        if !onOtherModel.isEmpty {
            lines.append("On Venice or a local model, which isn't saved: \(onOtherModel.joined(separator: ", ")). Opened again, they use your usual sign-in and model.")
        }
        if !plain.isEmpty { lines.append("Saved as a plain terminal, since no agent is running there now: \(plain.joined(separator: ", ")).") }
        return lines
    }

    /// Who saving under this name would drop from the saved team it writes over, for a question
    /// before: its members that aren't on the team now.
    func leftOut(root: String, name: String) -> [String] {
        guard let old = setups.team(named: name, in: root), let orchestrator = all.orchestrator(root: root) else { return [] }
        return old.membersLeftOut(of: SavedTeamActions.panes(of: orchestrator)).map(\.title)
    }

    /// `capture`, answering with the saved team's id.
    func captured(root: String, name: String) throws -> UUID {
        guard let orchestrator = all.orchestrator(root: root) else {
            throw SavedTeamError(message: "There's no team open in that folder to save.")
        }
        let same = setups.team(named: name, in: root)?.id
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

    /// Opens it. Thrown only when nothing could be done. Returns what there is to say when
    /// someone was left out or started differently, a line each; nothing when all went well.
    @discardableResult
    func open(_ id: UUID, from tab: TerminalController?) throws -> [String] {
        let report = try openReporting(id, from: tab)
        return report.isClean ? [] : report.lines
    }

    /// The same, answering with all that happened.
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

    /// Closes the tabs the question listed and stops the manager. `asked` is what `closing`
    /// answered and you said yes to: a tab that joined the team since stays open.
    func close(_ id: UUID, asked: SavedTeamClosing) throws {
        guard let orchestrator = running(try saved(id)) else {
            throw SavedTeamError(message: "That team isn't open.")
        }
        SavedTeamActions.close(asked, of: orchestrator, setups: setups)
    }

    func rename(_ id: UUID, to name: String) throws {
        _ = try saved(id)
        guard SavedTeam.line(name, SavedTeam.maxName) != nil else { throw SavedTeamError(message: "A team needs a name.") }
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
