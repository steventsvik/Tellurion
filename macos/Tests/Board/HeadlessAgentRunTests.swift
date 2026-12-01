import Foundation
import Testing
@testable import Ghostty

/// One run of an engine's CLI: one that takes too long is ended without stopping the handle,
/// so a caller with a second engine to try (the race judge) still tries it.
struct HeadlessAgentRunTests {
    private func run(_ handle: HeadlessAgent.Run, _ tool: String, _ arguments: [String], limit: TimeInterval) async -> AgentTools.Result {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                done.resume(returning: HeadlessAgent.run(handle, tool: tool, arguments: arguments, input: Data(), limit: limit))
            }
        }
    }

    @Test func oneThatTakesTooLongDoesNotStopTheNext() async {
        let handle = HeadlessAgent.Run()
        let began = Date()
        // Ended by the limit, not by running out: a busy test machine can be many seconds
        // late with the limit itself, so the margin is wide and the sleep far longer.
        let slow = await run(handle, "/bin/sleep", ["600"], limit: 0.3)
        #expect(Date().timeIntervalSince(began) < 240)
        #expect(slow.status != 0)
        #expect(handle.timedOut)
        #expect(!handle.isStopped)
        // The next engine, on the same handle.
        let next = await run(handle, "/bin/echo", ["answered"], limit: 30)
        #expect(next.status == 0)
        #expect(next.output == "answered\n")
        #expect(!handle.timedOut)
    }

    @Test func oneThatWasStoppedStartsNothingMore() async {
        let handle = HeadlessAgent.Run()
        handle.stop()
        let result = await run(handle, "/bin/echo", ["answered"], limit: 30)
        #expect(result.output.isEmpty)
        #expect(handle.isStopped)
        #expect(!handle.timedOut)
    }
}
