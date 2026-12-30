import Foundation
import Testing

@testable import Ghostty

/// The PATH Decepticon's launcher is run with. The launcher finds Docker by its name alone,
/// and an app started from the Dock is given a PATH with none of the folders Docker is in.
struct DecepticonDockerPathTests {
    private let home = "/Users/someone"

    private func path(_ current: String?, on mac: Set<String>) -> String {
        DecepticonEnvironment.path(current, userHome: home, exists: { mac.contains($0) })
    }

    @Test func aDockLaunchGetsTheFoldersDockerIsIn() {
        // Homebrew on Apple silicon, as with Colima.
        #expect(path(DecepticonEnvironment.barePath, on: ["/opt/homebrew/bin"]) == "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        // Docker Desktop: its link, the user's own folder, and the app's for the credential helper.
        let desktop: Set = ["/usr/local/bin", home + "/.docker/bin", "/Applications/Docker.app/Contents/Resources/bin"]
        #expect(path(DecepticonEnvironment.barePath, on: desktop)
            == "/usr/local/bin:/Users/someone/.docker/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(path(DecepticonEnvironment.barePath, on: [home + "/.orbstack/bin", home + "/.rd/bin"])
            == "/Users/someone/.orbstack/bin:/Users/someone/.rd/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    }

    @Test func onlyFoldersOnThisMacAreAdded() {
        #expect(path(DecepticonEnvironment.barePath, on: []) == DecepticonEnvironment.barePath)
        // Somebody else's home is not looked in.
        #expect(path(DecepticonEnvironment.barePath, on: ["/Users/other/.docker/bin"]) == DecepticonEnvironment.barePath)
    }

    @Test func aPathThatHasThemIsLeftAsItIs() {
        let terminal = "/Users/someone/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        #expect(path(terminal, on: ["/opt/homebrew/bin", "/usr/local/bin"]) == terminal)
        // One it lacks goes first; the rest keeps its order.
        #expect(path(terminal, on: ["/opt/homebrew/bin", home + "/.docker/bin"]) == "/Users/someone/.docker/bin:" + terminal)
    }

    @Test func noPathAtAllIsTheBareOne() {
        #expect(path(nil, on: ["/opt/homebrew/bin"]) == "/opt/homebrew/bin:" + DecepticonEnvironment.barePath)
        #expect(path("", on: []) == DecepticonEnvironment.barePath)
    }

    @Test func theLauncherIsRunWithThatPath() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let dock = ["PATH": DecepticonEnvironment.barePath, "HOME": home]
        let environment = DecepticonEnvironment.process(base: dock, home: fake.home, testCopy: false,
                                                        path: { path($0, on: ["/opt/homebrew/bin"]) })
        #expect(environment["PATH"] == "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(environment["HOME"] == home)
        // With nothing said, the folders are looked for on this Mac, and what was there stays.
        let real = DecepticonEnvironment.process(base: dock, home: fake.home, testCopy: false)["PATH"] ?? ""
        #expect(real.hasSuffix(DecepticonEnvironment.barePath))
        #expect(real.split(separator: ":").allSatisfy { $0.hasPrefix("/") })
    }

    @Test func aFolderIsNotAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dp-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("docker")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        #expect(DecepticonEnvironment.isFolder(folder.path))
        #expect(!DecepticonEnvironment.isFolder(file.path))
        #expect(!DecepticonEnvironment.isFolder(folder.appendingPathComponent("none").path))
    }
}
