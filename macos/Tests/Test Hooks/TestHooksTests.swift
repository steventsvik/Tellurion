import Foundation
import Testing
@testable import Ghostty

/// The test log that test copies write to (`TELLURION_TEST_LOG`): every writer appends
/// through `TestHooks.note`, so lines from different hooks never overwrite each other.
@Suite(.serialized)
struct TestHooksTests {
    @Test func notesAppendLinesToTheLog() throws {
        // Release-style builds have no test log at all.
        guard TestHooks.available else { return }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("test-log-\(UUID().uuidString).txt").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let previous = ProcessInfo.processInfo.environment["TELLURION_TEST_LOG"]
        setenv("TELLURION_TEST_LOG", path, 1)
        defer {
            if let previous { setenv("TELLURION_TEST_LOG", previous, 1) } else { unsetenv("TELLURION_TEST_LOG") }
        }
        #expect(TestHooks.log == path)
        TestHooks.note("first")
        TestHooks.note("setup: ok")
        // Other suites run at the same time and may note lines of their own while the log
        // points here, so look for these two, in order, and not for the whole file.
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init)
        let first = try #require(lines.firstIndex(of: "first"))
        #expect(lines[first...].contains("setup: ok"))
        #expect(try String(contentsOfFile: path, encoding: .utf8).hasSuffix("\n"))
    }
}
