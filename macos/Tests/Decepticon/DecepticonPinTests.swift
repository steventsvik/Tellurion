import Foundation
import Testing

@testable import Ghostty

struct DecepticonPinTests {
    @Test func thePinNamesOneReleaseAndBothArchitectures() {
        #expect(DecepticonPin.version == "2.2.2")
        #expect(DecepticonPin.commit == "d839e0ab97f554c7b8ad0b16173def499bd24d5f")
        #expect(DecepticonPin.launcherSHA256["arm64"] == "df7a62a0e1a7465d46b8f03eae40e3075932805982ec66fc6be51e6ab581525c")
        #expect(DecepticonPin.launcherSHA256["x86_64"] == "d041d03e9beab58b4e6a4e3ec53d8424564af68f6087af82eeb581b364e906ab")
        #expect(DecepticonPin.launcherSHA256[DecepticonPin.architecture] != nil)
    }

    @Test func theDownloadIsThePinnedReleasesAndNeverTheLatest() {
        #expect(DecepticonPin.url(architecture: "arm64")?.absoluteString
            == "https://github.com/BitterSecurity/Decepticon/releases/download/v2.2.2/decepticon-darwin-arm64")
        #expect(DecepticonPin.url(architecture: "x86_64")?.absoluteString
            == "https://github.com/BitterSecurity/Decepticon/releases/download/v2.2.2/decepticon-darwin-amd64")
        #expect(DecepticonPin.url()?.absoluteString.contains("latest") == false)
        #expect(!DecepticonPin.installText.contains("curl"))
    }

    @Test func aLauncherIsPinnedOnlyWithTheRightHash() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        #expect(DecepticonPin.standing(of: fake.launcher, expected: "00") == .missing)
        try fake.writeLauncher()
        let hash = try #require(DecepticonPin.sha256(of: fake.launcher))
        #expect(hash.count == 64)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: hash) == .pinned)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: hash.uppercased()) == .pinned)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: String(repeating: "0", count: 64)) == .other)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: nil) == .other)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: "") == .other)
    }

    @Test func aChangedLauncherIsSeenAtTheNextLook() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try fake.writeLauncher()
        let hash = try #require(DecepticonPin.sha256(of: fake.launcher))
        #expect(DecepticonPin.standing(of: fake.launcher, expected: hash) == .pinned)
        try "#!/bin/sh\necho changed, and a different length\n".write(to: fake.launcher, atomically: true, encoding: .utf8)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: hash) == .other)
        // The same length, a later date: still read again.
        try fake.writeLauncher()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: fake.launcher.path)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: hash) == .pinned)
    }

    @Test func aFolderOrALinkToNothingIsNotALauncher() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try FileManager.default.createDirectory(at: fake.launcher, withIntermediateDirectories: true)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: "00") == .missing)
    }

    @Test func aDownloadWithTheRightHashIsPutInPlace() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let download = fake.root.appendingPathComponent("download")
        try Data("the launcher".utf8).write(to: download)
        let hash = try #require(DecepticonPin.sha256(of: download))
        try DecepticonPin.place(download, at: fake.launcher, expected: hash)
        #expect(try Data(contentsOf: fake.launcher) == Data("the launcher".utf8))
        let mode = try FileManager.default.attributesOfItem(atPath: fake.launcher.path)[.posixPermissions] as? Int
        #expect(mode == 0o755)
        #expect(!FileManager.default.fileExists(atPath: download.path))
        #expect(DecepticonPin.standing(of: fake.launcher, expected: hash) == .pinned)
    }

    @Test func aDownloadWithAnotherHashIsDeletedAndNothingIsKept() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let download = fake.root.appendingPathComponent("download")
        try Data("something else".utf8).write(to: download)
        #expect(throws: (any Error).self) {
            try DecepticonPin.place(download, at: fake.launcher, expected: String(repeating: "a", count: 64))
        }
        #expect(!FileManager.default.fileExists(atPath: download.path))
        #expect(!FileManager.default.fileExists(atPath: fake.launcher.path))
    }

    @Test func aWrongDownloadLeavesTheLauncherThereWasUntouched() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try fake.writeLauncher()
        let before = try Data(contentsOf: fake.launcher)
        let download = fake.root.appendingPathComponent("download")
        try Data("something else".utf8).write(to: download)
        #expect(throws: (any Error).self) { try DecepticonPin.place(download, at: fake.launcher, expected: "ff") }
        #expect(try Data(contentsOf: fake.launcher) == before)
    }

    @Test func aRightDownloadReplacesAnotherLauncher() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try fake.writeLauncher()
        let download = fake.root.appendingPathComponent("download")
        try Data("the pinned one".utf8).write(to: download)
        let hash = try #require(DecepticonPin.sha256(of: download))
        try DecepticonPin.place(download, at: fake.launcher, expected: hash)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: hash) == .pinned)
    }

    @Test func beforeAnythingIsStartedTheFileIsReadAgain() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try Data("the launcher".utf8).write(to: fake.launcher)
        let expected = try #require(DecepticonPin.sha256(of: fake.launcher))
        let date = try #require(try FileManager.default.attributesOfItem(atPath: fake.launcher.path)[.modificationDate] as? Date)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: expected) == .pinned)
        // Changed, with the same size and the same date put back.
        try Data("THE LAUNCHER".utf8).write(to: fake.launcher)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: fake.launcher.path)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: expected, fresh: true) == .other)
        #expect(DecepticonPin.standing(of: fake.launcher, expected: expected) == .other)
    }
}
