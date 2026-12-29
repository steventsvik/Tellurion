#if os(macOS)
import Foundation

/// Decepticon's one configuration file, `$DECEPTICON_HOME/.env`, and the environment its
/// launcher is run with.
///
/// The file is the user's. Tellurion changes only the keys named in `owned`, each in place or
/// appended, and leaves every other line byte for byte as it was. It never reads, shows, logs
/// or copies any other value, and keeps no second copy of the file anywhere.
enum DecepticonEnvironment {
    /// The only keys Tellurion writes.
    static let owned = [
        "AUTO_UPDATE",
        "DECEPTICON_TELEMETRY",
        "DECEPTICON_BUDGET__ENGAGEMENT_USD",
        "DECEPTICON_BUDGET__PER_AGENT_USD",
        "DECEPTICON_BUDGET__SOFT_WARN_AT_PCT",
        "DECEPTICON_HITL__ENABLED",
    ]

    /// Decepticon's own folder. A test copy gets one of its own, under its test home.
    static var home: URL {
        URL(fileURLWithPath: HookInstaller.home).appendingPathComponent(".decepticon", isDirectory: true)
    }

    static func file(home: URL = DecepticonEnvironment.home) -> URL { home.appendingPathComponent(".env") }

    /// Whether Decepticon has been set up: its launcher refuses to serve without this file.
    static func isSetUp(home: URL = DecepticonEnvironment.home) -> Bool {
        FileManager.default.fileExists(atPath: file(home: home).path)
    }

    /// `text` with each of `values` set. A key the file has keeps its place (every line that
    /// sets it); one it lacks goes at the end. Keys that aren't Tellurion's are refused.
    static func updated(_ text: String, setting values: [String: String]) -> String {
        let values = values.filter { owned.contains($0.key) }
        var missing = Set(values.keys)
        var lines = text.components(separatedBy: "\n")
        for index in lines.indices {
            guard let key = key(of: lines[index]), let value = values[key] else { continue }
            lines[index] = key + "=" + value
            missing.remove(key)
        }
        var result = lines.joined(separator: "\n")
        guard !missing.isEmpty else { return result }
        if !result.isEmpty, !result.hasSuffix("\n") { result += "\n" }
        for key in owned where missing.contains(key) {
            result += key + "=" + (values[key] ?? "") + "\n"
        }
        return result
    }

    /// The key a line sets, when it is one of Tellurion's. A comment or another key: nil.
    private static func key(of line: String) -> String? {
        var body = Substring(line).drop { $0 == " " || $0 == "\t" }
        if body.hasPrefix("export ") { body = body.dropFirst("export ".count).drop { $0 == " " } }
        guard let equals = body.firstIndex(of: "=") else { return nil }
        let name = body[..<equals].trimmingCharacters(in: .whitespaces)
        return owned.contains(name) ? name : nil
    }

    /// Sets Tellurion's keys in the existing `.env`, atomically, and keeps it private. There
    /// must be one already: Tellurion does not set Decepticon up.
    static func write(_ values: [String: String], home: URL = DecepticonEnvironment.home) throws {
        let file = file(home: home)
        guard let data = try? Data(contentsOf: file) else {
            throw HookInstaller.Failure(message: "Decepticon isn't set up yet: it has no .env in ~/.decepticon.")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw HookInstaller.Failure(message: "Decepticon's .env isn't text Tellurion can change safely. It was left as it is.")
        }
        let next = updated(text, setting: values)
        if next != text {
            try Data(next.utf8).write(to: file, options: .atomic)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// An earlier build kept a copy of `.env`, model keys included, in Tellurion's support
    /// folder, with links to Decepticon's configuration beside it. Decepticon never read
    /// either. Both are deleted; nothing else in that folder is touched.
    @discardableResult
    static func removeOldCopy(support: URL = AgentTools.supportFolder) -> Bool {
        let fm = FileManager.default
        let folder = support.appendingPathComponent("decepticon", isDirectory: true)
        guard fm.fileExists(atPath: folder.path) else { return false }
        var removed = false
        let copy = folder.appendingPathComponent("decepticon.environment")
        if fm.fileExists(atPath: copy.path) {
            removed = (try? fm.removeItem(at: copy)) != nil
        }
        let config = folder.appendingPathComponent("config", isDirectory: true)
        // Only the links it made: a real file there isn't Tellurion's to delete.
        for item in (try? fm.contentsOfDirectory(at: config, includingPropertiesForKeys: nil)) ?? []
        where (try? fm.destinationOfSymbolicLink(atPath: item.path)) != nil {
            try? fm.removeItem(at: item)
        }
        for empty in [config, folder] where (try? fm.contentsOfDirectory(atPath: empty.path))?.isEmpty == true {
            try? fm.removeItem(at: empty)
        }
        return removed
    }

    /// The names taken out of every environment Decepticon is started with.
    static let withheld = ["GHOSTTY_EXTREME_EVENT_TOKEN", "TELLURION_VENICE_TOKEN"]

    /// A test copy's services are a Compose project of their own.
    static let testStack = "tellurion-test"

    /// What Decepticon needs to be told, whoever starts it.
    static func additions(home: URL = DecepticonEnvironment.home, testCopy: Bool = TestHooks.home != nil) -> [String: String] {
        var values = ["DECEPTICON_HOME": home.path, "AUTO_UPDATE": "false"]
        if testCopy { values["DECEPTICON_STACK_NAME"] = testStack }
        return values
    }

    /// The environment for a launcher run by Tellurion: the app's, without its tokens.
    static func process(base: [String: String] = ProcessInfo.processInfo.environment,
                        home: URL = DecepticonEnvironment.home, testCopy: Bool = TestHooks.home != nil) -> [String: String] {
        var environment = EventToken.scrubbed(base)
        for name in withheld { environment.removeValue(forKey: name) }
        return environment.merging(additions(home: home, testCopy: testCopy)) { $1 }
    }

    /// The same for the console, where the launcher is started by a shell: the tokens are
    /// taken out for that one command.
    static func consolePrefix(home: URL = DecepticonEnvironment.home, testCopy: Bool = TestHooks.home != nil) -> String {
        let unset = withheld.map { "-u " + $0 }.joined(separator: " ")
        let set = additions(home: home, testCopy: testCopy).sorted { $0.key < $1.key }
            .map { $0.key + "=" + AgentTools.shellQuote($0.value) }.joined(separator: " ")
        return "/usr/bin/env \(unset) \(set) HISTFILE=/dev/null"
    }
}
#endif
