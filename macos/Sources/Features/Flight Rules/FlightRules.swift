#if os(macOS)
import Foundation
import os

/// One of the user's rules about what a coding agent may do.
///
/// The words are the user's; `commands` and `paths` are what the hooks match
/// (`agent-hooks/flight_rules.py`), worked out from the words by `FlightRuleText` and
/// editable after that.
struct FlightRule: Codable, Identifiable, Equatable {
    enum Verdict: String, Codable, CaseIterable, Identifiable {
        /// The tool doesn't run, and the agent is told why.
        case deny
        /// The agent asks first, even where it otherwise wouldn't.
        case ask
        /// The tool runs without a permission prompt.
        case allow

        var id: String { rawValue }

        var title: String {
            switch self {
            case .deny: return "Stop"
            case .ask: return "Ask first"
            case .allow: return "Allow"
            }
        }
    }

    var id: String = UUID().uuidString
    /// The rule as it was written: "Never push".
    var text: String
    var verdict: Verdict
    /// Command patterns: the program and the words that follow it, `*` for anything.
    var commands: [String] = []
    /// File patterns: a plain name covers that file or folder anywhere; one with a slash is a place.
    var paths: [String] = []
    /// A path rule that covers looking at the files too, not only changing them.
    var reads = false
    /// Project folders the rule is limited to. Empty means everywhere.
    var projects: [String] = []
    var on = true

    /// Whether there is anything for the hooks to match.
    var covers: Bool { !commands.isEmpty || !paths.isEmpty }

    init(text: String, verdict: Verdict, commands: [String] = [], paths: [String] = [], reads: Bool = false) {
        self.text = text
        self.verdict = verdict
        self.commands = commands
        self.paths = paths
        self.reads = reads
    }

    private enum CodingKeys: String, CodingKey { case id, text, verdict, commands, paths, reads, projects, on }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        verdict = try container.decode(Verdict.self, forKey: .verdict)
        commands = try container.decodeIfPresent([String].self, forKey: .commands) ?? []
        paths = try container.decodeIfPresent([String].self, forKey: .paths) ?? []
        reads = try container.decodeIfPresent(Bool.self, forKey: .reads) ?? false
        projects = try container.decodeIfPresent([String].self, forKey: .projects) ?? []
        on = try container.decodeIfPresent(Bool.self, forKey: .on) ?? true
    }

    /// The rule with its patterns tidied: no blanks, no repeats.
    var tidied: FlightRule {
        var rule = self
        rule.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        rule.commands = Self.tidy(commands)
        rule.paths = Self.tidy(paths)
        rule.projects = Self.tidy(projects).map { ($0 as NSString).standardizingPath }
        return rule
    }

    private static func tidy(_ patterns: [String]) -> [String] {
        var seen = Set<String>()
        return patterns.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// The saved rules, in Tellurion's own folder, and the copy the agents' hooks read.
///
/// Rules are only ever written here, from the Flight Rules window. Nothing inside a
/// repository is read for them, so opening a clone can't loosen or add a rule.
struct FlightRuleStore {
    static var folder: URL { AgentTools.root.appendingPathComponent("flight-rules", isDirectory: true) }
    /// Every rule, on or off.
    static var savedURL: URL { folder.appendingPathComponent("saved.json") }
    /// The rules in force, for the hooks. Not there when none are: a hook that finds no
    /// file does nothing more.
    static var hooksURL: URL { folder.appendingPathComponent("rules.json") }
    /// What the hooks decided, one JSON line each.
    static var logURL: URL { folder.appendingPathComponent("log.jsonl") }

    private struct File: Codable {
        var version = 1
        var rules: [FlightRule]

        init(rules: [FlightRule]) { self.rules = rules }

        private enum CodingKeys: String, CodingKey { case version, rules }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            rules = try container.decode([FlightRule].self, forKey: .rules)
        }
    }

    private static let log = StoredFile.logger("FlightRules")

    let url: URL
    let hooks: URL
    private(set) var rules: [FlightRule] = []
    /// The saved file was there and couldn't be read; it was set aside and the list starts empty.
    private(set) var wasUnreadable = false

    init(url: URL = FlightRuleStore.savedURL, hooks: URL = FlightRuleStore.hooksURL) {
        self.url = url
        self.hooks = hooks
        switch StoredFile.load(File.self, from: url, what: "the flight rules", log: Self.log) {
        case .loaded(let file): rules = file.rules
        case .unreadable: wasUnreadable = true
        case .missing: break
        }
    }

    /// Saves the list and brings the hooks' copy up to date.
    @discardableResult
    mutating func save(_ rules: [FlightRule], inForce: Bool) -> Bool {
        self.rules = rules.map(\.tidied)
        let saved = StoredFile.write(json: File(rules: self.rules), to: url, what: "the flight rules", log: Self.log)
        return publish(inForce: inForce) && saved
    }

    /// The rules the hooks should apply: switched on, and with something to match.
    static func inForce(_ rules: [FlightRule]) -> [FlightRule] {
        rules.filter { $0.on && $0.covers }
    }

    /// Writes the hooks' copy, or removes it when the feature is off or nothing is in force.
    @discardableResult
    func publish(inForce: Bool) -> Bool {
        let active = inForce ? Self.inForce(rules) : []
        if active.isEmpty {
            StoredFile.remove(hooks, what: "the flight rules in force", log: Self.log)
            return true
        }
        return StoredFile.write(json: File(rules: active), to: hooks, what: "the flight rules in force", log: Self.log)
    }
}

