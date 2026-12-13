import Foundation
import Testing

@testable import Ghostty

struct AgentImportPlanTests {
    private func write(_ text: String, _ path: String, in root: URL) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// A Hermes folder with a persona, notes, two abilities of its own, a stock one and one
    /// this Mac already has; and the folder standing in for Claude Code's shared skills.
    private func fixture() throws -> (hermes: URL, shared: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("import-" + UUID().uuidString)
        let hermes = base.appendingPathComponent("hermes"), shared = base.appendingPathComponent("shared")
        try write("You are Hermes. Be brief.\napi_key = abcdefgh12345678\n", "SOUL.md", in: hermes)
        try write("Prefers short answers.\n§\nWorks in Swift.", "memories/USER.md", in: hermes)
        try write("The shop's tests need Redis.", "memories/MEMORY.md", in: hermes)
        try write("---\nname: glasses-ui\n---\n", "skills/evenhub/glasses-ui/SKILL.md", in: hermes)
        try write("notes", "skills/evenhub/glasses-ui/references/layout.md", in: hermes)
        try write("TOKEN=1", "skills/evenhub/glasses-ui/.env", in: hermes)
        try write("x", "skills/evenhub/glasses-ui/secrets.json", in: hermes)
        try write("# Deploy", "skills/deploy/SKILL.md", in: hermes)
        try write("# Arxiv", "skills/research/arxiv/SKILL.md", in: hermes)
        try write("# Wrangler", "skills/wrangler/SKILL.md", in: hermes)
        try write("not a skill", "skills/research/README.md", in: hermes)
        try write("arxiv:4c887b455fa3\n", "skills/.bundled_manifest", in: hermes)
        try write("# Wrangler", "wrangler/SKILL.md", in: shared)
        return (hermes, shared)
    }

    private func agent() -> ScheduledTask {
        var task = ScheduledTask(name: "Hermes", folder: "", prompt: "")
        task.character = AgentCharacter.scout.rawValue
        return task
    }

    @Test func abilitiesAreFoundAndSorted() throws {
        let made = try fixture()
        defer { try? FileManager.default.removeItem(at: made.hermes.deletingLastPathComponent()) }
        let found = try #require(AgentImports.hermes(in: made.hermes, shared: made.shared).first)
        #expect(found.skills.map(\.id) == ["/deploy", "evenhub/glasses-ui", "research/arxiv", "/wrangler"])
        #expect(found.skills.filter(\.stock).map(\.name) == ["arxiv"])
        #expect(found.skills.filter(\.shared).map(\.name) == ["wrangler"])
        #expect(found.aboutYou == 2 && found.notes.count == 3)
        // A line that looks like a key never leaves the old agent.
        #expect(found.soul.contains("Be brief.") && !found.soul.contains("abcdefgh"))
    }

