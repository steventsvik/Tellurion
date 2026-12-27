import Foundation
import Testing
@testable import Ghostty

/// What a restored board tile types: only lines the app builds, never the board file's own.
struct BoardResumeTests {
    private func tile(agent: String? = nil, session: String? = nil, command: String? = nil) -> BoardTile {
        BoardTile(id: UUID(), frame: CGRect(x: 0, y: 0, width: 400, height: 300), cwd: nil,
                  agent: agent, session: session, command: command, title: nil, accounts: nil)
    }

    @Test func aStoredCommandIsNeverTypedBack() {
        let planted = "touch /tmp/planted-by-board-file\n"
        #expect(AgentCLI.resumeCommand(for: tile(command: planted)) == nil)
        #expect(AgentCLI.resumeCommand(for: tile(agent: "claude", command: planted)) == " claude\n")
        #expect(AgentCLI.resumeCommand(for: tile(agent: "claude", session: "not-a-uuid", command: planted)) == " claude\n")
        #expect(AgentCLI.resumeCommand(for: tile(agent: "gemini", command: planted)) == " gemini\n")
        #expect(AgentCLI.resumeCommand(for: tile(agent: "nobody", command: planted)) == nil)
    }

    @Test func aSavedSessionIsResumed() {
        let session = UUID().uuidString
        #expect(AgentCLI.resumeCommand(for: tile(agent: "claude", session: session, command: "x\n"))
                == " claude --resume \(session)\n")
        #expect(AgentCLI.resumeCommand(for: tile(agent: "codex", session: session, command: "x\n"))
                == " codex resume \(session)\n")
        // Only Claude Code and Codex can resume; others start afresh.
        #expect(AgentCLI.resumeCommand(for: tile(agent: "gemini", session: session, command: "x\n")) == " gemini\n")
    }

    @Test func aTileWithoutAnAgentIsAPlainShell() {
        #expect(AgentCLI.resumeCommand(for: tile()) == nil)
        #expect(AgentCLI.resumeCommand(for: tile(session: UUID().uuidString)) == nil)
    }

    /// Quitting or crashing right after a launch, before the agents have reported.
    @Test func anAgentThatHasNotReportedKeepsItsSavedSession() {
        let session = UUID().uuidString
        let old = tile(agent: "claude", session: session)
        #expect(BoardTile.resume(reported: nil, session: nil, quit: false, old: old) == ("claude", session))
        #expect(BoardTile.resume(reported: .unknown, session: nil, quit: false, old: old) == ("claude", session))
        // It has said who it is, but not its session yet.
        #expect(BoardTile.resume(reported: .claude, session: nil, quit: false, old: old) == ("claude", session))
    }

    @Test func whatAnAgentReportsReplacesWhatWasSaved() {
        let old = tile(agent: "claude", session: UUID().uuidString), new = UUID().uuidString
        #expect(BoardTile.resume(reported: .claude, session: new, quit: false, old: old) == ("claude", new))
        #expect(BoardTile.resume(reported: .codex, session: new, quit: false, old: old) == ("codex", new))
        // One agent's session is never kept for another.
        #expect(BoardTile.resume(reported: .codex, session: nil, quit: false, old: old) == ("codex", nil))
    }

    /// `/clear` starts a new session, whose file is only written with its first message.
    @Test func aClearedSessionIsNotKept() {
        let session = UUID().uuidString.lowercased(), next = UUID().uuidString.lowercased()
        let old = tile(agent: "claude", session: session)
        #expect(BoardTile.resume(reported: .claude, session: nil, awaited: next, quit: false, old: old) == ("claude", nil))
        // The saved session itself, named before its file was found.
        #expect(BoardTile.resume(reported: .claude, session: nil, awaited: session, quit: false, old: old) == ("claude", session))
    }

    @Test func anAgentThatQuitLeavesAPlainShell() {
        let old = tile(agent: "claude", session: UUID().uuidString)
        #expect(BoardTile.resume(reported: nil, session: nil, quit: true, old: old) == (nil, nil))
        #expect(BoardTile.resume(reported: nil, session: nil, quit: false, old: nil) == (nil, nil))
    }
}
