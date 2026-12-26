import Foundation
import Testing
@testable import Ghostty

/// What's kept of a moment the app didn't answer.
struct FreezeTraceTests {
    private let report = """
    Analysis of sampling ghostty (pid 1) every 5 milliseconds
    Path:            /Users/somebody/Applications/Tellurion.app/Contents/MacOS/ghostty

    Call graph:
        200 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)
        + 200 start  (in dyld) + 6652  [0x18fd10d7c]
        +   200 ???  (in ghostty)  load address 0x10097c000 + 0x3010  [0x10097f010]
        +     200 read  (in libsystem_kernel.dylib) + 8  [0x1]  /Users/somebody/x.swift:4

    Total number in stack (recursive counted multiple, when >=5):

    Binary Images:
           0x10097c000 - 0x1 com.example (1) <AA> /Users/somebody/Applications/Tellurion.app/Contents/MacOS/ghostty
    """

    @Test func onlyTheCallsAreKept() throws {
        let calls = try #require(FreezeTrace.calls(in: report, home: "/Users/somebody"))
        #expect(calls.hasPrefix("Call graph:"))
        #expect(calls.contains("load address 0x10097c000 + 0x3010"))
        #expect(!calls.contains("Binary Images") && !calls.contains("Path:"))
        #expect(!calls.contains("somebody"))
    }

    @Test func aReportWithoutCallsIsNothing() {
        #expect(FreezeTrace.calls(in: "sample cannot examine process 1") == nil)
        #expect(FreezeTrace.calls(in: "Call graph:\n\nTotal number in stack") == nil)
    }

    @Test func aHugeReportIsCutShort() throws {
        let calls = try #require(FreezeTrace.calls(in: report, home: "/Users/somebody", limit: 80))
        #expect(calls.count <= 82)
        #expect(calls.contains("main-thread"))
    }

    @Test func theNumbersPointToACause() {
        #expect(FreezeTrace.reading(busy: 0.9, load: 3) == "the main thread was busy with work of its own")
        #expect(FreezeTrace.reading(busy: 0.1, load: 3).hasPrefix("the Mac was full"))
        #expect(FreezeTrace.reading(busy: 0.4, load: 0.3).contains("partly"))
        #expect(FreezeTrace.reading(busy: 0, load: 0.3) == "the main thread was waiting for something")
        #expect(FreezeTrace.reading(busy: nil, load: nil) == "unknown")
        let header = FreezeTrace.header(.init(waited: 2.34, busy: 0.905, load: nil), version: "2.7.0")
        #expect(header.contains("for 2.3 s"))
        #expect(header.contains("Main thread running: 91% of that time. The Mac's load: unknown."))
    }

    @Test func aThreadsWorkAndTheMacsLoadCanBeRead() throws {
        let thread = pthread_mach_thread_np(pthread_self())
        let before = try #require(FreezeTrace.cpuTime(of: thread))
        var sum = 0.0
        for number in 0..<3_000_000 { sum += Double(number).squareRoot() }
        let after = try #require(FreezeTrace.cpuTime(of: thread))
        #expect(sum > 0 && after > before)
        #expect(try #require(FreezeTrace.load()) >= 0)
    }

    @Test func aStallFromAnOlderReportStillReads() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(HealthStall.self, from: Data(#"{"time":"2026-12-25T18:29:54Z","seconds":5.4}"#.utf8))
        #expect(old.seconds == 5.4 && old.trace == nil && old.screenOff == nil)
    }
}

struct HealthFileTests {
    @Test func whatIsWrittenIsForYouOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("health-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("freeze-1.txt")
        #expect(AppHealth.write(Data("x".utf8), to: file, what: "a test"))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }
}
