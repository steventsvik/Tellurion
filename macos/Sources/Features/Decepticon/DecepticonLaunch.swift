#if os(macOS)
import Foundation

/// The New Engagement form: what an engagement is given, the limits it runs under, and what
/// stands in the way of starting it. Nothing here is stored, the authorization least of all.
struct DecepticonLaunch: Equatable {
    var name = ""
    var target = ""
    var alsoInScope = ""
    var outOfScope = ""
    var goal = ""
    /// USD for the whole engagement, and for each agent in it. There is no "no limit".
    var cap = DecepticonLaunch.defaultCap
    var perAgentCap = DecepticonLaunch.defaultPerAgentCap
    var hours = DecepticonLaunch.defaultHours
    /// "Send usage data to Decepticon's makers."
    var telemetry = false
    /// Ticked by the user for this one launch; cleared after every launch.
    var authorized = false
    /// Decepticon asks before high-impact actions. Off only through `setAskBefore`.
    private(set) var askBefore = true

    static let defaultCap = 10
    static let defaultPerAgentCap = 5
    static let defaultHours = 2
    static let capRange = 1...500
    static let hoursRange = 1...24
    /// The share of the cap at which Decepticon warns. Fixed.
    static let warnAt = "0.7"

    /// The same sentence and the same box as ARTEX's.
    static let authorizationProblem = "Confirm that you own the target or are authorized to test it."
    static let authorizationBox = "I own this target, or have written authorization to test it."

    /// What switching approval on gets, as release 2.2.2 does it. Said on the form.
    static let approvalNote = "Decepticon then waits for your Allow or Deny before credential dumping, destructive actions, deploying implants and a few more; with no answer in time it refuses those. Release 2.2.2 also asks before every shell command and waits 2 minutes: with no answer the command runs, and Deny stops it. So an unattended run is slow, and a shell command is not held back by silence."
    /// Where the cap is set: what a cap does to a provider Decepticon has no prices for.
    static let capNote = "With a cap set, Decepticon 2.2.2 makes no model call through a provider whose cost it can't count, and none at all when it can't tell which providers are in use: the run then stops in the console with a message about the budget. Use a provider it has prices for; the cap is not lifted for one it hasn't."

    static let approvalOffQuestion = "Decepticon will run every action without asking, including credential dumping, destructive actions and deploying implants. Turn off?"

    /// Approval can be switched on freely; off only with the user's answer to the question.
    mutating func setAskBefore(_ on: Bool, confirmed: Bool = false) {
        if on || confirmed { askBefore = on }
    }

    /// Decepticon's rule for an engagement's folder name.
    static func isName(_ name: String) -> Bool {
        guard name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z"#, options: .regularExpression) != nil else { return false }
        return !name.contains("..")
    }

