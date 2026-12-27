#if os(macOS)
import Foundation

extension BoardAgent {
    /// The line that resumes a saved session, or starts the agent again when it can't resume.
    ///
    /// Only lines built here are typed into the restored tile. The board file is plain JSON
    /// that any program running as you can write, so the command it stores is never typed
    /// back as it is: a tile without a known agent comes back as a plain shell.
    static func resumeCommand(for tile: BoardTile) -> String? {
        guard let agent = tile.agent.map(VerticalTabAgentKind.init(id:)).flatMap(forKind) else { return nil }
        if agent.kind == .codex, BoardAccounts.shared.wasRemovedVenice(tile.chosenAccounts[.codex]) {
            return VeniceCodex.removedAccountLine
        }
        // A tile on Venice stays on it: never back to another provider without being asked.
        let venice = agent.kind == .codex && BoardAccounts.shared.account(tile.chosenAccounts[.codex])?.isVenice == true
        if venice {
            return tile.session.flatMap { AgentResume.line(.codex, session: $0, on: .venice(model: nil)) }
                ?? " " + VeniceCodex.command() + "\n"
        }
        if let session = tile.session, UUID(uuidString: session) != nil {
            // A session on a model on this Mac stays there too, by what Codex recorded for it.
            let local = agent.kind == .codex ? LocalCodex.session(session) : nil
            let backend = local.map { AgentResume.Backend.local(provider: $0.provider, model: $0.model) } ?? .plain
            if let line = AgentResume.line(agent.kind, session: session, on: backend) { return line }
        }
        // The leading space keeps the line out of the shell history, like the resume lines.
        return " " + agent.binary + "\n"
    }
}
#endif
