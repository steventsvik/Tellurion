import Foundation
import Testing
@testable import Ghostty

struct MoveToApplicationsTests {
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("move-\(UUID().uuidString)")

    /// Something like an app, with the mark of a download on it and on what's inside.
    private func app(_ name: String, says text: String) throws -> URL {
        let app = root.appendingPathComponent(name), inside = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: inside.appendingPathComponent("it"))
        for path in [app.path, inside.appendingPathComponent("it").path] { setxattr(path, "com.apple.quarantine", "x", 1, 0, 0) }
        return app
    }

    private func marked(_ url: URL) -> Bool { getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0 }

    @Test func itKnowsWhereItCannotUpdate() {
        func place(_ path: String, readOnly: Bool) -> MoveToApplications.Place? { MoveToApplications.place(URL(fileURLWithPath: path)) { _ in readOnly } }
        #expect(place("/private/var/folders/ab/T/AppTranslocation/1234/d/Tellurion.app", readOnly: true) == .copy)
        #expect(place("/Volumes/Tellurion/Tellurion.app", readOnly: true) == .diskImage)
        // On an outside disk it can write to, and in the usual places, it updates by itself.
        #expect(place("/Volumes/Work/Tellurion.app", readOnly: false) == nil)
        #expect(place("/Applications/Tellurion.app", readOnly: true) == nil && place("/tmp/Downloads/Tellurion.app", readOnly: false) == nil)
        #expect(!MoveToApplications.isReadOnly(FileManager.default.temporaryDirectory))
    }

    @Test func itIsCopiedWithoutTheDownloadMark() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let from = try app("Tellurion copy.app", says: "new"), folder = root.appendingPathComponent("Applications")
        #expect(marked(from))
        let to = try MoveToApplications.copy(from, into: folder) { _ in true }
        #expect(to.lastPathComponent == "Tellurion.app" && !marked(to) && !marked(to.appendingPathComponent("Contents/MacOS/it")))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Tellurion.app"] && marked(from))
    }

    @Test func whatIsThereIsNeverReplaced() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let from = try app("new.app", says: "new"), folder = root.appendingPathComponent("Applications"), there = try app("Applications/Tellurion.app", says: "old")
        #expect(try MoveToApplications.copy(from, into: folder) { _ in true }.path == there.path)
        #expect(throws: (any Error).self) { try MoveToApplications.copy(from, into: folder) { _ in false } }
        #expect(try String(contentsOf: there.appendingPathComponent("Contents/MacOS/it"), encoding: .utf8) == "old")
        // A copy that isn't what's running isn't left behind.
        let empty = root.appendingPathComponent("Empty")
        #expect(throws: (any Error).self) { try MoveToApplications.copy(from, into: empty) { _ in false } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: empty.path).isEmpty)
    }

    @Test func onlyTheSameSignerIsGenuine() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(MoveToApplications.isGenuine(Bundle.main.bundleURL))
        #expect(try !MoveToApplications.isGenuine(app("Tellurion.app", says: "x")))
        #expect(!MoveToApplications.isGenuine(URL(fileURLWithPath: "/System/Applications/Calculator.app")))
    }

    @Test func theFolderIsOneYouCanWriteTo() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let own = root.appendingPathComponent("mine")
        #expect(MoveToApplications.folder(shared: root, own: own) == root && MoveToApplications.folder(shared: URL(fileURLWithPath: "/System"), own: own) == own)
    }

    @Test func aDiskImageIsReadOnly() throws {
        // `TELLURION_TEST_VOLUME`: a mounted read-only image, when there is one to try.
        guard let volume = ProcessInfo.processInfo.environment["TELLURION_TEST_VOLUME"] else { return }
        #expect(MoveToApplications.place(URL(fileURLWithPath: volume).appendingPathComponent("Tellurion.app")) == .diskImage)
    }
}
