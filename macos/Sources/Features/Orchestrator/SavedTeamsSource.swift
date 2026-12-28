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

/// Where the Teams page gets saved teams from and what it asks to be done with them. Used on
/// the main thread. An error's `localizedDescription` is shown to you as it is.
protocol SavedTeamsSource: AnyObject {
    /// Sent after any change.
    var changes: AnyPublisher<Void, Never> { get }
    /// Cheap: asked every time the page refreshes.
    func rows() -> [SavedTeamRow]
    /// Saves the open team in this folder under a name.
    func capture(root: String, name: String) throws
    func open(_ id: UUID, from tab: TerminalController?) throws
    /// Its agents that are still working, by name, for the question before closing.
    func working(in id: UUID) -> [String]
    /// Closes its terminals. The page has asked by then.
    func close(_ id: UUID) throws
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
