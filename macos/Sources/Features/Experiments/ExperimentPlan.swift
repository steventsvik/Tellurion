#if os(macOS)
import Foundation

/// What an experiment sets out to do, agreed with the user before anything runs: the goal, the
/// one number that says whether an attempt helped, what mustn't get worse, and the limits.
struct ExperimentPlan: Codable, Equatable {
    enum Better: String, Codable { case lower, higher }

    /// Where the number comes from: the last line the command prints, or how long it takes.
    enum Reading: String, Codable { case printed, seconds }

    /// Something that has to keep working: its command must exit with 0.
    struct Guard: Codable, Equatable {
        var name: String
        var command: String
    }

    var goal: String
    var number: String
    var unit = ""
    var better: Better
    var reading: Reading = .printed
    var measure: String
    var guards: [Guard] = []
    /// The files and folders an attempt may change, from the folder the commands run in.
    var mayChange: [String]
    var attempts = 10
    var minutes = 60
    /// The most to spend at API prices; nil for no limit, which only the user can choose.
    var dollars: Double?

    static let fence = "experiment"
    static let mostAttempts = 100
    static let mostMinutes = 24 * 60
    /// The spending limit of a plan that doesn't name a usable one.
    static let usualDollars = 5.0

    /// The plan in an advisor's reply, and the reply without it. A block that can't be used
    /// comes back with why, so the advisor can be asked to fix it. `whole`: nothing more of the
    /// reply is coming, so a block without its end was cut off.
    static func find(in text: String, whole: Bool = false) -> (text: String, plan: Result<ExperimentPlan, Problem>?) {
        guard let open = text.range(of: "```\(fence)\n", options: .backwards) else { return (text, nil) }
        let rest = text[open.upperBound...]
        guard let close = rest.range(of: "\n```") else {
            return (trim(String(text[..<open.lowerBound])), whole ? .failure(Problem(message: "The plan was cut off.")) : nil)
        }
        let shown = trim(String(text[..<open.lowerBound]) + String(rest[close.upperBound...]))
        return (shown, read(Data(rest[..<close.lowerBound].utf8)))
    }

    struct Problem: Error, Equatable { var message: String }

    private struct Written: Decodable {
        var goal: String?
        var number: String?
        var unit: String?
        var better: String?
        var reading: String?
        var measure: String?
        var guards: [Guard]?
        var mayChange: [String]?
        var attempts: Int?
        var minutes: Int?
        var dollars: Double?
    }

    static func read(_ data: Data) -> Result<ExperimentPlan, Problem> {
        func problem(_ message: String) -> Result<ExperimentPlan, Problem> { .failure(Problem(message: message)) }
        guard let written = try? JSONDecoder().decode(Written.self, from: data) else { return problem("The plan isn't readable.") }
        let goal = line(written.goal, 400), number = line(written.number, 80)
        let measure = trim(written.measure ?? "")
        guard !goal.isEmpty else { return problem("The plan has no goal.") }
        guard !number.isEmpty else { return problem("The plan doesn't name its number.") }
        guard let better = written.better.flatMap(Better.init) else { return problem("The plan doesn't say whether lower or higher is better.") }
        guard isCommand(measure) else { return problem("The plan has no usable command for its number.") }
        let guards = (written.guards ?? []).map { Guard(name: line($0.name, 80), command: trim($0.command)) }
        guard guards.count <= 5, guards.allSatisfy({ !$0.name.isEmpty && isCommand($0.command) }) else {
            return problem("One of the things that mustn't get worse can't be checked.")
        }
        guard Set(guards.map(\.name)).count == guards.count else { return problem("Two of the things that mustn't get worse have the same name.") }
        let paths = (written.mayChange ?? []).map(trim)
        guard !paths.isEmpty, paths.count <= 50, paths.allSatisfy(isInside) else {
            return problem("The plan has to say which files or folders in the project may change.")
        }
        let dollars = written.dollars.flatMap { $0.isFinite && $0 > 0 ? min(max($0, 0.1), 1000) : nil } ?? usualDollars
        return .success(ExperimentPlan(
            goal: goal, number: number, unit: line(written.unit, 16), better: better,
            reading: written.reading.flatMap(Reading.init) ?? .printed, measure: measure, guards: guards, mayChange: paths,
            attempts: min(max(written.attempts ?? 10, 1), mostAttempts),
            minutes: min(max(written.minutes ?? 60, 1), mostMinutes), dollars: dollars))
    }

    /// One line, so the whole command is in view where it's agreed to.
    private static func isCommand(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 1000 && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
    }

    /// Whether `path` stays in the project: relative, and never through `..` or into `.git`.
    static func isInside(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 500, !path.hasPrefix("/"), !path.hasPrefix("~"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.union(.newlines).contains) else { return false }
        return !path.split(separator: "/").contains { $0 == ".." || $0.lowercased() == ".git" }
    }

    /// The changed files that weren't agreed to. An attempt with any is dropped, whatever its
    /// number: rewriting the test or the measuring script is the easy way to a better one.
    func offLimits(_ changed: [String]) -> [String] {
        changed.filter { file in !Self.isInside(file) || !mayChange.contains { Self.covers($0, file) } }
    }

    /// The files the commands name that attempts may change, for the user to look at before
    /// agreeing: a measuring script among them could be rewritten to print a better number.
    var exposed: [String] {
        var found: [String] = []
        let breaks = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ";|&()<>\"'`="))
        for word in ([measure] + guards.map(\.command)).flatMap({ $0.components(separatedBy: breaks) }) {
            let file = word.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
            let named = word.contains("/") || word.range(of: #"\.[A-Za-z][A-Za-z0-9]{0,4}\z"#, options: .regularExpression) != nil
            guard named, !word.hasPrefix("-"), !file.isEmpty, !found.contains(file), Self.isInside(word), offLimits([file]).isEmpty else { continue }
            found.append(file)
        }
        return found
    }

    private static func covers(_ allowed: String, _ file: String) -> Bool {
        let parts = allowed.split(separator: "/").filter { $0 != "." }
        // An agent's own settings can name programs to run, so a folder around them isn't
        // enough: they have to be agreed to by name.
        func isSettings(_ part: Substring) -> Bool { part.lowercased() == ".claude" }
        if file.split(separator: "/").contains(where: isSettings), !parts.contains(where: isSettings) { return false }
        // "." is the whole project.
        return file.split(separator: "/").starts(with: parts)
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func line(_ text: String?, _ limit: Int) -> String {
        String(CheckOutput.clean(text ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ").prefix(limit))
    }
}
#endif
