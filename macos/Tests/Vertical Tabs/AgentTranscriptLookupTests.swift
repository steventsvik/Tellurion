import Foundation
import Testing
@testable import Ghostty

/// Finding a Claude Code session's transcript when its path was too long to report and
/// only the session's name came through.
struct AgentTranscriptLookupTests {
    private func projects() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("projects-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("-work-app"), withIntermediateDirectories: true)
        return url
    }

    @Test func aPathIsTakenAsItIs() {
        #expect(VerticalTabsAgents.transcriptPath("/tmp/a.jsonl", agent: "claude") == "/tmp/a.jsonl")
        #expect(VerticalTabsAgents.transcriptPath("/tmp/a.jsonl", agent: "codex") == "/tmp/a.jsonl")
    }

    @Test func onlyAClaudeSessionsNameIsLookedUp() {
        let name = UUID().uuidString.lowercased()
        #expect(VerticalTabsAgents.isSessionName(name, agent: "claude"))
        #expect(!VerticalTabsAgents.isSessionName(name, agent: "codex"))
        #expect(!VerticalTabsAgents.isSessionName("../../etc/passwd", agent: "claude"))
        #expect(!VerticalTabsAgents.isSessionName("short", agent: "claude"))
        #expect(!VerticalTabsAgents.isSessionName(String(repeating: "a", count: 80), agent: "claude"))
    }

    @Test func aSessionNamedBeforeItsFileExistsIsFoundOnceItDoes() throws {
        let projects = try projects()
        defer { try? FileManager.default.removeItem(at: projects) }
        let name = UUID().uuidString.lowercased()
        // Claude Code says a session started before it has written anything.
        #expect(VerticalTabsAgents.transcriptPath(name, agent: "claude", in: projects) == nil)
        let file = projects.appendingPathComponent("-work-app").appendingPathComponent(name + ".jsonl")
        try Data("{}\n".utf8).write(to: file)
        // Not finding it earlier was not remembered.
        #expect(VerticalTabsAgents.transcriptPath(name, agent: "claude", in: projects) == file.path)
    }
}
