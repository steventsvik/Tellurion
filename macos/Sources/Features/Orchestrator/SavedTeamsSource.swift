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

/// What's asked before a saved team is closed, and the closing of the tabs named in it, no others:
/// one that joins the team while the question is up stays open.
struct SavedTeamQuestion {
    var title: String
    /// Every tab that closes, by name.
    var tabs: [String]
    var message: String
    var button: String
    var close: () throws -> Void

    /// The message, with any tab it leaves out added: none closes without being named.
    var detail: String {
        // A line of its own for each: "Claude Code 2" doesn't name "Claude Code", nor one line two tabs.
        var lines = message.split(separator: "\n").filter { $0.hasPrefix("• ") }.map { String($0.dropFirst(2)) }
        let unnamed = tabs.filter { tab in
            guard let line = lines.firstIndex(where: { $0 == tab || $0.hasPrefix(tab + " (") || $0.hasPrefix(tab + ",") }) else { return true }
            lines.remove(at: line)
            return false
        }
        return unnamed.isEmpty ? message : message + "\n" + unnamed.map { "• " + $0 }.joined(separator: "\n")
    }
}

/// Where the Teams page gets saved teams from and what it asks to be done with them. Used on
/// the main thread. An error's `localizedDescription` is shown to you as it is.
protocol SavedTeamsSource: AnyObject {
    /// Sent after any change.
    var changes: AnyPublisher<Void, Never> { get }
    /// Whether the agents on this Mac have been looked up: until then nothing can be opened.
    /// `changes` is sent when they have.
    var isReady: Bool { get }
    /// `isOpen` is whether its tabs are open now, not what was saved. Cheap: asked every time the page refreshes.
    func rows() -> [SavedTeamRow]
    /// Who saving under this name would drop from the saved team it writes over, by name.
    func leftOut(root: String, name: String) -> [String]
    /// Saves the open team in this folder under a name. Answers with lines to show, such as what
    /// couldn't be saved; empty when all of it was.
    func capture(root: String, name: String) throws -> [String]
    /// Lines to show, such as who wasn't started; empty when everyone was.
    /// With `keeping`, the manager's own goal, settings and name stay where they differ from the saved ones.
    func open(_ id: UUID, from tab: TerminalController?, keeping: Bool) throws -> [String]
    /// What the folder's manager has now that opening this one would replace, in words: "goal".
    func replacing(_ id: UUID) -> [String]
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
