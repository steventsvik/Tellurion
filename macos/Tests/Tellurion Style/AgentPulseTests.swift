import Foundation
import Testing
@testable import Ghostty

/// The sigil's finish flare is drawn frame by frame, so it has to be told when it's over.
struct AgentPulseTests {
    @Test @MainActor func theFlareEndsAndSaysSo() async {
        let pulse = AgentPulse.shared
        let start = Date()
        pulse.noteFinished(at: start, lasting: 0.1)
        #expect(pulse.finishedAt == start)
        for _ in 0..<30 where pulse.finishedAt != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        // Published as over: nothing is left drawing it.
        #expect(pulse.finishedAt == nil)
    }

    @Test @MainActor func anotherFinishMeanwhileStartsItAgain() async {
        let pulse = AgentPulse.shared
        let first = Date()
        pulse.noteFinished(at: first, lasting: 0.1)
        let second = first.addingTimeInterval(0.05)
        pulse.noteFinished(at: second, lasting: 0.6)
        try? await Task.sleep(nanoseconds: 300_000_000)
        // The first one's end didn't cut the second short.
        #expect(pulse.finishedAt == second)
        for _ in 0..<30 where pulse.finishedAt != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(pulse.finishedAt == nil)
    }
}
