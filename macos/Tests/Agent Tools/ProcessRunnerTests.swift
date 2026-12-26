import Foundation
import Testing
@testable import Ghostty

/// Running a program to the end (ProcessRunner): large output on either pipe, large input,
/// and a program that never finishes.
struct ProcessRunnerTests {
    private func shell(_ script: String) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        return process
    }

    @Test func collectsOutputAndStatus() {
        let result = ProcessRunner.run(shell("printf out; printf err >&2; exit 3"), timeout: 10)
        #expect(result.status == 3)
        #expect(result.text == "out")
        #expect(result.errorText == "err")
        #expect(!result.timedOut)
        #expect(!result.ok)
    }

    /// One thread can run programs for hours without its autorelease pool being emptied, so the
    /// pipes can't wait for that to be closed.
    @Test func thePipesAreClosedWhenItEnds() throws {
        let missing = Process()
        missing.executableURL = URL(fileURLWithPath: "/nowhere/at-all")
        for process in [shell("printf out; printf err >&2"), missing] {
            _ = ProcessRunner.run(process, input: Data("in".utf8), timeout: 10)
            for side in [process.standardOutput, process.standardError] {
                let pipe = try #require(side as? Pipe)
                #expect(throws: (any Error).self) { try pipe.fileHandleForReading.read(upToCount: 1) }
                #expect(throws: (any Error).self) { try pipe.fileHandleForWriting.write(contentsOf: Data("x".utf8)) }
            }
        }
    }

    /// The same however it ends: stopped for taking too long, cut short, or leaving its input
    /// unread or something of its own running.
    @Test func thePipesAreClosedHoweverItEnds() throws {
        let endings: [(String, TimeInterval, Int)] = [("trap '' TERM; while :; do sleep 0.1; done", 0.3, 100), ("yes | head -c 300000; yes | head -c 300000 >&2", 60, 10),
                                                      ("exit 0", 60, 100), ("sleep 5 & exit 0", 60, 100)]
        for (script, limit, most) in endings {
            let process = shell(script)
            let result = ProcessRunner.run(process, input: Data(count: 300_000), timeout: limit, maxOutput: most)
            #expect(result.timedOut == (limit < 1) && result.truncated == (most == 10), "\(script)")
            for side in [process.standardOutput, process.standardError] {
                let pipe = try #require(side as? Pipe)
                #expect(throws: (any Error).self, "\(script)") { try pipe.fileHandleForReading.read(upToCount: 1) }
                #expect(throws: (any Error).self, "\(script)") { try pipe.fileHandleForWriting.write(contentsOf: Data("x".utf8)) }
            }
        }
    }

    /// More than a pipe holds on standard error before anything on standard output: reading
    /// one to the end and then the other would wait forever.
    @Test func aLotOfErrorOutputBeforeOutputDoesNotBlock() {
        let script = "head -c 300000 /dev/zero | tr '\\0' e >&2; head -c 300000 /dev/zero | tr '\\0' o"
        let result = ProcessRunner.run(shell(script), timeout: 30)
        #expect(result.status == 0)
        #expect(!result.timedOut)
        #expect(result.stdout.count == 300_000)
        #expect(result.stderr.count == 300_000)
        #expect(result.stdout.allSatisfy { $0 == UInt8(ascii: "o") })
        #expect(result.stderr.allSatisfy { $0 == UInt8(ascii: "e") })
    }

    /// Input larger than a pipe holds, echoed back: writing it all before reading would
    /// wait forever.
    @Test func aLotOfInputComesBackThroughCat() {
        let input = Data((0..<400_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/cat")
        let result = ProcessRunner.run(process, input: input, timeout: 30)
        #expect(result.status == 0)
        #expect(result.stdout == input)
    }

    @Test func aProgramThatIgnoresItsInputIsFine() {
        let input = Data(repeating: 0x61, count: 400_000)
        let result = ProcessRunner.run(shell("printf done"), input: input, timeout: 30)
        #expect(result.status == 0)
        #expect(result.text == "done")
    }

    @Test func aProgramThatNeverFinishesIsStopped() {
        let started = Date()
        let result = ProcessRunner.run(shell("printf before; exec sleep 60"), timeout: 0.5)
        #expect(result.timedOut)
        #expect(!result.ok)
        #expect(result.text == "before")
        #expect(Date().timeIntervalSince(started) < 10)
    }

    /// A program that exits but leaves something running with its pipes open isn't waited for.
    @Test func whatAProgramLeavesRunningIsNotWaitedFor() {
        let started = Date()
        let result = ProcessRunner.run(shell("sleep 15 & printf started"), timeout: 20)
        #expect(result.status == 0)
        #expect(!result.timedOut)
        #expect(result.text == "started")
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func aProgramThatIsNotThereSaysSo() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/nonexistent/tool-\(UUID().uuidString)")
        let result = ProcessRunner.run(process, timeout: 5)
        #expect(result.status == -1)
        #expect(result.launchError != nil)
    }

    @Test func theEventTokenIsNotPassedOn() {
        if ProcessInfo.processInfo.environment[EventToken.environmentKey] == nil { EventToken.install() }
        let result = ProcessRunner.run(shell("printf '%s' \"${\(EventToken.environmentKey):-none}\""), timeout: 10)
        #expect(result.text == "none")
    }

    @Test func standardErrorCanBeDiscarded() {
        let result = ProcessRunner.run(shell("printf err >&2; printf out"), timeout: 10, discardingError: true)
        #expect(result.text == "out")
        #expect(result.stderr.isEmpty)
    }
}
