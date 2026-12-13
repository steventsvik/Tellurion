import Foundation
import Testing
@testable import Ghostty

struct AgentImportSourcesTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agent-sources-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func anAgentFileIsReadApart() {
        let file = AgentImports.agentFile("""
            ---
            name: code-reviewer
            description: "Reviews a change for bugs before it is merged."
            tools: Read, Grep
            model: sonnet
            ---

            You review code. Be specific.
            """)
        #expect(file.name == "code-reviewer")
        #expect(file.description == "Reviews a change for bugs before it is merged.")
        #expect(file.body.trimmingCharacters(in: .whitespacesAndNewlines) == "You review code. Be specific.")
        // No top lines: the whole file is its instructions.
        let plain = AgentImports.agentFile("You triage issues.")
        #expect(plain.name == nil && plain.description.isEmpty && plain.body == "You triage issues.")
        // A top that never ends is not a top.
        #expect(AgentImports.agentFile("---\nname: x\nNo end.").name == nil)
    }

    @Test func claudeCodeSubagentsAreFoundByTheirOwnName() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("---\nname: code-reviewer\ndescription: Reviews a change for bugs.\n---\nYou review code.\napi_key: sk-ant-abcdefghijklmnopqrstuvwx\n".utf8)
            .write(to: root.appendingPathComponent("reviewer.md"))
        try Data("---\nname: bad name; rm -rf ~\n---\nNo.".utf8).write(to: root.appendingPathComponent("bad.md"))
        try Data("Not an agent".utf8).write(to: root.appendingPathComponent("notes.txt"))
        let project = try folder()
        defer { try? FileManager.default.removeItem(at: project) }
        let own = project.appendingPathComponent(".claude/agents", isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("You write release notes.".utf8).write(to: own.appendingPathComponent("release-notes.md"))
        // The same name again in the project: the first one found stands.
        try Data("---\nname: code-reviewer\n---\nAnother.".utf8).write(to: own.appendingPathComponent("again.md"))

        let found = AgentImports.claudeAgents(in: root, project: project.path)
        #expect(found.map(\.profile) == ["code-reviewer", "release-notes"])
        #expect(found[0].app == "Claude Code" && found[0].name == "Code reviewer")
        #expect(found[0].purpose == "Reviews a change for bugs.")
        #expect(found[0].soul == "You review code.")
        #expect(found[1].purpose == "You write release notes.")
        #expect(AgentImports.engine(for: found[0], installed: { _ in true }) == "claude")
    }

    @Test func openCodeAgentsAreFoundByTheirFile() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("---\ndescription: Plans work without changing files.\nmode: primary\n---\nYou plan.".utf8)
            .write(to: root.appendingPathComponent("planner.md"))
        let found = AgentImports.openCodeAgents(in: [root, root.appendingPathComponent("missing")])
        #expect(found.map(\.profile) == ["planner"])
        #expect(found[0].app == "OpenCode" && found[0].purpose == "Plans work without changing files.")
        #expect(AgentImports.engine(for: found[0], installed: { _ in true }) == "opencode")
        #expect(AgentImports.engine(for: found[0], installed: { _ in false }) == "claude")
    }

    @Test func itsNameIsOnlyUsedOnTheAppItCameFrom() {
        var task = ScheduledTask(name: "Reviewer", folder: "", prompt: "")
        task.character = AgentCharacter.scout.rawValue
        task.profile = "code-reviewer"
        task.connected = "Claude Code"
        task.agent = "claude"
        #expect(task.ownProfile == "code-reviewer")
        // Moved to another agent, the name means nothing there.
        task.agent = "hermes"
        #expect(task.ownProfile == nil)
        task.agent = "codex"
        #expect(task.ownProfile == nil)
        // A Hermes profile, connected before sources were kept.
        task.connected = nil
        task.agent = "hermes"
        #expect(task.ownProfile == "code-reviewer")
        task.agent = "claude"
        #expect(task.ownProfile == nil)
    }
}
