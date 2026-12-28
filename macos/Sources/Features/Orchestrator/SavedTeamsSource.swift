#if os(macOS)
import Combine
import Foundation

/// A saved team as the page lists it.
struct SavedTeamRow: Identifiable, Equatable {
    let id: UUID
    var name: String
    /// The team's folder.
    var folder: String
    var members: Int
    var isOpen: Bool
    var lastOpened: Date?
}

/// What's asked before a saved team is closed, and the closing of exactly what was named in it.
struct SavedTeamQuestion {
    var title: String
    var message: String
    var button: String
    var close: () throws -> Void
}

/// Where the Teams page gets saved teams from and what it asks to be done with them. Used on
/// the main thread. An error's `localizedDescription` is shown to you as it is.
protocol SavedTeamsSource: AnyObject {
    /// Sent after any change.
    var changes: AnyPublisher<Void, Never> { get }
    /// Cheap: asked every time the page refreshes.
    func rows() -> [SavedTeamRow]
    /// Saves the open team in this folder under a name. Answers with lines to show, such as what
    /// couldn't be saved; empty when all of it was.
    func capture(root: String, name: String) throws -> [String]
    /// Lines to show, such as who wasn't started; empty when everyone was.
    func open(_ id: UUID, from tab: TerminalController?) throws -> [String]
    /// What to ask before its terminals are closed, or nil when it isn't open. Nothing closes until
    /// the question's own `close`.
    func closing(_ id: UUID) -> SavedTeamQuestion?
    func rename(_ id: UUID, to name: String) throws
    func duplicate(_ id: UUID) throws
    /// Deletes what was saved, never a terminal.
    func delete(_ id: UUID) throws
}

/// The page shows its Saved teams, and offers to save one, once there's a source.
enum SavedTeams {
    static var source: SavedTeamsSource?
}
#endif
