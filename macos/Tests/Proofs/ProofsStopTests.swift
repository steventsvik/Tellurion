import Foundation
import Testing
@testable import Ghostty

/// A download for Proofs runs in programs its script started. Quitting, or switching Proofs
/// off, ends those too.
@Suite(.ownThreads) struct ProofsStopTests {
    @Test func endingItEndsWhatItStarted() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // With `-m` each has a process group of its own, which ending the first one doesn't reach.
        process.arguments = ["-c", "set -m; /bin/sh -c 'set -m; sleep 300 & wait' & wait"]
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        func started() -> Set<Int32> { LocalhostSessions.descendants(of: process.processIdentifier, in: LocalhostSessions.processTable()) }
        try await wait { started().count >= 2 }
        let children = started()
        ProofsModel.end(process)
        defer { for pid in children { kill(pid, SIGKILL) } }
        try await wait { !process.isRunning && children.allSatisfy { kill($0, 0) != 0 } }
        // Ended, or never started: nothing to do, and nothing goes wrong.
        ProofsModel.end(process)
        ProofsModel.end(Process())
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<2400 where !done() { try await Task.sleep(nanoseconds: 25_000_000) }
        try #require(done())
    }
}
