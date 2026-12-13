import Foundation
import Testing

@testable import Ghostty

struct AgentImportsTests {
    private func hermesFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-" + UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: root.appendingPathComponent("memories"), withIntermediateDirectories: true)
        try "<!-- template -->\n# Persona\n\nYou are Muse. Be direct.\n- Keep answers short.\napi_key: sk-abcdefghijklmnopqrstuvwxyz\n"
            .write(to: root.appendingPathComponent("SOUL.md"), atomically: true, encoding: .utf8)
        try "Deploys go out on Fridays.\n§\nThe staging key is token: abc123\nand it rotates.\n§\nUses pnpm,\nnot npm."
            .write(to: root.appendingPathComponent("memories/MEMORY.md"), atomically: true, encoding: .utf8)
        try "Prefers short answers.".write(to: root.appendingPathComponent("memories/USER.md"), atomically: true, encoding: .utf8)
        // Things that must never be opened.
        try "OPENAI_API_KEY=sk-do-not-read".write(to: root.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try "model: x".write(to: root.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        let coder = root.appendingPathComponent("profiles/coder")
        try manager.createDirectory(at: coder, withIntermediateDirectories: true)
        try "You write code.".write(to: coder.appendingPathComponent("SOUL.md"), atomically: true, encoding: .utf8)
        // A folder under profiles that isn't one, and a name that couldn't be typed.
        try manager.createDirectory(at: root.appendingPathComponent("profiles/empty"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("profiles/bad name; rm"), withIntermediateDirectories: true)
        return root
    }

    @Test func hermesAndItsProfilesAreFoundWithPersonaAndNotes() throws {
        let root = try hermesFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let found = AgentImports.hermes(in: root)
        #expect(found.map(\.name) == ["Hermes", "Coder"])
        #expect(found.map(\.profile) == [nil, "coder"])
        #expect(found[0].purpose == "You are Muse. Be direct. Keep answers short.")
        #expect(found[0].notes == ["Prefers short answers.", "Deploys go out on Fridays.", "and it rotates.", "Uses pnpm, not npm."])
        #expect(found[1].purpose == "You write code.")
        #expect(!String(describing: found).contains("sk-"))
        #expect(AgentImports.hermes(in: root.appendingPathComponent("nothing")).isEmpty)
    }

    @Test func whereHermesKeepsItsFolder() {
        #expect(AgentImports.hermesHome(home: "/Users/me", environment: [:]).path == "/Users/me/.hermes")
        #expect(AgentImports.hermesHome(home: "/Users/me", environment: ["HERMES_HOME": "/data/hermes"]).path == "/data/hermes")
        #expect(AgentImports.hermesHome(home: "/Users/me", environment: ["HERMES_HOME": "/data/hermes/profiles/coder"]).path == "/data/hermes")
        #expect(AgentImports.hermesHome(home: "/Users/me", environment: ["HERMES_HOME": "relative"]).path == "/Users/me/.hermes")
    }

    @Test func aLongPersonaIsCutAtASentence() {
        let soul = String(repeating: "This is one sentence of the persona. ", count: 40)
        let purpose = AgentImports.purpose(from: soul, limit: 100)
        #expect(purpose.count <= 100)
        #expect(purpose.hasSuffix("persona."))
        #expect(AgentImports.purpose(from: String(repeating: "a", count: 300), limit: 100).hasSuffix("…"))
        #expect(AgentImports.purpose(from: "") == "")
    }

    @Test func aLineThatLooksLikeASecretIsLeftOut() {
        #expect(AgentImports.looksSecret("API_KEY=abc"))
        #expect(AgentImports.looksSecret("the password: hunter2"))
        // Put together here, so nothing in this file has a token's shape.
        let shaped = "gh" + "p_" + String(repeating: "ab12", count: 8)
        #expect(AgentImports.looksSecret("use \(shaped) for it"))
        #expect(!AgentImports.looksSecret("Rotate the API keys every quarter"))
        #expect(!AgentImports.looksSecret("Tokens are counted per run"))
        #expect(AgentImports.notes(from: "one\n\ntwo\n# heading\nthree") == ["one", "two three"])
    }

    @Test func aConnectedAgentRunsOnHermesOnItsProfileAndArrivesOff() throws {
        let found = AgentImports.Found(profile: "coder", name: "Coder", purpose: "You write code.", notes: [])
        let task = AgentImports.draft(found, folder: "/tmp/acme-shop", character: .scout, takenNames: ["Scout"])
        #expect(task.name == "Coder" && task.agent == "hermes" && task.profile == "coder" && task.isAgent)
        #expect(!task.enabled)
        #expect(task.problem == nil)
        #expect(AgentImports.draft(found, folder: "/tmp/a", character: .scout, takenNames: ["Coder"]).name.isEmpty)
        // The profile is typed after -p, and only a name Hermes would take ever is.
        let hermes = try #require(StartableAgent.named("hermes"))
        #expect(hermes.on(profile: "coder").line(prompt: "hi") == " hermes -p coder chat --query='hi'\n")
        #expect(hermes.on(profile: "x; rm -rf ~").line(prompt: "hi") == hermes.line(prompt: "hi"))
        #expect(hermes.on(profile: nil).line(prompt: nil) == " hermes\n")
        #expect(try #require(StartableAgent.named("claude")).on(profile: "coder").line(prompt: nil) == " claude --agent coder\n")
        #expect(try #require(StartableAgent.named("opencode")).on(profile: "coder").line(prompt: "hi") == " opencode --agent coder --prompt 'hi'\n")
        #expect(try #require(StartableAgent.named("codex")).on(profile: "coder").line(prompt: nil) == " codex\n")
        #expect(try #require(StartableAgent.named("claude")).on(profile: "x; rm -rf ~").line(prompt: nil) == " claude\n")
        #expect(AgentLauncher.line(agent: "hermes", prompt: "hi", profile: "coder") == " hermes -p coder chat --query='hi'\n")
        #expect(!AgentImports.isProfileName("-p") && !AgentImports.isProfileName("") && AgentImports.isProfileName("urban-supply_2"))
    }

    @Test func theProfileAndWhereItCameFromSurviveSaving() throws {
        var task = AgentImports.draft(.init(profile: "coder", name: "Coder", purpose: "p", notes: []), folder: "/tmp/a", character: .scout)
        task.connected = "Hermes"
        let back = try JSONDecoder().decode(ScheduledTask.self, from: JSONEncoder().encode(task))
        #expect(back.profile == "coder" && back.connected == "Hermes")
        #expect(AgentImports.isConnected(.init(profile: "coder", name: "Coder", purpose: "", notes: []), in: [back]))
        #expect(!AgentImports.isConnected(.init(profile: nil, name: "Hermes", purpose: "", notes: []), in: [back]))
        // A file edited to carry something that isn't a profile's name loses it.
        let json = String(decoding: try JSONEncoder().encode(task), as: UTF8.self).replacingOccurrences(of: "\"coder\"", with: "\"a b; c\"")
        #expect(try JSONDecoder().decode(ScheduledTask.self, from: Data(json.utf8)).profile == nil)
    }
}
