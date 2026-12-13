import Foundation
import Testing

@testable import Ghostty

struct AgentFirstTests {
    private func agent(prompt: String = "", folder: String = "", purpose: String = "") -> ScheduledTask {
        var task = ScheduledTask(name: "Scout", folder: folder, prompt: prompt)
        task.character = AgentCharacter.scout.rawValue
        task.purpose = purpose
        return task
    }

    @Test func anAgentNeedsOnlyAName() {
        let made = agent()
        #expect(made.problem == nil)
        #expect(!made.hasAutomation)
        #expect(made.workFolder == StandingAgents.folder(for: made).path)
        #expect(made.project == "Scout")
        var nameless = made
        nameless.name = " "
        #expect(nameless.problem == "Give it a name.")
        // A plain task is still nothing without something to do and somewhere to do it.
        #expect(ScheduledTask(name: "Check", folder: "/tmp/a", prompt: "").problem == "Write what the agent should do.")
        #expect(ScheduledTask(name: "Check", folder: "", prompt: "go").problem == "Choose the project's folder.")
    }

    @Test func anAutomationNeedsAProject() {
        #expect(agent(prompt: "Check CI").problem == "Choose the project its automation works in.")
        let working = agent(prompt: "Check CI", folder: "/tmp/acme-shop")
        #expect(working.problem == nil && working.hasAutomation)
        #expect(working.workFolder == "/tmp/acme-shop" && working.project == "acme-shop")
    }

    @Test func anAgentWithNothingToRunNeverRuns() {
        var idle = agent()
        idle.enabled = true
        idle.trigger.kind = .every
        idle.trigger.hours = 1
        idle.anchor = Date(timeIntervalSince1970: 0)
        let later = Date(timeIntervalSince1970: 2 * 3600)
        #expect(idle.clock(now: later) == .wait)
        #expect(idle.nextRun() == nil)
        #expect(StandingAgents.status(of: idle, runs: []).isEmpty)
        idle.prompt = "Check CI"
        #expect(idle.clock(now: later) == .run)
    }

    @Test func theFirstChatSettlesWhatItIsFor() {
        let first = StandingAgents.chatPrompt(for: agent(), purpose: "", memory: "")
        #expect(first.contains("This is your first chat"))
        #expect(first.contains("purpose.md"))
        #expect(first.contains("This folder is your own"))
        let later = StandingAgents.chatPrompt(for: agent(), purpose: "Watches CI.", memory: "")
        #expect(!later.contains("first chat") && later.contains("Watches CI."))
        // One with a project isn't told its folder is its own.
        #expect(!StandingAgents.chatPrompt(for: agent(folder: "/tmp/a"), purpose: "x", memory: "").contains("This folder is your own"))
    }

    @Test func whatAnAgentWroteAboutItselfIsNotWiped() throws {
        let made = agent()
        defer { try? FileManager.default.removeItem(at: StandingAgents.folder(for: made)) }
        StandingAgents.prepare(made)
        try "I watch CI.\n".write(to: StandingAgents.purposeFile(for: made), atomically: true, encoding: .utf8)
        StandingAgents.prepare(made)
        #expect(StandingAgents.purpose(of: made) == "I watch CI.")
        // What you write in its settings still wins.
        var told = made
        told.purpose = "Triage issues."
        StandingAgents.prepare(told)
        #expect(StandingAgents.purpose(of: told) == "Triage issues.")
    }
}
