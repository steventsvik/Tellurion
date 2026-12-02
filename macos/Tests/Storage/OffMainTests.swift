import Foundation
import Testing
@testable import Ghostty

/// The rule that blocking work stays off the main thread (OffMain): a call from the main
/// thread is counted by where it came from; one from anywhere else passes unnoticed.
@Suite(.serialized) struct OffMainTests {
    @Test func offTheMainThreadNothingIsCounted() async {
        OffMain.reset()
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                OffMain.require("a test's work")
                done.resume()
            }
        }
        #expect(OffMain.counts.isEmpty)
    }

    @MainActor @Test func onTheMainThreadItIsCountedByPlace() {
        OffMain.reset()
        for _ in 0..<3 { OffMain.require("a test's work") }
        OffMain.require("other work")
        let counts = OffMain.counts
        #expect(counts.count == 2)
        #expect(counts.values.sorted() == [1, 3])
        #expect(counts.keys.contains { $0.hasPrefix("a test's work (") && $0.contains("OffMainTests.swift:") })
        #expect(AppHealth.snapshot.verdict == .fine)
        OffMain.reset()
        #expect(OffMain.counts.isEmpty)
    }

    /// The tests run inside the app, so by now it has started and other tests have driven
    /// it: none of that may have run a program or read folders on the main thread. The
    /// places this file reaches on purpose don't count.
    ///
    /// What it covers depends on when it runs, and that can't be pinned down: Swift Testing
    /// has no way to run one test after all the others, in this suite or across suites. The
    /// app's launch is always covered (it finishes before any test starts), which is where
    /// the rule matters most; a test that runs after this one is covered only by the next
    /// run in which the order falls the other way. `everSeen` survives `reset`, so the tests
    /// above can't hide anything from it, and it only reads, so it can't fail from running
    /// at the same time as another test: a place it reports was really reached.
    @Test func theAppItselfKeptTheRule() {
        let broke = OffMain.everSeen.filter { !$0.contains("OffMainTests.swift") }.sorted()
        #expect(broke.isEmpty, "On the main thread: \(broke.joined(separator: "; "))")
    }
}
