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
        #expect(path(DecepticonEnvironment.barePath, on: ["/opt/homebrew/bin"]) == "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin")
        // Docker Desktop: its link, the user's own folder, and the app's for the credential helper.
        let desktop: Set = ["/usr/local/bin", home + "/.docker/bin", "/Applications/Docker.app/Contents/Resources/bin"]
        #expect(path(DecepticonEnvironment.barePath, on: desktop)
            == "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/Users/someone/.docker/bin:/Applications/Docker.app/Contents/Resources/bin")
        #expect(path(DecepticonEnvironment.barePath, on: [home + "/.orbstack/bin", home + "/.rd/bin"])
            == "/usr/bin:/bin:/usr/sbin:/sbin:/Users/someone/.orbstack/bin:/Users/someone/.rd/bin")
    }

    @Test func whatIsAddedShadowsNothingThePathHas() {
        // Every folder that was given is looked in before any that was added.
        let all = Set(DecepticonDocker.commandFolders(home: home))
        for given in [DecepticonEnvironment.barePath, "/Users/someone/bin:/usr/bin:/bin", "/usr/local/bin:/usr/bin"] {
            let result = path(given, on: all)
            #expect(result.hasPrefix(given + ":"))
            #expect(Set(result.split(separator: ":").map(String.init)).isSuperset(of: all))
        }
    }

    @Test func onlyFoldersOnThisMacAreAdded() {
        #expect(path(DecepticonEnvironment.barePath, on: []) == DecepticonEnvironment.barePath)
        // Somebody else's home is not looked in.
        #expect(path(DecepticonEnvironment.barePath, on: ["/Users/other/.docker/bin"]) == DecepticonEnvironment.barePath)
    }

    @Test func aPathThatHasThemIsLeftAsItIs() {
        let terminal = "/Users/someone/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        #expect(path(terminal, on: ["/opt/homebrew/bin", "/usr/local/bin"]) == terminal)
        // One it lacks goes last; the rest keeps its order.
        #expect(path(terminal, on: ["/opt/homebrew/bin", home + "/.docker/bin"]) == terminal + ":/Users/someone/.docker/bin")
    }

    @Test func noPathAtAllIsTheBareOne() {
        #expect(path(nil, on: ["/opt/homebrew/bin"]) == DecepticonEnvironment.barePath + ":/opt/homebrew/bin")
        #expect(path("", on: []) == DecepticonEnvironment.barePath)
    }

    @Test func theLauncherIsRunWithThatPath() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let dock = ["PATH": DecepticonEnvironment.barePath, "HOME": home]
        let environment = DecepticonEnvironment.process(base: dock, home: fake.home, testCopy: false,
                                                        path: { path($0, on: ["/opt/homebrew/bin"]) })
        #expect(environment["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin")
        #expect(environment["HOME"] == home)
        // With nothing said, the folders are looked for on this Mac, and what was there stays.
        let real = DecepticonEnvironment.process(base: dock, home: fake.home, testCopy: false)["PATH"] ?? ""
        #expect(real.hasPrefix(DecepticonEnvironment.barePath))
        #expect(real.split(separator: ":").allSatisfy { $0.hasPrefix("/") })
    }

    // MARK: The command, as the window's Docker line sees it

    private func standing(on mac: Set<String> = [], listening: Set<String> = [],
                          environment: [String: String] = ["PATH": DecepticonEnvironment.barePath]) -> DecepticonDocker.Standing {
        DecepticonDocker.standing(home: home, environment: environment, exists: { mac.contains($0) }, listens: { listening.contains($0) })
    }

    @Test func aListeningSocketIsNotEnoughWithoutTheCommand() {
        let colima = home + "/.colima/default/docker.sock"
        // Docker answers, and nothing could start it: the page says which of the two it is.
        #expect(standing(listening: [colima]) == .noCommand)
        #expect(standing(on: ["/Applications/Docker.app"]) == .noCommand)
        #expect(standing(on: ["/opt/homebrew/bin/colima"], listening: [colima]) == .noCommand)
        // The command where a Dock launch now finds it.
        #expect(standing(on: ["/opt/homebrew/bin/docker"], listening: [colima]) == .running)
        #expect(standing(on: ["/Applications/Docker.app", "/Applications/Docker.app/Contents/Resources/bin/docker"]) == .stopped)
        // Or anywhere on the PATH Tellurion was started with.
        #expect(standing(on: ["/Users/someone/tools/docker"], listening: [colima],
                         environment: ["PATH": "/Users/someone/tools:/usr/bin"]) == .running)
        #expect(standing(on: ["/Users/someone/tools/docker"], listening: [colima]) == .noCommand)
    }

    @Test func anotherCommandIsNotDockers() {
        // Podman answers on its socket, and Decepticon's launcher asks for `docker` by name.
        let podman = home + "/.local/share/containers/podman/machine/podman.sock"
        #expect(standing(on: ["/opt/homebrew/bin/podman"], listening: [podman]) == .noCommand)
        #expect(standing(on: ["/opt/homebrew/bin/podman", "/opt/homebrew/bin/docker"], listening: [podman]) == .running)
    }

    @Test func aDockerElsewhereStillNeedsTheCommandHere() {
        let remote = ["PATH": DecepticonEnvironment.barePath, "DOCKER_HOST": "tcp://10.0.0.9:2375"]
        #expect(standing(environment: remote) == .noCommand)
        #expect(standing(on: ["/usr/local/bin/docker"], environment: remote) == .unknown)
    }

    @Test func theMissingCommandIsSaidInWords() {
        let text = DecepticonDocker.text(.noCommand) ?? ""
        #expect(text == DecepticonDocker.noCommandText)
        #expect(text.contains("can't find Docker's command, docker"))
        #expect(text.contains("/opt/homebrew/bin") && text.contains("~/.docker/bin"))
        #expect(!text.contains("Is Docker running"))
        // Nothing at all on the Mac is still the other sentence.
        #expect(standing() == .missing && DecepticonDocker.text(.missing) == DecepticonDocker.missingText)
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
