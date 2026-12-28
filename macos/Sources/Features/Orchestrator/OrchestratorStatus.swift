#if os(macOS)
import Foundation

/// An orchestrator's state in one line, for the sidebar and the window's header.
struct OrchestratorStatus: Equatable {
    enum Tone { case idle, working, needsYou, stopped, done }

    var running = false
    /// Its brain is thinking.
    var busy = false
    var turn = 0
    var limit = OrchestratorTeams.turns
    /// How many wired agents are working.
    var working = 0
    /// The wired agents waiting for your permission, by name.
    var needPermission: [String] = []
    var ending: OrchestratorBrain.Ending?
    var wired = 0
    /// Its plan is waiting for you to look it over.
    var reviewing = false

    var tone: Tone {
        if reviewing { return .needsYou }
        if running { return needPermission.isEmpty ? .working : .needsYou }
        switch ending {
        case .stopped, .interrupted: return .stopped
        case .done: return .done
        case nil: return .idle
        }
    }

    /// "Turn 3 of 12 · 2 working", "Waiting on you: Ada needs permission", "Stopped", "Idle".
    var line: String {
        switch tone {
        case .idle: return "Idle"
        case .stopped: return ending == .interrupted ? "Cut short at turn \(max(turn, 1))" : "Stopped"
        case .done: return "Done"
        case .needsYou:
            if reviewing { return "Waiting on you: look over its plan" }
            switch needPermission.count {
            case 1: return "Waiting on you: \(needPermission[0]) needs permission"
            case 2: return "Waiting on you: \(needPermission[0]) and \(needPermission[1]) need permission"
            default: return "Waiting on you: \(needPermission.count) agents need permission"
            }
        case .working:
            let turns = "Turn \(max(turn, 1)) of \(limit)"
            if busy { return turns + " · thinking" }
            return turns + (working > 0 ? " · \(working) working" : " · waiting")
        }
    }
}

/// What the sidebar's Orchestrator section shows for the project of the tab it's in.
struct OrchestratorGlance: Equatable {
    /// The project's root, or nil when the tab has no folder yet.
    var root: String?
    var project = ""
    /// Its manager's name, once it has one.
    var manager: String?
    var goal: String?
    /// The latest error, while it's the last thing that happened.
    var problem: String?
    var status = OrchestratorStatus()
}

/// A pane the Wire menu offers.
struct OrchestratorWireChoice: Identifiable, Equatable {
    let id: UUID
    let label: String
    let detail: String?
    let isAgent: Bool
}

/// A project's panes in the Wire menu.
struct OrchestratorWireGroup: Identifiable, Equatable {
    /// The project's root.
    let id: String
    let name: String
    let choices: [OrchestratorWireChoice]
    var agents: [UUID] { choices.filter(\.isAgent).map(\.id) }
}
#endif
