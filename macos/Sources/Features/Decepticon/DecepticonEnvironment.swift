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

    /// What `.env` says about Tellurion's limits. Only the owned keys are read; no other
    /// value in the file is looked at.
    struct Limits: Equatable {
        var cap: Double?
        var perAgent: Double?
        var warnAt: Double?
        /// Nil: the file doesn't say, which for Decepticon is off.
        var approval: Bool?

        /// What a saved engagement would run without, in words for the question before it
        /// opens. Empty: the file holds a cap, a cap per agent, and approval is on.
        var lacking: [String] {
            var result: [String] = []
            if (cap ?? 0) <= 0 {
                result.append("No spending cap is set. Tellurion sets \(DecepticonLaunch.defaultCap) USD for the engagement.")
            }
            if (perAgent ?? 0) <= 0 {
                result.append("No cap per agent is set. Tellurion sets \(DecepticonLaunch.defaultPerAgentCap) USD.")
            }
            if approval != true {
                result.append("Asking before high-impact actions is switched off. Tellurion switches it back on.")
            }
            return result
        }

        /// The keys to write so nothing is lacking. Empty when nothing is. A cap that is set
        /// is kept as it is.
        var repairs: [String: String] {
            guard !lacking.isEmpty else { return [:] }
            var values = ["AUTO_UPDATE": "false"]
            if (cap ?? 0) <= 0 { values["DECEPTICON_BUDGET__ENGAGEMENT_USD"] = String(DecepticonLaunch.defaultCap) }
            if (perAgent ?? 0) <= 0 { values["DECEPTICON_BUDGET__PER_AGENT_USD"] = String(DecepticonLaunch.defaultPerAgentCap) }
            if (warnAt ?? 0) <= 0 { values["DECEPTICON_BUDGET__SOFT_WARN_AT_PCT"] = DecepticonLaunch.warnAt }
            if approval != true { values["DECEPTICON_HITL__ENABLED"] = "true" }
            return values
        }
    }

    /// The limits in `text`. Where a key is set more than once, the weakest setting counts:
    /// the smallest cap, and approval is on only if every line says so.
    static func limits(in text: String) -> Limits {
        var found: [String: [String]] = [:]
        for line in text.components(separatedBy: "\n") {
            guard let key = key(of: line), let equals = line.firstIndex(of: "=") else { continue }
            var value = String(line[line.index(after: equals)...])
            if let comment = value.range(of: " #") { value = String(value[..<comment.lowerBound]) }
            value = value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            found[key, default: []].append(value)
        }
        func least(_ key: String) -> Double? {
            guard let values = found[key] else { return nil }
            let numbers = values.map { Double($0) ?? 0 }
            return numbers.min()
        }
        let on: Set<String> = ["true", "t", "yes", "y", "on", "1"]
        return Limits(cap: least("DECEPTICON_BUDGET__ENGAGEMENT_USD"), perAgent: least("DECEPTICON_BUDGET__PER_AGENT_USD"),
                      warnAt: least("DECEPTICON_BUDGET__SOFT_WARN_AT_PCT"),
                      approval: found["DECEPTICON_HITL__ENABLED"].map { $0.allSatisfy { on.contains($0.lowercased()) } })
    }

    /// The limits in `.env`. Without a readable file, none.
    static func limits(home: URL = DecepticonEnvironment.home) -> Limits {
        guard let data = try? Data(contentsOf: file(home: home)), let text = String(data: data, encoding: .utf8) else {
            return Limits()
        }
        return limits(in: text)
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

    /// What Decepticon needs to be told, whoever starts it. The image tag is said here as
    /// well as in `.version` (see `DecepticonStack`): if that file went missing between the
    /// check and the start, the containers asked for are still the pinned release's.
    static func additions(home: URL = DecepticonEnvironment.home, testCopy: Bool = TestHooks.home != nil) -> [String: String] {
        var values = ["DECEPTICON_HOME": home.path, "AUTO_UPDATE": "false", "DECEPTICON_VERSION": DecepticonPin.version]
        if testCopy { values["DECEPTICON_STACK_NAME"] = testStack }
        return values
    }

    /// The PATH an app is given when it isn't started from a shell.
    static let barePath = "/usr/bin:/bin:/usr/sbin:/sbin"

    /// `current` with the folders Docker's command is kept in added at its end: those that
    /// are on this Mac and aren't in it already. At the end, so that nothing in them stands in
    /// for a program the given PATH already has: they are looked in only for what it lacks.
    /// A PATH that has them, such as a terminal's, comes back as it was.
    static func path(_ current: String?, userHome: String = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory(),
                     exists: (String) -> Bool = DecepticonEnvironment.isFolder) -> String {
        let current = (current?.isEmpty == false ? current : nil) ?? barePath
        let have = Set(current.split(separator: ":").map(String.init))
        let added = DecepticonDocker.commandFolders(home: userHome).filter { !have.contains($0) && exists($0) }
        return ([current] + added).joined(separator: ":")
    }

    static func isFolder(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }

    /// The environment for a launcher run by Tellurion: the app's, without its tokens, and
    /// with a PATH Docker can be found on however the app was started.
    static func process(base: [String: String] = ProcessInfo.processInfo.environment,
                        home: URL = DecepticonEnvironment.home, testCopy: Bool = TestHooks.home != nil,
                        path: (String?) -> String = { DecepticonEnvironment.path($0) }) -> [String: String] {
        var environment = EventToken.scrubbed(base)
        for name in withheld { environment.removeValue(forKey: name) }
        environment["PATH"] = path(environment["PATH"])
        return environment.merging(additions(home: home, testCopy: testCopy)) { $1 }
    }

    /// What the console's terminal is started with. A terminal takes the app's environment
    /// and a list of names to set, and no name can be taken away, so the two tokens are set
    /// to nothing there: a shell in the console, and whatever is typed in it, has neither.
    static func console(home: URL = DecepticonEnvironment.home, testCopy: Bool = TestHooks.home != nil) -> [String: String] {
        var values = additions(home: home, testCopy: testCopy)
        for name in withheld { values[name] = "" }
        return values
    }

    /// The same for a launcher line a shell runs: there the two names are taken out
    /// altogether, for that one command.
    static func consolePrefix(home: URL = DecepticonEnvironment.home, testCopy: Bool = TestHooks.home != nil) -> String {
        let unset = withheld.map { "-u " + $0 }.joined(separator: " ")
        let set = additions(home: home, testCopy: testCopy).sorted { $0.key < $1.key }
            .map { $0.key + "=" + AgentTools.shellQuote($0.value) }.joined(separator: " ")
        return "/usr/bin/env \(unset) \(set) HISTFILE=/dev/null"
    }
}
#endif
