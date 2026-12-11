import Foundation
import Testing
@testable import Ghostty

/// Review feedback is lines of the reviewed code in backticks, with a file's path on a line
/// of its own. It only ever goes to an agent: a shell would run it.
struct ReviewFeedbackTests {
    @Test func feedbackGoesToARunningAgent() {
        #expect(ReviewInbox.feedbackRefusal(paneOpen: true, agentRunning: true) == nil)
    }

    @Test func nothingIsTypedOnceTheAgentHasQuit() throws {
        // The pane is still open, back at its shell.
        let refusal = try #require(ReviewInbox.feedbackRefusal(paneOpen: true, agentRunning: false))
        #expect(refusal.contains("isn't running"))
        #expect(refusal.contains("nothing was typed"))
    }

    @Test func aClosedTabIsRefusedToo() throws {
        let refusal = try #require(ReviewInbox.feedbackRefusal(paneOpen: false, agentRunning: false))
        #expect(refusal.contains("closed"))
        #expect(ReviewInbox.feedbackRefusal(paneOpen: false, agentRunning: true) != nil)
    }
}
