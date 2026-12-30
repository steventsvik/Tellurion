import Foundation
import Testing

@testable import Ghostty

/// The files beside the launcher that decide which containers it starts. One test at a time:
/// the stand-in files are shared.
@Suite(.serialized)
struct DecepticonStackTests {
    /// The release's own `config-checksums.txt`, as published with v2.2.2.
    private static let manifest = """
    37c9cf130b37dba4af6fccf8443a8985c51b85e566fff3f79cce466e89ebc394  docker-compose.yml
    2677aee2e7f8763047f011986b30ba1f13a540334b73dae14be8a1d0b3ee817b  config/litellm.yaml
    e1e897e05413c79d367a7a40032e0ddc0c98b0bd2fe3f487dc6488e3cca05968  .env.example
    """

    private func withFake(_ body: (DecepticonFake) throws -> Void) throws {
        let fake = try DecepticonFake()
        DecepticonStack.filesOverride = DecepticonFake.stackFiles
        defer {
            DecepticonStack.filesOverride = nil
            fake.remove()
        }
        try FileManager.default.createDirectory(at: fake.home, withIntermediateDirectories: true)
        try body(fake)
    }

    @Test func theTwoHashesAreTheOnesTheReleasePublishes() {
        var published: [String: String] = [:]
        for line in Self.manifest.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            published[String(parts[1])] = String(parts[0])
        }
        #expect(DecepticonStack.files.map(\.path) == ["docker-compose.yml", "config/litellm.yaml"])
        for file in DecepticonStack.files {
            #expect(published[file.path] == file.sha256)
        }
    }

    @Test func theFilesAreAskedForByCommitNeverByBranchOrTag() throws {
        for file in DecepticonStack.files {
            let url = try #require(DecepticonStack.url(file))
            #expect(url.absoluteString
                == "https://raw.githubusercontent.com/BitterSecurity/Decepticon/d839e0ab97f554c7b8ad0b16173def499bd24d5f/\(file.path)")
        }
    }

    @Test func aLauncherAloneIsNotAnInstall() throws {
        try withFake { fake in
            // What Tellurion's install left before: nothing beside the launcher.
            let nothing = try #require(DecepticonStack.problem(home: fake.home, fresh: true))
            #expect(nothing.contains(".version") && nothing.contains("docker-compose.yml") && nothing.contains("config/litellm.yaml"))
            try DecepticonFake.writeStack(to: fake.home)
            #expect(DecepticonStack.problem(home: fake.home, fresh: true) == nil)
        }
    }

    @Test func onlyTheReleasesOwnVersionCounts() throws {
        try withFake { fake in
            // The launcher takes the image tag from this file; with none it asks for "latest".
            for other in ["latest", "stable", "2.2.3", "2.2", "", "v2.2.2 extra"] {
                try DecepticonFake.writeStack(to: fake.home, version: other)
                let problem = try #require(DecepticonStack.problem(home: fake.home, fresh: true), "\(other)")
                #expect(problem.contains(".version"))
                #expect(!problem.contains("docker-compose.yml"))
            }
            try DecepticonFake.writeStack(to: fake.home)
            #expect(DecepticonStack.version(home: fake.home) == "2.2.2")
            // A link is not read, wherever it points.
            let real = fake.root.appendingPathComponent("elsewhere")
            try "2.2.2\n".write(to: real, atomically: true, encoding: .utf8)
            try FileManager.default.removeItem(at: DecepticonStack.versionFile(home: fake.home))
            try FileManager.default.createSymbolicLink(at: DecepticonStack.versionFile(home: fake.home), withDestinationURL: real)
            #expect(DecepticonStack.problem(home: fake.home, fresh: true)?.contains(".version") == true)
            // Writing it replaces the link and leaves what it pointed at alone.
            try "other\n".write(to: real, atomically: true, encoding: .utf8)
            try DecepticonStack.writeVersion(home: fake.home)
            #expect(try String(contentsOf: DecepticonStack.versionFile(home: fake.home), encoding: .utf8) == "2.2.2\n")
            #expect(try String(contentsOf: real, encoding: .utf8) == "other\n")
            #expect(DecepticonStack.problem(home: fake.home, fresh: true) == nil)
        }
    }

    @Test func aChangedComposeFileIsSeenWhateverWasReadBefore() throws {
        try withFake { fake in
            try DecepticonFake.writeStack(to: fake.home)
            #expect(DecepticonStack.problem(home: fake.home) == nil)
            let compose = fake.home.appendingPathComponent("docker-compose.yml")
            // The same size and, as far as a test can make it, the same moment.
            let dates = try FileManager.default.attributesOfItem(atPath: compose.path)
            try "services: []\n".write(to: compose, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: dates[.modificationDate] as Any], ofItemAtPath: compose.path)
            let problem = try #require(DecepticonStack.problem(home: fake.home, fresh: true))
            #expect(problem.contains("docker-compose.yml") && !problem.contains("litellm") && !problem.contains(".version"))
            // A link to a file with the right bytes is still not the file.
            let real = fake.root.appendingPathComponent("compose-elsewhere")
            try (DecepticonFake.stackContents["docker-compose.yml"] ?? "").write(to: real, atomically: true, encoding: .utf8)
            try FileManager.default.removeItem(at: compose)
            try FileManager.default.createSymbolicLink(at: compose, withDestinationURL: real)
            #expect(DecepticonStack.problem(home: fake.home, fresh: true)?.contains("docker-compose.yml") == true)
        }
    }

    @Test func onlyAFileWithTheReleasesHashIsPutInPlace() throws {
        try withFake { fake in
            let file = try #require(DecepticonFake.stackFiles.first { $0.path == "config/litellm.yaml" })
            let bad = fake.root.appendingPathComponent("bad"), good = fake.root.appendingPathComponent("good")
            try "model_list: [evil]\n".write(to: bad, atomically: true, encoding: .utf8)
            try (DecepticonFake.stackContents[file.path] ?? "").write(to: good, atomically: true, encoding: .utf8)
            let destination = fake.home.appendingPathComponent(file.path)
            #expect(throws: (any Error).self) { try DecepticonStack.place(bad, as: file, home: fake.home) }
            #expect(!FileManager.default.fileExists(atPath: destination.path))
            #expect(!FileManager.default.fileExists(atPath: bad.path))
            // What is there now makes way, and a link there is replaced, not followed.
            let elsewhere = fake.root.appendingPathComponent("elsewhere")
            try "mine\n".write(to: elsewhere, atomically: true, encoding: .utf8)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: elsewhere)
            try DecepticonStack.place(good, as: file, home: fake.home)
            #expect(try String(contentsOf: destination, encoding: .utf8) == DecepticonFake.stackContents[file.path])
            #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: destination.path)) == nil)
            #expect(try String(contentsOf: elsewhere, encoding: .utf8) == "mine\n")
        }
    }

    @Test func whoeverStartsTheLauncherNamesTheImageTag() {
        let home = URL(fileURLWithPath: "/tmp/h/.decepticon")
        #expect(DecepticonEnvironment.additions(home: home, testCopy: false)["DECEPTICON_VERSION"] == "2.2.2")
        #expect(DecepticonEnvironment.process(base: ["DECEPTICON_VERSION": "latest"], home: home, testCopy: false)["DECEPTICON_VERSION"] == "2.2.2")
        #expect(DecepticonEnvironment.console(home: home, testCopy: false)["DECEPTICON_VERSION"] == "2.2.2")
        #expect(DecepticonEnvironment.consolePrefix(home: home, testCopy: false).contains("DECEPTICON_VERSION="))
        #expect(!DecepticonEnvironment.consolePrefix(home: home, testCopy: false).contains("latest"))
    }

    @Test func theInstallTextSaysWhatIsPinnedAndWhatIsNot() {
        #expect(DecepticonPin.installText.contains("docker-compose.yml"))
        #expect(DecepticonPin.installText.contains("a tag and not a checksum"))
    }
}
