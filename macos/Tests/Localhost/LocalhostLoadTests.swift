import Foundation
import Testing
@testable import Ghostty

/// What a localhost session's server uses, and the process list it's worked out from.
struct LocalhostLoadTests {
    /// A probe, never to be merged: a unit test that fails, which must turn the run red.
    @Test func probeThatFails() { #expect(1 + 1 == 3) }

    @Test func aShareIsTheTimeUsedBetweenTwoLooks() {
        let meter = LocalhostLoad.Meter()
        #expect(meter.share(of: 7, time: 100, at: 10) == 0)
        #expect(meter.share(of: 7, time: 101, at: 12) == 50)
        #expect(meter.share(of: 7, time: 105, at: 14) == 200)
        // The number went to a new process, whose total starts over.
        #expect(meter.share(of: 7, time: 0.5, at: 16) == 0)
        meter.forget(except: [])
        #expect(meter.share(of: 7, time: 9, at: 18) == 0)
    }

    @Test func aProcessUsageIsInSecondsAndBytes() throws {
        let me = ProcessInfo.processInfo.processIdentifier
        let before = try #require(ProcessProbe.usage(me)), start = clock()
        var x = 0.0
        while Double(clock() - start) / Double(CLOCKS_PER_SEC) < 0.3 { x += sin(x + 1) }
        let used = try #require(ProcessProbe.usage(me)).time - before.time
        // At least what this thread used, and in seconds: a wrong unit is off by over forty times.
        #expect(used > 0.1 && used < 10, "\(used) \(x)")
        #expect(before.memory > 1_000_000)
    }

    @Test func theTableHasTheFamilyOfAProcess() throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 30 & wait"]
        try shell.run()
        defer { shell.terminate() }
        var family: Set<Int32> = []
        // A busy Mac can take a while to start the shell and its child.
        // The child is the shell's own copy for a moment, before it becomes the command.
        func isTheCommand() -> Bool { family.first.flatMap(ProcessProbe.commandLine) == "/bin/sleep 30" }
        for _ in 0..<3000 where !isTheCommand() {
            usleep(20_000)
            family = LocalhostSessions.descendants(of: shell.processIdentifier, in: LocalhostSessions.processTable())
        }
        defer { family.forEach { kill($0, SIGTERM) } }
        #expect(family.count == 1)
        #expect(family.first.flatMap(ProcessProbe.commandLine) == "/bin/sleep 30")
        #expect(LocalhostSessions.processTable()[shell.processIdentifier] == ProcessInfo.processInfo.processIdentifier)
    }
}
