import Foundation
import Testing
@testable import Ghostty

/// When a message may be typed (with Enter) into an agent whose input box can't be read:
/// any agent that isn't Claude Code or Codex. All there is to go by is the status it reports.
struct AgentInboxReadinessTests {
    @Test func nothingIsTypedIntoAPermissionPrompt() {
        // The line and its Enter would answer the prompt.
        #expect(AgentInbox.readiness(reported: .needsPermission) == .working)
        #expect(AgentInbox.readiness(reported: .needsPermission) != .ready)
    }

    @Test func aMessageWaitsWhileTheAgentWorks() {
        // A prompt can come up at any moment of a turn.
        #expect(AgentInbox.readiness(reported: .working) == .working)
    }

    @Test func anAgentBetweenTurnsTakesIt() {
        #expect(AgentInbox.readiness(reported: .ready) == .ready)
        #expect(AgentInbox.readiness(reported: .done) == .ready)
        #expect(AgentInbox.readiness(reported: .failed) == .ready)
        // It asked a question: the message is the answer.
        #expect(AgentInbox.readiness(reported: .needsInput) == .ready)
    }

    @Test func aMessageIsOnlyForOtherAgentsWhenItsSenderSaysSo() {
        let plain = AgentInbox.Delivery(surface: nil, text: "hello", label: "Test")
        #expect(!plain.anyAgent)
    }
}
