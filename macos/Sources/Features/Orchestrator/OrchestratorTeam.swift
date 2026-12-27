#if os(macOS)
import Foundation

/// An orchestrator's team: the terminals wired to it, with their roles, and its settings. You
/// give it a command; its brain (OrchestratorBrain) hands each wired agent its part, reads what
/// they answer when they finish, and follows up until it's done. Its coding shape is the one
/// boards saved, kept so older data still decodes.
struct OrchestratorTeam: Codable, Identifiable, Equatable {
    struct Member: Codable, Equatable {
        var tile: UUID
        var role: String?
    }

    /// The orchestrator's.
    let id: UUID
    /// Terminals wired one by one.
    var members: [Member] = []
    /// Project groups wired whole, as boards stored them; nothing sets them any more.
    var groups: [String] = []
    var goal: String?
    /// A colour index, as boards stored it.
    var color = OrchestratorTeams.color
    /// How many turns it takes on its own per command (nil: OrchestratorTeams.turns).
    var turns: Int?
    /// The model its brain runs on and what it may start by itself (nil: nothing set).
    var controls: OrchestratorControls?
}

enum OrchestratorTeams {
    static let roles = ["Coder", "Reviewer", "Tester", "Researcher", "Designer", "Writer"]
    /// Orange.
    static let color = 7
    static let turns = 12
    static let maxAgents = 24

    /// How an orchestrator names a named group it's wired to (project groups are their path).
    static func groupKey(_ id: UUID) -> String { "group:" + id.uuidString }

    static func groupID(_ key: String) -> UUID? {
        key.hasPrefix("group:") ? UUID(uuidString: String(key.dropFirst(6))) : nil
    }

    static func clip(_ text: String, _ length: Int) -> String {
        text.count > length ? String(text.prefix(length)) + "…" : text
    }
}
#endif
