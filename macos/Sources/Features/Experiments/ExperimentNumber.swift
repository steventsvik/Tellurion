#if os(macOS)
import Foundation

/// A number measured a few times: what's typical, and how much it moves by itself.
struct ExperimentNumber: Codable, Equatable {
    var samples: [Double]

    /// Nil without a sample, or with one that isn't a number.
    init?(_ samples: [Double]) {
        guard !samples.isEmpty, samples.allSatisfy(\.isFinite) else { return nil }
        self.samples = samples
    }

    /// Read back the same way it's made: a file with no samples in it isn't a number.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let number = Self(try values.decode([Double].self, forKey: .samples)) else {
            throw DecodingError.dataCorruptedError(forKey: .samples, in: values, debugDescription: "No usable samples")
        }
        self = number
    }

    /// The middle one, which a single slow run doesn't move.
    var typical: Double {
        let sorted = samples.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Half the distance between the highest and the lowest.
    var wobble: Double { ((samples.max() ?? 0) - (samples.min() ?? 0)) / 2 }

    /// Whether it holds still enough to tell attempts apart: within a tenth either way.
    var isSteady: Bool { wobble == 0 || wobble <= abs(typical) * 0.1 }

    /// Beyond this it's no measurement, and arithmetic on it would run out of range.
    private static let mostValue = 1e18

    /// The number on the last line a command printed, such as `412`, `412.5 ms` or
    /// `total: 1,204 KB`. Nil when the line has none or more than one: guessing which was meant
    /// would send the whole experiment after the wrong thing.
    static func read(_ output: String) -> Double? {
        guard let line = CheckOutput.clean(output).split(whereSeparator: \.isNewline)
            .last(where: { !$0.allSatisfy(\.isWhitespace) }), line.count <= 1000 else { return nil }
        // The end of `1_000`, `0x1F` and `1.204,5` isn't left off: those aren't read at all.
        let pattern = #"(?<![\w.,])[-+]?(?:\d{1,3}(?:,\d{3})+|\d+)?(?:\.\d+)?(?:[eE][-+]?\d+)?(?![\d.,]*\d|_\d|[xX][\da-fA-F])"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let text = String(line)
        let found = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
            .filter { $0.contains(where: \.isNumber) }
        guard found.count == 1, let value = Double(found[0].replacingOccurrences(of: ",", with: "")), abs(value) <= mostValue else { return nil }
        return value
    }

    /// Whether this beats `best` by more than either moves by itself.
    func beats(_ best: ExperimentNumber, _ better: ExperimentPlan.Better) -> Bool {
        let gain = better == .lower ? best.typical - typical : typical - best.typical
        return gain > 0 && gain > max(wobble, best.wobble)
    }

    /// How far this is from `start`, as a share of it: -0.2 is a fifth lower.
    func change(from start: ExperimentNumber) -> Double? {
        start.typical == 0 ? nil : (typical - start.typical) / abs(start.typical)
    }
}

/// One try at the number, and what became of it.
struct ExperimentAttempt: Codable, Equatable, Identifiable {
    enum Outcome: String, Codable { case kept, dropped, failed }

    var id: Int
    var outcome: Outcome
    /// What the agent says it tried, in a line or two.
    var idea: String
    /// Why it was kept, dropped or failed.
    var reason: String
    var number: ExperimentNumber?
    var files: [String] = []
    var commit: String?
    var dollars: Double?
    var seconds: Double

    /// The verdict on an attempt whose agent finished, from facts alone: no model is asked.
    static func judge(_ plan: ExperimentPlan, changed: [String], brokenGuard: String?, number: ExperimentNumber?,
                      best: ExperimentNumber) -> (outcome: Outcome, reason: String) {
        if changed.isEmpty { return (.dropped, "It changed nothing.") }
        let outside = plan.offLimits(changed)
        if let first = outside.first {
            return (.dropped, "It changed \(first)\(outside.count > 1 ? " and \(outside.count - 1) more" : ""), which wasn't agreed to.")
        }
        if let brokenGuard { return (.dropped, "\(brokenGuard) didn't hold.") }
        guard let number else { return (.failed, "The number couldn't be measured.") }
        if number.beats(best, plan.better) { return (.kept, "Better than the best so far.") }
        let worse = plan.better == .lower ? number.typical > best.typical : number.typical < best.typical
        return (.dropped, worse ? "Worse than the best so far." : "Too close to the best so far to tell apart.")
    }
}

/// What has been used, against what was agreed. Looked at before each attempt.
struct ExperimentSpend: Codable, Equatable {
    var attempts = 0
    var seconds = 0.0
    var dollars = 0.0

    /// Whole minutes, to show.
    var minutes: Int { seconds.isFinite ? Int(min(max(seconds / 60, 0), 1_000_000)) : 0 }

    /// Why no further attempt may start; nil when one may.
    func reached(_ plan: ExperimentPlan) -> String? {
        if attempts >= plan.attempts { return plan.attempts == 1 ? "The one attempt is used." : "All \(plan.attempts) attempts are used." }
        if seconds >= Double(plan.minutes) * 60 { return "The time is used up." }
        if let limit = plan.dollars, dollars > limit - 0.01 { return "The spending limit is reached." }
        return nil
    }
}
#endif