    /// What was typed in a field, one entry a line or separated by commas.
    static func entries(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// A network target in the form Decepticon's scope rules are written in: a host in lower
    /// case, an address, or a range that starts at its network's address. A URL, or a host
    /// with a port, is its host: the scope is by host, on every port. Nil for a file path, a
    /// repository, a wildcard or anything else: Tellurion offers engagements against network
    /// targets only, and what it can't put in that form it doesn't guess at.
    static func networkTarget(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        if lower.contains("://"), !(lower.hasPrefix("http://") || lower.hasPrefix("https://")) { return nil }
        guard !lower.hasSuffix(".git"), !lower.contains("@"), !text.hasPrefix("/"), !text.hasPrefix("~"),
              !text.hasPrefix(".") else { return nil }
        guard let entry = ArtexScopeEntry(from: text) else { return nil }
        return entry.kind == "cidr" ? canonicalRange(entry.value) : entry.value
    }

    /// `10.0.0.5/24` as `10.0.0.0/24`: the range by its network's address, which is how
    /// Decepticon writes one. Nil when it isn't a range.
    static func canonicalRange(_ range: String) -> String? {
        let parts = range.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let bits = Int(parts[1]), bits >= 0 else { return nil }
        let address = String(parts[0])
        func masked(_ bytes: [UInt8]) -> [UInt8]? {
            guard bits <= bytes.count * 8 else { return nil }
            return bytes.enumerated().map { index, byte in
                byte & UInt8(truncatingIfNeeded: 0xFF00 >> min(8, max(0, bits - index * 8)))
            }
        }
        var four = in_addr(), sixteen = in6_addr()
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if !address.contains(":"), inet_pton(AF_INET, address, &four) == 1 {
            guard var network = masked(withUnsafeBytes(of: &four) { Array($0) }),
                  inet_ntop(AF_INET, &network, &text, socklen_t(text.count)) != nil else { return nil }
        } else if inet_pton(AF_INET6, address, &sixteen) == 1 {
            guard var network = masked(withUnsafeBytes(of: &sixteen) { Array($0) }),
                  inet_ntop(AF_INET6, &network, &text, socklen_t(text.count)) != nil else { return nil }
        } else {
            return nil
        }
        return String(cString: text) + "/" + String(bits)
    }

    private var typedTargets: [String] { Self.entries(target) + Self.entries(alsoInScope) }

    /// What the engagement may reach, as it is handed to Decepticon.
    var targets: [String] {
        var seen = Set<String>()
        return typedTargets.compactMap(Self.networkTarget).filter { seen.insert($0).inserted }
    }

    var exclusions: [String] {
        var seen = Set<String>()
        return Self.entries(outOfScope).compactMap(Self.networkTarget).filter { seen.insert($0).inserted }
    }

    var cleanName: String { name.trimmingCharacters(in: .whitespaces) }
    var cleanGoal: String { goal.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What stands in the way of a launch, in the order the form asks. Empty: it may start.
    var launchProblems: [String] {
        var result: [String] = []
        if cleanName.isEmpty {
            result.append("Give the engagement a name.")
        } else if !Self.isName(cleanName) {
            result.append("The name can have letters, digits, dots, dashes and underscores, and must start with a letter or digit.")
        }
        if Self.entries(target).isEmpty {
            result.append("Give a target: a web address, a host, an address or a range.")
        }
        let unusable = typedTargets.filter { Self.networkTarget($0) == nil }
        if !unusable.isEmpty {
            result.append("Not a network target: \(unusable.prefix(3).joined(separator: ", ")). File paths and repositories can't be tested from here.")
        }
        let unusableOut = Self.entries(outOfScope).filter { Self.networkTarget($0) == nil }
        if !unusableOut.isEmpty {
            result.append("Out of scope can't be read: \(unusableOut.prefix(3).joined(separator: ", ")).")
        }
        if cleanGoal.isEmpty { result.append("Say what the engagement is for.") }
        if !Self.capRange.contains(cap) {
            result.append("Set a spending cap between \(Self.capRange.lowerBound) and \(Self.capRange.upperBound) USD.")
        }
        if perAgentCap < 1 || perAgentCap > max(cap, 1) {
            result.append("The cap per agent must be between 1 USD and the engagement's cap.")
        }
        if !Self.hoursRange.contains(hours) {
            result.append("Set a time limit between \(Self.hoursRange.lowerBound) and \(Self.hoursRange.upperBound) hours.")
        }
        if !authorized { result.append(Self.authorizationProblem) }
        return result
    }

    /// Tellurion's keys in `.env` for this launch.
    var environmentValues: [String: String] {
        [
            "AUTO_UPDATE": "false",
            "DECEPTICON_TELEMETRY": telemetry ? "basic" : "off",
            "DECEPTICON_BUDGET__ENGAGEMENT_USD": String(cap),
            "DECEPTICON_BUDGET__PER_AGENT_USD": String(perAgentCap),
            "DECEPTICON_BUDGET__SOFT_WARN_AT_PCT": Self.warnAt,
            "DECEPTICON_HITL__ENABLED": askBefore ? "true" : "false",
        ]
    }

    /// The form as it is offered for the next engagement: nothing carried over that grants
    /// anything. Approval is back on and the box is unticked.
    func afterLaunch() -> DecepticonLaunch {
        var next = self
        next.authorized = false
        next.askBefore = true
        return next
    }
}

/// A saved engagement's scope, read from the file Decepticon enforces, as plain text.
struct DecepticonScope: Equatable {
    let targets: [String]
    let exclusions: [String]
    /// The times the file allows testing in. Empty: it names none, and Decepticon then
    /// allows any time.
    var windows: [DateInterval] = []
    /// Entries the file lists that release 2.2.2 doesn't read, and so doesn't enforce: ones
    /// written as `{"pattern": …}`. They are shown, marked, and never counted as scope.
    var ignoredTargets: [String] = []
    var ignoredExclusions: [String] = []

    static let most = 200
    /// Beside an entry 2.2.2 would ignore.
    static let notEnforced = "Not enforced by Decepticon \(DecepticonPin.version)"
    /// On the open sheet when the file has such entries.
    static let ignoredNote = "This scope file has entries written in a form Decepticon \(DecepticonPin.version) doesn't read, marked above. It ignores them: an exclusion written that way does not hold, and a target written that way is not in scope. To have them count, write each as plain text in plan/roe.json, then open the engagement again."

    var hasIgnored: Bool { !ignoredTargets.isEmpty || !ignoredExclusions.isEmpty }

    /// The lines of a list as shown: what is enforced, then what isn't, each of those marked.
    static func shown(_ enforced: [String], ignored: [String]) -> [String] {
        enforced + ignored.map { "\($0)  (\(notEnforced))" }
    }

    /// Whether Decepticon would act for this engagement at `now`, as far as time goes.
    func authorized(at now: Date = Date()) -> Bool {
        windows.isEmpty || windows.contains { $0.start <= now && now < $0.end }
    }

    /// When the authorized time that holds at `now` ends. Nil when the file names none, or
    /// none holds now.
    func until(at now: Date = Date()) -> Date? {
        windows.filter { $0.start <= now && now < $0.end }.map(\.end).max()
    }

    /// `workspace/<name>/plan/roe.json`. Nil when there is none or it can't be read: such an
    /// engagement can't be opened from Tellurion.
    static func read(name: String, home: URL = DecepticonEnvironment.home) -> DecepticonScope? {
        guard DecepticonLaunch.isName(name) else { return nil }
        let file = home.appendingPathComponent("workspace/\(name)/plan/roe.json")
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size <= 4 << 20,
              let data = try? Data(contentsOf: file) else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> DecepticonScope? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rules = object["machine_enforcement"] as? [String: Any] else { return nil }
        // An entry that can't be read, or more entries than are shown, and there is no scope
        // to show: what the user would confirm must not be less than what is enforced.
        // The targets that count are the ones 2.2.2 reads: a file with none of those has no scope.
        guard let targets = patterns(rules["in_scope"]), !targets.read.isEmpty,
              let exclusions = patterns(rules["out_of_scope"]) else { return nil }
        return DecepticonScope(targets: targets.read, exclusions: exclusions.read, windows: windows(rules["authorized_windows"]),
                               ignoredTargets: targets.ignored, ignoredExclusions: exclusions.ignored)
    }

    /// Each entry is a pattern, or an object with one: 2.2.2 writes strings and also reads
    /// `{"target": …}` (`_parse_rules`). An object with a `pattern` and no `target` is one it
    /// skips: kept apart as ignored, to be shown as that. Text and nothing else. Nil when any
    /// entry is none of these.
    private static func patterns(_ value: Any?) -> (read: [String], ignored: [String])? {
        guard let items = value as? [Any] else { return value == nil || value is NSNull ? ([], []) : nil }
        guard items.count <= most else { return nil }
        var read: [String] = [], ignored: [String] = []
        for item in items {
            let object = item as? [String: Any]
            let target = object?["target"]
            let skipped = object != nil && (target == nil || target is NSNull)
            guard let text = item as? String ?? (skipped ? object?["pattern"] : target) as? String else { return nil }
            let plain = DecepticonText.plain(text, limit: 200)
            guard !plain.isEmpty else { return nil }
            if skipped { ignored.append(plain) } else { read.append(plain) }
        }
        return (read, ignored)
    }

    /// The windows 2.2.2 would count: a start and an end it can read, the end after the start.
    private static func windows(_ value: Any?) -> [DateInterval] {
        func date(_ value: Any?) -> Date? {
            guard let text = value as? String else { return nil }
            let plain = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return plain.date(from: text) ?? fractional.date(from: text)
        }
        return ((value as? [Any]) ?? []).prefix(most).compactMap { item -> DateInterval? in
            var start: Date?, end: Date?
            if let object = item as? [String: Any] {
                (start, end) = (date(object["start"]), date(object["end"]))
            } else if let pair = item as? [Any], pair.count == 2 {
                (start, end) = (date(pair[0]), date(pair[1]))
            }
            guard let start, let end, end > start else { return nil }
            return DateInterval(start: start, end: end)
        }
    }
}

/// Everything Decepticon says is text from outside: shown plain, on one line, and bounded.
enum DecepticonText {
    static func plain(_ text: String, limit: Int) -> String {
        let visible = ArtexFixScrubber.visible(text, keepingTabs: false)
            .components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return visible.count > limit ? String(visible.prefix(limit)) + "…" : visible
    }
}
#endif
