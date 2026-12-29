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

    /// A network target as Decepticon is given it: a host, an address or a range. A URL is
    /// its host. Nil for a file path, a repository or anything else: Tellurion offers
    /// engagements against network targets only.
    static func networkTarget(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        if lower.contains("://"), !(lower.hasPrefix("http://") || lower.hasPrefix("https://")) { return nil }
        guard !lower.hasSuffix(".git"), !lower.contains("@"), !text.hasPrefix("/"), !text.hasPrefix("~"),
              !text.hasPrefix(".") else { return nil }
        return ArtexScopeEntry(from: text)?.value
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

    static let most = 200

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
        let targets = patterns(rules["in_scope"])
        guard !targets.isEmpty else { return nil }
        return DecepticonScope(targets: targets, exclusions: patterns(rules["out_of_scope"]))
    }

    /// Each entry is a pattern, or an object with one. Shown as text and nothing else.
    private static func patterns(_ value: Any?) -> [String] {
        ((value as? [Any]) ?? []).prefix(most).compactMap { item -> String? in
            let text = item as? String ?? (item as? [String: Any])?["pattern"] as? String
            return text.map { DecepticonText.plain($0, limit: 200) }.flatMap { $0.isEmpty ? nil : $0 }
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
