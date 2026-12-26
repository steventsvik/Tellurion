import Foundation
import Testing
@testable import Ghostty

struct MoveToApplicationsTests {
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("move-\(UUID().uuidString)")

    /// Something like an app, with the mark of a download on it and on what's inside.
    private func app(_ name: String, says text: String, version: String? = nil) throws -> URL {
        let app = root.appendingPathComponent(name), inside = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: inside.appendingPathComponent("it"))
        if let version { try info(app, version) }
        for path in [app.path, inside.appendingPathComponent("it").path] { setxattr(path, "com.apple.quarantine", "x", 1, 0, 0) }
        return app
    }

    private func info(_ app: URL, _ version: String) throws {
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleVersion": version], format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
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

    /// Moving 2.7 and having 2.6 open would be a surprise, so that's said and nothing is touched.
    @Test func anOlderOneInApplicationsIsNotOpenedInItsPlace() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let from = try app("new.app", says: "new", version: "2.7.0"), folder = root.appendingPathComponent("Applications")
        let there = try app("Applications/Tellurion.app", says: "old", version: "2.6.9")
        let error = #expect(throws: MoveToApplications.Failure.self) { try MoveToApplications.copy(from, into: folder) { _ in true } }
        #expect(error?.errorDescription?.contains("2.6.9") == true)
        #expect(try String(contentsOf: there.appendingPathComponent("Contents/MacOS/it"), encoding: .utf8) == "old")
        // The same one, or a newer one, is what you wanted. As numbers: 2.10 comes after 2.7.
        for version in ["2.7.0", "2.10.0"] {
            try info(there, version)
            #expect(try MoveToApplications.copy(from, into: folder) { _ in true }.path == there.path)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Tellurion.app"])
    }

    @Test func aLinkInApplicationsIsNotTakenForTheApp() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileManager.default, from = try app("new.app", says: "new"), folder = root.appendingPathComponent("Applications")
        let link = folder.appendingPathComponent("Tellurion.app")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // To a place that can't update either: opening it would change nothing.
        try files.createSymbolicLink(at: link, withDestinationURL: app("AppTranslocation/d/Tellurion.app", says: "same"))
        #expect(throws: MoveToApplications.Failure.self) { try MoveToApplications.copy(from, into: folder) { _ in true } }
        // To nothing: refused before anything is copied, and the link stays.
        try files.removeItem(at: link)
        try files.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("gone.app"))
        #expect(throws: MoveToApplications.Failure.self) { try MoveToApplications.copy(from, into: folder) { $0 != link } }
        #expect(try files.contentsOfDirectory(atPath: folder.path) == ["Tellurion.app"])
    }

    @Test func aCopyThatFailsLeavesNothing() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Applications")
        #expect(throws: (any Error).self) { try MoveToApplications.copy(root.appendingPathComponent("ejected.app"), into: folder) { _ in true } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        // Something took the name while it was being copied: that stays, and the copy goes.
        let from = try app("new.app", says: "new")
        #expect(throws: (any Error).self) {
            try MoveToApplications.copy(from, into: folder) { _ in
                try? Data("mine".utf8).write(to: folder.appendingPathComponent("Tellurion.app"))
                return true
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Tellurion.app"])
        #expect(try String(contentsOf: folder.appendingPathComponent("Tellurion.app"), encoding: .utf8) == "mine")
    }

    @MainActor @Test func itOpensOnlyWhenTheAppReallyQuits() {
        let app = URL(fileURLWithPath: "/nowhere/Tellurion.app")
        var opened: [URL] = [], steps: [String] = []
        // Quit: the opener starts as the app closes, however long the question was up.
        MoveToApplications.reopen(app, prepare: { steps.append("prepare") }, quit: { MoveToApplications.quitting { opened.append($0) } }, calledOff: {})
        #expect(opened == [app] && steps == ["prepare"])
        // Called off: nothing is left to open at a later quit, and the plan to resume goes.
        MoveToApplications.reopen(app, prepare: {}, quit: {}, calledOff: { steps.append("forget") })
        MoveToApplications.quitting { opened.append($0) }
        #expect(opened == [app] && steps == ["prepare", "forget"])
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
