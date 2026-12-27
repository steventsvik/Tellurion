import Foundation
import Testing

@testable import Ghostty

/// A save from the editor doesn't go over a file that changed since the editor read it.
struct EditorSaveTests {
    @Test func aFileChangedSinceItWasReadIsNotSavedOverUnasked() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("editor-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.txt").path
        try "one".write(toFile: file, atomically: true, encoding: .utf8)
        let seen = try #require(EditorWebView.mtime(file))
        #expect(EditorWebView.changed(file, since: seen) == nil, "as it was read")
        #expect(EditorWebView.changed(file, since: nil) == nil, "the user agreed, or the file is new to the editor")

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seen + 5)], ofItemAtPath: file)
        let changed = try #require(EditorWebView.changed(file, since: seen), "changed by something else")
        #expect(abs(changed - (seen + 5)) < 0.001)

        try FileManager.default.removeItem(atPath: file)
        #expect(EditorWebView.changed(file, since: seen) == nil, "a file that is gone is written again")
    }
}
