#if os(macOS)
import Foundation

/// An orchestrator on a board: a card (BoardCard.Kind.orchestrator) wired to terminals and to
/// whole project groups. You give it a command; its brain (OrchestratorBrain) hands each
/// wired agent its part, reads what they answer when they finish, and follows up until it's
/// done. Saved with the board, keyed by the card's id.
struct BoardTeam: Codable, Identifiable, Equatable {
    struct Member: Codable, Equatable {
        var tile: UUID
        var role: String?
    }

    /// The orchestrator card's.
    let id: UUID
    /// Terminals wired one by one.
    var members: [Member] = []
    /// Project groups wired whole (BoardProjects paths): every tile of the project counts,
    /// including ones opened later.
    var groups: [String] = []
    var goal: String?
    /// An index into BoardProjects.palette.
    var color = BoardTeams.color
    /// How many turns it takes on its own per command (nil: BoardTeams.turns).
    var turns: Int?
    /// The model its brain runs on and what it may start by itself (nil: nothing set).
    var controls: OrchestratorControls?
}

enum BoardTeams {
    static let roles = ["Coder", "Reviewer", "Tester", "Researcher", "Designer", "Writer"]
    /// Orange.
    static let color = 7
    static let turns = 12
    static let maxAgents = 24

    static func clip(_ text: String, _ length: Int) -> String {
        text.count > length ? String(text.prefix(length)) + "…" : text
    }
}
#endif
