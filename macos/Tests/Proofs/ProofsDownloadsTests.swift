import Foundation
import Testing
@testable import Ghostty

/// Deleting what Proofs downloaded leaves the proofs themselves, and what they're read from.
struct ProofsDownloadsTests {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("proofs-\(UUID().uuidString)")
        for path in ["engine/abc/runner.py", "workspaces/_base/.lake/packages/mathlib/Mathlib.olean", "workspaces/primes/src/Main.lean",
                     "gates/primes.json", "data.db"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 5000).write(to: file)
        }
        return root
    }

    @Test func onlyTheDownloadsAreCountedAndDeleted() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let downloads = ProofsDownloads(root: root)
        #expect(downloads.folders.count == 2)
        #expect(downloads.size() >= 10_000)
        try downloads.delete()
        #expect(downloads.folders.isEmpty)
        #expect(downloads.size() == 0)
        for path in ["workspaces/primes/src/Main.lean", "gates/primes.json", "data.db"] {
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path))
        }
        // Nothing left to delete is not an error.
        try downloads.delete()
    }

    @Test func aLinkInPlaceOfAFolderIsLeftAlone() throws {
        let root = try folder(), other = try folder()
        defer { for url in [root, other] { try? FileManager.default.removeItem(at: url) } }
        let base = root.appendingPathComponent("workspaces/_base")
        try FileManager.default.removeItem(at: base)
        try FileManager.default.createSymbolicLink(at: base, withDestinationURL: other)
        try ProofsDownloads(root: root).delete()
        #expect(FileManager.default.fileExists(atPath: other.appendingPathComponent("data.db").path))
        #expect(FileManager.default.fileExists(atPath: base.path))
    }

    @Test func thePageIsAboutTheProofsOnceAnAgentCanUseTheTools() {
        var setup = Proofs.Setup(engine: true, mathlib: true, tools: ["lake": true, "lean": true])
        #expect(setup.ready && !setup.started)
        setup.connected = ["claude": false, "codex": true]
        #expect(setup.started)
        setup.mathlib = false
        #expect(!setup.started)
    }
}
