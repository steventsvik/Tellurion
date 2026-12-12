import Foundation
import Testing

@testable import Ghostty

struct StandingAgentChatTests {
    private var agent: ScheduledTask {
        var task = ScheduledTask(name: "Scout", folder: "/tmp/acme", prompt: "Check CI.")
        task.character = AgentCharacter.scout.rawValue
        task.purpose = "Watch CI on main."
        return task
    }

    @Test func aChatIsToldWhoItIsHowToWorkAndWhatItRemembers() {
        let prompt = StandingAgents.chatPrompt(for: agent, purpose: "Watch CI on main.",
                                               memory: "# What Scout remembers\n\n- 2026-12-09: The cart test is flaky.\n")
        #expect(prompt.hasPrefix("You are Scout, a standing agent in Tellurion. This terminal is your chat with the user"))
        #expect(prompt.contains("Your purpose, in the user's words: Watch CI on main."))
        #expect(prompt.contains("tellurion task create --worktree"))
        #expect(prompt.contains("tellurion remember"))
        #expect(prompt.contains("- 2026-12-09: The cart test is flaky."))
        // A chat has no job of its own: that is a scheduled run's.
        #expect(!prompt.contains("This run's job"))
        #expect(prompt.count <= ScheduledTask.promptLimit)
    }

    @Test func aRunsPromptIsAsItWas() {
        let prompt = StandingAgents.prompt(for: agent, item: nil, purpose: "Watch CI on main.", memory: "- 2026-12-09: A note.\n")
        #expect(prompt.contains("This run's job: Check CI."))
        #expect(prompt.hasSuffix("- 2026-12-09: A note."))
    }

    @Test func aChatsStateIsSaidInWords() {
        #expect(StandingAgents.chatStatus(nil).text == "In chat")
        #expect(StandingAgents.chatStatus(.working).text == "Working")
        #expect(StandingAgents.chatStatus(.needsPermission).needsYou)
        #expect(StandingAgents.chatStatus(.needsInput).text == "Needs you")
        #expect(!StandingAgents.chatStatus(.done).needsYou)
    }
}