/// The flight rules as the app holds them. Main thread only.
final class FlightRules: ObservableObject {
    static let shared = FlightRules()

    @Published private(set) var rules: [FlightRule]
    /// The saved rules were there and couldn't be read, so none are in force: the window says so.
    @Published private(set) var wasUnreadable: Bool
    private var store: FlightRuleStore

    init(store: FlightRuleStore = FlightRuleStore()) {
        self.store = store
        rules = store.rules
        wasUnreadable = store.wasUnreadable
    }

    private func save(_ rules: [FlightRule]) {
        store.save(rules, inForce: TellurionSettings.isOn(.flightRules))
        self.rules = store.rules
        if wasUnreadable { wasUnreadable = false }
    }

    /// Adds a rule from what was typed, newest first. Nil when it's only spaces.
    @discardableResult
    func add(_ text: String) -> FlightRule? {
        guard let rule = FlightRuleText.rule(from: text) else { return nil }
        save([rule] + rules)
        return rule
    }

    func update(_ rule: FlightRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }), rules[index] != rule.tidied else { return }
        var all = rules
        all[index] = rule
        save(all)
    }

    func remove(_ rule: FlightRule) {
        save(rules.filter { $0.id != rule.id })
    }

    /// The hooks' copy follows the feature's switch. Called at launch and when it changes.
    static func publish() {
        FlightRuleStore().publish(inForce: TellurionSettings.isOn(.flightRules))
    }
}

/// What the hooks did with the rules, newest first, read from their log.
struct FlightRuleEvent: Decodable, Identifiable, Equatable {
    let time: Double
    let agent: String
    let verdict: FlightRule.Verdict
    let rule: String
    let what: String
    let cwd: String?

    var id: String { "\(time)-\(what)" }
    var date: Date { Date(timeIntervalSince1970: time) }

    /// The newest `limit` decisions. Reads the end of the log: call it off the main thread.
    static func recent(limit: Int = 40, log: URL = FlightRuleStore.logURL) -> [FlightRuleEvent] {
        OffMain.require("reading what the flight rules decided")
        guard let handle = try? FileHandle(forReadingFrom: log) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let tail: UInt64 = 96 * 1024
        try? handle.seek(toOffset: size > tail ? size - tail : 0)
        guard let data = try? handle.readToEnd() else { return [] }
        let decoder = JSONDecoder()
        var lines = data.split(separator: UInt8(ascii: "\n"))
        // Started in the middle of a line.
        if size > tail, !lines.isEmpty { lines.removeFirst() }
        return lines.suffix(limit).reversed().compactMap { try? decoder.decode(FlightRuleEvent.self, from: Data($0)) }
    }
}
#endif
