#if os(macOS)
import Foundation

/// One thing an agent has on its plate, for the list at the top of its page: what needs
/// you first, then what is in progress, what it suggests doing next, and what it closed.
struct AgentItem: Identifiable, Equatable {
    enum State: Int, CaseIterable {
        case needsYou, inProgress, planned, closed

        var title: String {
            switch self {
            case .needsYou: return "Needs you"
            case .inProgress: return "In progress"
            case .planned: return "Planned"
            case .closed: return "Closed"
            }
        }
    }

    /// Where it came from, which is also where a click on it goes.
    enum Source: Equatable {
        case chat
        case worker(UUID)
        case run(UUID)
        case suggestion(UUID)
    }

    var id: String
    var state: State
    var title: String
    var detail: String
    var source: Source

    static let mostClosed = 5

    /// A worker, as the list needs it.
    struct Worker {
        var id: UUID
        var title: String
        var activity: VerticalTabAgentActivity?
    }

    /// The agent's items, in the order they are shown. `chat` is its open chat's state, or
    /// nil when no chat is open (an idle chat is not an item).
    static func items(chat: VerticalTabAgentActivity??, workers: [Worker], runs: [ScheduledRun],
                      suggestions: [StandingAgentCare.Suggestion]) -> [AgentItem] {
        var items: [AgentItem] = []
        func state(_ activity: VerticalTabAgentActivity?) -> State? {
            switch activity {
            case .needsPermission, .needsInput: return .needsYou
            case .working: return .inProgress
            case .ready, .done, .failed, nil: return nil
            }
        }
        if let chat, let state = state(chat) {
            items.append(AgentItem(id: "chat", state: state, title: "Your chat with it",
                                   detail: state == .needsYou ? "It is waiting for your answer." : "It is working on what you asked.", source: .chat))
        }
        for worker in workers {
            let detail: String
            switch worker.activity {
            case .needsPermission, .needsInput: detail = "A worker is waiting for you."
            case .working: detail = "A worker is on it."
            case .done: detail = "A worker finished; its tab is still open."
            case .failed: detail = "A worker stopped on an error."
            case .ready, nil: detail = "A worker's session is open."
            }
            let closed = worker.activity == .done || worker.activity == .failed
            items.append(AgentItem(id: "worker/" + worker.id.uuidString, state: closed ? .closed : state(worker.activity) ?? .inProgress,
                                   title: worker.title, detail: detail, source: .worker(worker.id)))
        }
        for run in runs where run.state == .started {
            items.append(AgentItem(id: "run/" + run.id.uuidString, state: .inProgress, title: run.why, detail: "One of its own runs.", source: .run(run.id)))
        }
        for suggestion in suggestions {
            items.append(AgentItem(id: "suggestion/" + suggestion.id.uuidString, state: .planned, title: suggestion.text, detail: suggestion.why,
                                   source: .suggestion(suggestion.id)))
        }
        for run in runs.filter({ $0.state == .finished || $0.state == .failed }).prefix(mostClosed) {
            items.append(AgentItem(id: "run/" + run.id.uuidString, state: .closed, title: run.why,
                                   detail: run.note.isEmpty ? run.state.title : run.note, source: .run(run.id)))
        }
        // Needs you first; within a state, the order found.
        return items.enumerated().sorted { ($0.element.state.rawValue, $0.offset) < ($1.element.state.rawValue, $1.offset) }.map(\.element)
    }
}
#endif
