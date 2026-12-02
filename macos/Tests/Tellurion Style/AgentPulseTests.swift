import Foundation
import Testing
@testable import Ghostty

/// The sigil's finish flare is drawn frame by frame, so it has to be told when it's over.
struct AgentPulseTests {
    /// One test, in order: the pulse is shared by the whole app, so two at once would
    /// see each other's flares.
    @Test @MainActor func theFlareEndsAndSaysSoAndAnotherFinishStartsItAgain() async {
        let pulse = AgentPulse.shared
        let first = Date()
        pulse.noteFinished(at: first, lasting: 0.1)
        #expect(pulse.finishedAt == first)
        for _ in 0..<200 where pulse.finishedAt != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        // Published as over: nothing is left drawing it.
        #expect(pulse.finishedAt == nil)

        // A second agent finishes while the first one's flare is still up: the first one's
        // end, when it comes, doesn't cut the second short.
        let second = Date()
        pulse.noteFinished(at: second, lasting: 0.1)
        let third = second.addingTimeInterval(0.01)
        pulse.noteFinished(at: third, lasting: 60)
        try? await Task.sleep(nanoseconds: 600_000_000)
        #expect(pulse.finishedAt == third)

        // Leave it as it was found.
        let last = Date()
        pulse.noteFinished(at: last, lasting: 0.05)
        for _ in 0..<200 where pulse.finishedAt != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(pulse.finishedAt == nil)
    }
}