    @Test func thePlanSaysWhatComesAndWhatStays() throws {
        let made = try fixture()
        defer { try? FileManager.default.removeItem(at: made.hermes.deletingLastPathComponent()) }
        let found = try #require(AgentImports.hermes(in: made.hermes, shared: made.shared).first)
        let plan = AgentImports.plan(for: found)
        #expect(plan.items.map(\.id) == ["voice", "you", "learned", "skills/", "skills/evenhub"])
        #expect(plan.items.map(\.title) == ["Its voice", "2 notes about you", "1 thing it learned", "The deploy ability", "The glasses-ui ability"])
        #expect(plan.behind.map(\.title) == ["1 ability already on this Mac", "1 stock ability", "Schedules and tools", "Chat history and sessions",
                                             "Model and provider settings", "Keys and logins"])
        // An agent with nothing of its own still has a plan: only what stays.
        let empty = AgentImports.plan(for: .init(profile: nil, name: "Hermes", purpose: "", notes: []))
        #expect(empty.items.isEmpty && empty.behind.count == 4)
    }

    @Test func onlyWhatWasTickedIsCarried() throws {
        let made = try fixture()
        let task = agent()
        defer {
            try? FileManager.default.removeItem(at: made.hermes.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: StandingAgents.folder(for: task))
        }
        let found = try #require(AgentImports.hermes(in: made.hermes, shared: made.shared).first)
        #expect(AgentImports.carry(found, chosen: ["voice", "you", "skills/evenhub"], into: task) == 1)
        let home = StandingAgents.folder(for: task)
        let persona = try String(contentsOf: StandingAgents.personaFile(for: task), encoding: .utf8)
        #expect(persona.contains("Be brief."))
        let memory = StandingAgents.memory(of: task)
        #expect(memory.contains("From Hermes: Prefers short answers.") && memory.contains("Works in Swift.") && !memory.contains("Redis"))
        let skill = home.appendingPathComponent(".claude/skills/glasses-ui")
        let manager = FileManager.default
        #expect(manager.fileExists(atPath: skill.appendingPathComponent("SKILL.md").path))
        #expect(manager.fileExists(atPath: skill.appendingPathComponent("references/layout.md").path))
        // Nothing hidden and nothing named like a secret comes along.
        #expect(!manager.fileExists(atPath: skill.appendingPathComponent(".env").path))
        #expect(!manager.fileExists(atPath: skill.appendingPathComponent("secrets.json").path))
        #expect(!manager.fileExists(atPath: home.appendingPathComponent(".claude/skills/deploy").path))
        // The old agent is untouched, and both prompts send the new one to its voice.
        #expect(manager.fileExists(atPath: made.hermes.appendingPathComponent("skills/evenhub/glasses-ui/.env").path))
        #expect(StandingAgents.chatPrompt(for: task, purpose: "p", memory: "").contains("persona.md"))
        #expect(StandingAgents.personaLine(for: agent()).isEmpty)
    }

    @Test func anAbilityThatIsALinkOrTooBigIsLeft() throws {
        let made = try fixture()
        defer { try? FileManager.default.removeItem(at: made.hermes.deletingLastPathComponent()) }
        let base = made.hermes.deletingLastPathComponent()
        let into = base.appendingPathComponent("out")
        // A link out of the skill is not followed.
        try write("private", "outside/passwords.txt", in: base)
        let linked = made.hermes.appendingPathComponent("skills/deploy")
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("leak.txt"), withDestinationURL: base.appendingPathComponent("outside/passwords.txt"))
        #expect(AgentImports.copy(.init(name: "deploy", group: "", folder: linked), into: into))
        #expect(!FileManager.default.fileExists(atPath: into.appendingPathComponent("deploy/leak.txt").path))
        // It isn't copied over one that is already there, or under a name that could climb out.
        #expect(!AgentImports.copy(.init(name: "deploy", group: "", folder: linked), into: into))
        #expect(!AgentImports.copy(.init(name: "../deploy2", group: "", folder: linked), into: into))
        // Past the size an ability has any reason to be, none of it comes.
        try write(String(repeating: "a", count: AgentImports.mostSkillBytes + 1), "skills/big/data.txt", in: made.hermes)
        try write("# Big", "skills/big/SKILL.md", in: made.hermes)
        #expect(!AgentImports.copy(.init(name: "big", group: "", folder: made.hermes.appendingPathComponent("skills/big")), into: into))
        #expect(!FileManager.default.fileExists(atPath: into.appendingPathComponent("big").path))
        #expect(AgentImports.isSecretFile(".env.local") && AgentImports.isSecretFile("id_rsa") && !AgentImports.isSecretFile("SKILL.md"))
    }

    @Test func anImportedAgentRunsOnItsOwnAppWhenItIsHere() {
        let found = AgentImports.Found(app: "Hermes", profile: "muse", name: "Muse", purpose: "", notes: [], aboutYou: 0, soul: "", skills: [])
        #expect(AgentImports.engine(for: found, installed: { _ in true }) == "hermes")
        #expect(AgentImports.engine(for: found, installed: { _ in false }) == "claude")
    }
}
