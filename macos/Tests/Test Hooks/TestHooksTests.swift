import Foundation
import Testing
@testable import Ghostty

/// The test log that test copies write to (`TELLURION_TEST_LOG`): every writer appends
/// through `TestHooks.note`, so lines from different hooks never overwrite each other.
struct TestHooksTests {
    // The log is passed in, not set in the environment: the core keeps the list of variables it
    // found at launch, and a config loaded after one is removed reads past what's left.
    @Test func notesAppendLinesToTheLog() throws {
        // Release-style builds have no test log at all.
        guard TestHooks.available else { return }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("test-log-\(UUID().uuidString).txt").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        TestHooks.note("first", to: path)
        TestHooks.note("setup: ok", to: path)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "first\nsetup: ok\n")
    }

    @Test func aLineIsOnlyBuiltForALog() {
        var built = false
        func line() -> String {
            built = true
            return "x"
        }
        TestHooks.note(line(), to: nil)
        #expect(!built)
    }
}
