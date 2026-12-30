#if os(macOS)
import CryptoKit
import Foundation
import os

/// The one Decepticon release Tellurion installs and runs, and the check that a launcher on
/// this Mac is that release's.
///
/// Release 2.2.2 publishes no signature, so the check that counts is this one: the launcher's
/// SHA-256 is part of Tellurion's source, which a changed release can't alter. Nothing of
/// Decepticon's is run, the status commands included, unless the file matches.
enum DecepticonPin {
    static let version = "2.2.2"
    static let commit = "d839e0ab97f554c7b8ad0b16173def499bd24d5f"
    /// By this Mac's architecture, as `uname -m` names it.
    static let launcherSHA256 = [
        "arm64": "df7a62a0e1a7465d46b8f03eae40e3075932805982ec66fc6be51e6ab581525c",
        "x86_64": "d041d03e9beab58b4e6a4e3ec53d8424564af68f6087af82eeb581b364e906ab",
    ]

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    /// The release's launcher for `architecture`; upstream calls Intel `amd64`.
    static func url(architecture: String = DecepticonPin.architecture) -> URL? {
        let name = architecture == "arm64" ? "arm64" : "amd64"
        return URL(string: "https://github.com/BitterSecurity/Decepticon/releases/download/v\(version)/decepticon-darwin-\(name)")
    }

    #if TELLURION_TEST_HOOKS
    /// Tests put a stand-in launcher, and its hash, in place of the real ones.
    nonisolated(unsafe) static var launcherOverride: URL?
    nonisolated(unsafe) static var expectedOverride: String?
    #endif

    /// Where the launcher is kept: where Decepticon's own installer puts it.
    static var launcher: URL {
        #if TELLURION_TEST_HOOKS
        if let launcherOverride { return launcherOverride }
        #endif
        return URL(fileURLWithPath: HookInstaller.home).appendingPathComponent(".local/bin/decepticon")
    }

    /// The hash the launcher on this Mac must have.
    static var expected: String? {
        #if TELLURION_TEST_HOOKS
        if let expectedOverride { return expectedOverride }
        #endif
        return launcherSHA256[architecture]
    }

    enum Standing: Equatable {
        /// No launcher where it is kept.
        case missing
        /// It is the pinned release's.
        case pinned
        /// Something else: another version, or a changed file. Never run.
        case other
    }

    /// The SHA-256 of a file, in hex. Nil when it can't be read.
    static func sha256(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data?
            do { chunk = try handle.read(upToCount: 1 << 20) } catch { return nil }
            // Nothing more: the end of the file.
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private struct Seen {
        let size: Int
        let modified: Date
        let hash: String
    }

    private static let seen = OSAllocatedUnfairLock(initialState: [String: Seen]())

    /// Whether `file` is the pinned launcher. The file is read again whenever its size or date
    /// changed since the last look, and always when `fresh`: before anything is started, what
    /// was read earlier isn't relied on.
    static func standing(of file: URL = DecepticonPin.launcher, expected: String? = DecepticonPin.expected,
                         fresh: Bool = false) -> Standing {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date else {
            return .missing
        }
        let known = seen.withLock { $0[file.path] }
        let hash: String
        if !fresh, let known, known.size == size, known.modified == modified {
            hash = known.hash
        } else {
            guard let read = sha256(of: file) else { return .other }
            hash = read
            seen.withLock { $0[file.path] = Seen(size: size, modified: modified, hash: read) }
        }
        guard let expected, !expected.isEmpty else { return .other }
        return hash == expected.lowercased() ? .pinned : .other
    }

    /// The launcher's path, only when it is the pinned one. Everything that runs Decepticon
    /// asks here first, every time.
    static func verified(fresh: Bool = false) -> String? {
        standing(fresh: fresh) == .pinned ? launcher.path : nil
    }

    /// Puts a downloaded file in the launcher's place if, and only if, it is the pinned
    /// release's. A file that isn't is deleted and nothing is kept.
    static func place(_ downloaded: URL, at destination: URL = DecepticonPin.launcher,
                      expected: String? = DecepticonPin.expected) throws {
        let fm = FileManager.default
        guard let expected, let hash = sha256(of: downloaded), hash == expected.lowercased() else {
            try? fm.removeItem(at: downloaded)
            throw HookInstaller.Failure(message: "The download is not the launcher of the Decepticon \(version) release that Tellurion is pinned to (its checksum differs). Nothing was installed.")
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: downloaded.path)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: downloaded)
        } else {
            try fm.moveItem(at: downloaded, to: destination)
        }
        seen.withLock { $0[destination.path] = nil }
    }

    /// What installing it means for this Mac, said before the button.
    static let risksText = "Before you install: Decepticon's own containers are given Docker's socket, which is control of Docker on this Mac and of the folders Docker shares. All engagements use one sandbox, so work for different clients shouldn't share a Mac user. Its model proxy, databases and agent service listen on this Mac only, protected by the passwords in its .env. A host you name as a target is looked up in public certificate records."

    /// The pinned hash, shortened for the install text.
    static var shortHash: String {
        guard let expected, expected.count > 16 else { return expected ?? "" }
        return String(expected.prefix(8)) + "…" + String(expected.suffix(7))
    }

    /// What the install card says, word for word.
    static var installText: String {
        """
        Tellurion downloads the launcher of release \(version) from Decepticon's GitHub releases, and \
        the release's docker-compose.yml and config/litellm.yaml from its repository at the release's \
        commit. Each is checked against a checksum built into Tellurion before anything is run. The \
        launcher goes to ~/.local/bin/decepticon; the two files, and a .version file that says \
        \(version), go to ~/.decepticon, where Decepticon keeps its data. The first start downloads \
        several gigabytes of Docker images: the ones tagged \(version), which is a tag and not a \
        checksum. Tellurion never updates Decepticon by itself: a newer version comes with a \
        Tellurion update.
        """
    }

    static let notPinnedText = "This is not the Decepticon \(version) release that Tellurion is pinned to."
}
#endif
