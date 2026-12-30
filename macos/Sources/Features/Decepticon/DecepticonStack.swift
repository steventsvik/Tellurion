#if os(macOS)
import Foundation

/// What the pinned launcher runs: which containers, from which file.
///
/// The launcher's checksum pins one file. What it starts is decided by three more in
/// Decepticon's folder, and left alone the launcher fills them in loosely: without `.version`
/// it asks Docker for the images tagged `latest`, and without `docker-compose.yml` it
/// downloads that file and `config/litellm.yaml` with no checksum. So Tellurion puts all three
/// there itself at install, the two files from the release's commit and checked against hashes
/// built in here, and looks at them again before anything is started. The hashes are those of
/// the files at the commit, and the same as in the release's own `config-checksums.txt`.
///
/// The images are then the ones tagged with the version. A tag is not a checksum: which image
/// a tag names is upstream's to say, as it is for anyone who installs this release.
enum DecepticonStack {
    struct File: Equatable {
        /// Inside Decepticon's folder, and inside its repository.
        let path: String
        let sha256: String
    }

    static let files = [
        File(path: "docker-compose.yml", sha256: "37c9cf130b37dba4af6fccf8443a8985c51b85e566fff3f79cce466e89ebc394"),
        File(path: "config/litellm.yaml", sha256: "2677aee2e7f8763047f011986b30ba1f13a540334b73dae14be8a1d0b3ee817b"),
    ]

    #if TELLURION_TEST_HOOKS
    /// Tests put stand-in files, and their hashes, in place of the release's.
    nonisolated(unsafe) static var filesOverride: [File]?
    #endif

    static var pinned: [File] {
        #if TELLURION_TEST_HOOKS
        if let filesOverride { return filesOverride }
        #endif
        return files
    }

    /// The file at the pinned commit: a commit can't be moved the way a tag or a branch can.
    static func url(_ file: File) -> URL? {
        URL(string: "https://raw.githubusercontent.com/BitterSecurity/Decepticon/\(DecepticonPin.commit)/\(file.path)")
    }

    /// The file the launcher takes the image tag from. One line, the version without a `v`,
    /// as Decepticon's own installer writes it.
    static func versionFile(home: URL = DecepticonEnvironment.home) -> URL { home.appendingPathComponent(".version") }

    /// What `.version` says, when it is a plain file. A link is not read.
    static func version(home: URL = DecepticonEnvironment.home) -> String? {
        let file = versionFile(home: home)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular, (attributes[.size] as? Int ?? 0) <= 64,
              let data = try? Data(contentsOf: file) else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What isn't the pinned release's, in words; nil when the version marker and both files
    /// are. With any of them wrong nothing is started. `fresh` reads the files again whatever
    /// was read at the last look.
    static func problem(home: URL = DecepticonEnvironment.home, fresh: Bool = false) -> String? {
        var wrong: [String] = []
        if version(home: home) != DecepticonPin.version { wrong.append(".version") }
        for file in pinned
        where DecepticonPin.standing(of: home.appendingPathComponent(file.path), expected: file.sha256, fresh: fresh) != .pinned {
            wrong.append(file.path)
        }
        guard !wrong.isEmpty else { return nil }
        return "Not release \(DecepticonPin.version)'s in ~/.decepticon, or missing: \(wrong.joined(separator: ", ")). "
            + "With that the launcher could start containers of another version, so Tellurion starts nothing."
    }

    /// Puts a downloaded file in its place if, and only if, it is the pinned release's. A
    /// file that isn't is deleted and what was there stays.
    static func place(_ downloaded: URL, as file: File, home: URL = DecepticonEnvironment.home) throws {
        let fm = FileManager.default
        guard DecepticonPin.sha256(of: downloaded) == file.sha256.lowercased() else {
            try? fm.removeItem(at: downloaded)
            throw HookInstaller.Failure(message: "The download is not \(file.path) of the Decepticon \(DecepticonPin.version) release that Tellurion is pinned to (its checksum differs). It was not installed.")
        }
        let destination = home.appendingPathComponent(file.path)
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: downloaded.path)
        // Whatever has that name now, a link included, makes way: the file itself is replaced,
        // never what a link points at.
        if (try? fm.attributesOfItem(atPath: destination.path)) != nil { try fm.removeItem(at: destination) }
        try fm.moveItem(at: downloaded, to: destination)
    }

    /// Writes the version marker. The write replaces the name, so a link there is not followed.
    static func writeVersion(home: URL = DecepticonEnvironment.home) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let file = versionFile(home: home)
        if (try? fm.destinationOfSymbolicLink(atPath: file.path)) != nil { try fm.removeItem(at: file) }
        try Data((DecepticonPin.version + "\n").utf8).write(to: versionFile(home: home), options: .atomic)
    }

    static let cardTitle = "The launcher is release \(DecepticonPin.version)'s; the rest isn't yet"
    static let cardText = """
        Which containers the launcher starts is decided by three files in ~/.decepticon: .version, \
        docker-compose.yml and config/litellm.yaml. Without them it would start the images tagged \
        “latest” that day and download the other two unchecked. Finish Installing downloads the two \
        files as they are at release \(DecepticonPin.version)'s commit, checks each against a checksum \
        built into Tellurion, and writes .version. Files of those names that are there now are replaced; \
        your .env and your engagements are not touched.
        """
}
#endif
