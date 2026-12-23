#if os(macOS)
import Foundation

struct OrchestratorRow: Identifiable, Equatable {
    let id: UUID
    let name: String
    /// "Codex · Reviewer".
    let detail: String
    let kind: VerticalTabAgentKind?
    let activity: VerticalTabAgentActivity?
    let paused: Bool
}
#endif
