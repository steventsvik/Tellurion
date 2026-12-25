#if os(macOS)
import Foundation

/// Something in your sessions worth learning from, found without a model: a thing that was
/// said, or a habit that shows across sessions.
struct DreamMoment: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        /// You put an agent right, or told it how you want things.
        case correction
        /// You asked for much the same thing in several sessions.
        case repeated
        /// The same command kept failing.
        case failing
        /// Agents finished and waited for you.
        case waiting
        /// You allowed the same thing by hand each time.
        case approving
        /// You ask for the same things in the same order.
        case routine
        /// You stopped agents, or had their work put back.
        case redoing
        /// Long sessions need more correcting than short ones.
        case long
        /// Sessions that wrote a lot and changed nothing.
        case heavy

        var title: String {
            switch self {
            case .correction: return "You corrected an agent"
            case .repeated: return "You asked for this again"
            case .failing: return "This kept failing"
            case .waiting: return "Agents waited for you"
            case .approving: return "You allowed this every time"
            case .routine: return "You ask for these in this order"
            case .redoing: return "Work was stopped or put back"
            case .long: return "Long sessions go wrong more"
            case .heavy: return "A lot written, nothing changed"
            }
        }

        var symbol: String {
            switch self {
            case .correction: return "arrow.uturn.left"
            case .repeated: return "repeat"
            case .failing: return "xmark.octagon"
            case .waiting: return "hourglass"
            case .approving: return "checkmark.shield"
            case .routine: return "list.number"
            case .redoing: return "hand.raised"
            case .long: return "text.line.last.and.arrowtriangle.forward"
            case .heavy: return "scalemass"
            }
        }

        /// How you work, more than what an agent did.
        var isHabit: Bool { ![.correction, .repeated, .failing].contains(self) }
        /// Its text is a command, not words.
        var isCommand: Bool { self == .failing || self == .approving }
    }

    var id: String
    var kind: Kind
    /// Your words, the command, or what the habit is. Cleaned of what looks like a credential.
    var text: String
    /// The end of what the agent had said just before.
    var before: String?
    var times = 1
    var date: Date
    /// The projects it was seen in, by name.
    var projects: [String] = []
    var examples: [String] = []
    /// What tells it from others of its kind, to count it again later.
    var key = ""
}

/// Where a dream looks: one project, or all of them.
enum DreamScope {
    static let everywhere = "everywhere"

    static func name(_ root: String) -> String { root == everywhere ? "All projects" : (root as NSString).lastPathComponent }

    /// The project a session's folder belongs to; an agent's own copy of one counts as it.
    static func project(of folder: String) -> String {
        let folder = folder.range(of: "/.claude/worktrees/").map { String(folder[..<$0.lowerBound]) } ?? folder
        return LocalhostProject(folder: folder).root
    }

    static func holds(_ folder: String, _ root: String) -> Bool {
        if root == everywhere { return !["/private/", "/tmp/", "/var/"].contains { (folder + "/").hasPrefix($0) } }
        let folder = ConflictPaths.real(folder) ?? folder, root = ConflictPaths.real(root) ?? root
        return folder == root || folder.hasPrefix(root + "/")
    }

    static func sessions(_ all: [DreamWork], in root: String) -> [DreamWork] {
        var known: [String: Bool] = [:]
        return all.filter { work in
            if let answer = known[work.folder] { return answer }
            let answer = !work.folder.isEmpty && holds(work.folder, root)
            known[work.folder] = answer
            return answer
        }
    }
}

/// Finds what is worth learning from in sessions that were read. Call it off the main thread.
enum DreamMoments {
    static let most = 40
    /// How far back a habit is looked for, and what "lately" means on the page.
    static let lately: TimeInterval = 14 * 86_400
    /// A gap this long is one you'd notice.
    static let longWait: TimeInterval = 300

    /// Everything found: habits and what repeats, then your corrections since `since`. One
    /// from after `now` waits for the next dream, which would otherwise find it again.
    static func find(_ works: [DreamWork], since: Date = .distantPast, now: Date = Date()) -> [DreamMoment] {
        let asks = asks(works)
        var found = habits(works, asks, now: now) + failing(works) + repeated(asks)
        for (work, said) in corrections(works).filter({ $0.1.date > since && $0.1.date <= now }).sorted(by: { $0.1.date > $1.1.date }) {
            found.append(DreamMoment(id: "", kind: .correction, text: said.text, before: said.before, date: said.date, projects: [name(work)], key: said.text))
        }
        return found
    }

    /// The ones a model is shown, each with a short name.
    static func numbered(_ moments: [DreamMoment]) -> [DreamMoment] {
        moments.prefix(most).enumerated().map { index, moment in
            var moment = moment
            moment.id = "m\(index + 1)"
            return moment
        }
    }

    private static func name(_ work: DreamWork) -> String { (DreamScope.project(of: work.folder) as NSString).lastPathComponent }

    private static func names(_ works: [DreamWork]) -> [String] {
        var seen = Set<String>()
        return works.map(name).filter { seen.insert($0).inserted }
    }

    static func corrections(_ works: [DreamWork]) -> [(DreamWork, DreamWork.Said)] {
        works.flatMap { work in work.prompts.filter(isCorrection).map { (work, $0) } }
    }

    static func isCorrection(_ said: DreamWork.Said) -> Bool { said.corrects ?? DreamWords.isCorrection(said.text, answering: said.before != nil) }

    // MARK: What repeats

    private typealias Seen = (work: DreamWork, said: DreamWork.Said)

    /// Items under the same key, most often first.
    private static func grouped(_ works: [DreamWork], _ items: KeyPath<DreamWork, [DreamWork.Said]>, after: Date = .distantPast) -> [(key: String, seen: [Seen])] {
        var groups: [String: [Seen]] = [:]
        for work in works { for said in work[keyPath: items] where said.date > after { groups[said.key ?? said.text, default: []].append((work, said)) } }
        return groups.map { (key: $0.key, seen: $0.value.sorted { $0.said.date > $1.said.date }) }
            .sorted { $0.seen.count != $1.seen.count ? $0.seen.count > $1.seen.count : $0.key < $1.key }
    }

    private static func moment(_ kind: DreamMoment.Kind, _ text: String, _ seen: [Seen], times: Int? = nil, key: String, examples: [String] = []) -> DreamMoment {
        DreamMoment(id: "", kind: kind, text: text, times: times ?? seen.count, date: seen.map(\.said.date).max() ?? .distantPast,
                    projects: names(seen.map(\.work)), examples: examples, key: key)
    }

    private static func failing(_ works: [DreamWork]) -> [DreamMoment] {
        grouped(works, \.failures).filter { $0.seen.count >= 3 }.prefix(8).map { moment(.failing, $0.seen[0].said.text, $0.seen, key: $0.key) }
    }

    private static func repeated(_ asks: [[Seen]]) -> [DreamMoment] {
        asks.filter { group in
            // The very same long text each time was sent by a schedule, not typed.
            Set(group.map(\.work.session)).count >= 3 && !(group[0].said.text.count > 200 && Set(group.map(\.said.text)).count == 1)
        }
        .sorted { $0.count > $1.count }.prefix(8)
        .map { moment(.repeated, $0[0].said.text, $0, key: $0[0].said.text, examples: Array($0.dropFirst().prefix(3).map(\.said.text))) }
    }

    /// Your requests in groups that ask for much the same, the newest of each first.
    private static func asks(_ works: [DreamWork]) -> [[Seen]] {
        let all = works.flatMap { work in work.prompts.filter { !isCorrection($0) }.map { (work: work, said: $0) } }
        let newest = Array(all.sorted { $0.said.date > $1.said.date }.prefix(1500))
        return grouped(newest.map(\.said.text)).map { $0.map { newest[$0] } }
    }

    /// The texts by index, each with the first group whose first text is `alike`. Groups are
    /// found by the terms they share, so a text isn't compared with those it has nothing in
    /// common with, which is nearly all of them.
    static func grouped(_ texts: [String]) -> [[Int]] {
        var groups: [(size: Int, members: [Int])] = []
        var holding: [String: [Int]] = [:]
        // How many terms the text at hand shares with each group.
        var shared: [Int] = []
        for (number, text) in texts.enumerated() {
            let terms = self.terms(text)
            guard terms.count >= 4 else { continue }
            var touched: [Int] = []
            for term in terms {
                for group in holding[term] ?? [] {
                    if shared[group] == 0 { touched.append(group) }
                    shared[group] += 1
                }
            }
            if let group = touched.filter({ alike(shared: shared[$0], groups[$0].size, terms.count) }).min() {
                groups[group].members.append(number)
            } else {
                for term in terms { holding[term, default: []].append(groups.count) }
                groups.append((terms.count, [number]))
                shared.append(0)
            }
            for group in touched { shared[group] = 0 }
        }
        return groups.map(\.members)
    }

    static func terms(_ text: String) -> Set<String> { Set(SkillAdvisor.terms(text).map(\.term)) }

    static func alike(_ a: Set<String>, _ b: Set<String>) -> Bool {
        let (few, many) = a.count < b.count ? (a, b) : (b, a)
        // Too different in size to be alike, whatever they share.
        guard alike(shared: few.count, few.count, many.count) else { return false }
        return alike(shared: few.reduce(0) { $0 + (many.contains($1) ? 1 : 0) }, few.count, many.count)
    }

    private static func alike(shared: Int, _ a: Int, _ b: Int) -> Bool { min(a, b) >= 4 && Double(shared) / Double(a + b - shared) >= 0.6 }

    // MARK: Habits

    private static func habits(_ works: [DreamWork], _ asks: [[Seen]], now: Date) -> [DreamMoment] {
        let after = now.addingTimeInterval(-lately)
        let works = works.filter { $0.last > after }
        return [waiting(works, after), redoing(works, after), long(works), heavy(works)].compactMap { $0 } + approving(works, after) + routines(works, asks)
    }

    private static func waiting(_ works: [DreamWork], _ after: Date) -> DreamMoment? {
        let waits = works.flatMap(\.waits).filter { $0.date > after }
        let long = waits.filter { $0.seconds >= longWait }
        let total = waits.reduce(0) { $0 + $1.seconds }
        guard long.count >= 8, total >= 3600 else { return nil }
        let text = "Agents had finished and waited over five minutes for your next message \(long.count) times in two weeks. All waits together: \(DreamReport.time(total))."
        return DreamMoment(id: "", kind: .waiting, text: text, times: long.count, date: waits.map(\.date).max() ?? after,
                           projects: names(works.filter { !$0.waits.isEmpty }), examples: pattern(long, works, after), key: "waiting")
    }

    /// When and where the long waits are, as far as they lean one way.
    private static func pattern(_ long: [DreamWork.Wait], _ works: [DreamWork], _ after: Date, calendar: Calendar = .current) -> [String] {
        let sorted = long.map(\.seconds).sorted()
        var found = ["Half of these took more than \(DreamReport.time(sorted[sorted.count / 2]))"]
        let parts = Dictionary(grouping: long) { calendar.component(.hour, from: $0.date) / 6 }
        if let part = parts.max(by: { $0.value.count < $1.value.count }), part.value.count * 2 >= long.count {
            found.append("\(DreamReport.percent(Double(part.value.count) / Double(long.count))) began \(["at night", "in the morning", "in the afternoon", "in the evening"][min(part.key, 3)])")
        }
        let places = Dictionary(grouping: works, by: name).mapValues { $0.reduce(0) { $0 + $1.waits.filter { $0.date > after && $0.seconds >= longWait }.count } }
        if places.count > 1, let place = places.max(by: { $0.value < $1.value }), place.value * 2 >= long.count {
            found.append("\(DreamReport.percent(Double(place.value) / Double(long.count))) were in \(place.key)")
        }
        return found
    }

    private static func redoing(_ works: [DreamWork], _ after: Date) -> DreamMoment? {
        let seen = works.flatMap { work in work.undone.filter { $0.date > after }.map { (work: work, said: $0) } }.sorted { $0.said.date > $1.said.date }
        guard seen.count >= 3 else { return nil }
        // What the agent had been saying tells more than that it was stopped.
        let examples = seen.compactMap { $0.said.key == "stopped" ? $0.said.before.map { "Stopped after: \($0)" } : $0.said.text }
        return moment(.redoing, "You stopped an agent, or had its work put back, \(seen.count) times in two weeks.", seen, key: "redoing", examples: Array(examples.prefix(4)))
    }

    private static let early = 10, late = 20

    private static func long(_ works: [DreamWork]) -> DreamMoment? {
        let first = works.flatMap { $0.prompts.prefix(early) }, last = works.flatMap { work in work.prompts.dropFirst(late).map { (work: work, said: $0) } }
        guard first.count >= 30, last.count >= 20 else { return nil }
        let wrong = last.filter { isCorrection($0.said) }
        let start = Double(first.filter(isCorrection).count) / Double(first.count), end = Double(wrong.count) / Double(last.count)
        guard end >= 0.08, end >= start * 2 else { return nil }
        let text = "\(DreamReport.percent(start)) of your first \(early) messages in a session are corrections, and \(DreamReport.percent(end)) after the \(late)th."
        return moment(.long, text, wrong, key: "long", examples: Array(wrong.prefix(4).map(\.said.text)))
    }

    private static func heavy(_ works: [DreamWork]) -> DreamMoment? {
        let sizes = works.map(\.output).filter { $0 > 0 }.sorted()
        guard sizes.count >= 6 else { return nil }
        let much = max(FileNumber.count(sizes[sizes.count / 2]) * 3, 60_000)
        let found = works.filter { $0.output >= much && $0.changes == 0 }
        guard found.count >= 2 else { return nil }
        let total = found.reduce(0) { FileNumber.sum($0, $1.output) }
        let text = "\(found.count) sessions in two weeks wrote \(total.formatted(.number.notation(.compactName))) tokens together and changed no file."
        return moment(.heavy, text, found.compactMap { work in work.prompts.first.map { (work, $0) } }, key: "heavy",
                      examples: Array(found.compactMap(\.prompts.first?.text).prefix(4)))
    }

    /// What you allowed each time you were asked. Removing files or acting as root stays a
    /// question however often you say yes.
    private static func approving(_ works: [DreamWork], _ after: Date) -> [DreamMoment] {
        let refused = Set(works.flatMap(\.refusals).compactMap(\.key))
        return grouped(works, \.approvals, after: after)
            .filter { group in group.seen.count >= 5 && !refused.contains(group.key) && !["rm", "sudo"].contains { group.key == $0 || group.key.hasPrefix($0 + " ") } }
            .prefix(4).map { moment(.approving, $0.key, $0.seen, key: $0.key) }
    }

    /// Two or three requests that follow each other in several sessions.
    private static func routines(_ works: [DreamWork], _ asks: [[Seen]]) -> [DreamMoment] {
        var labels: [String: String] = [:]
        for group in asks { for item in group { labels[item.said.text] = group[0].said.text } }
        var chains: [[String]: [Seen]] = [:]
        for work in works {
            let steps = work.prompts.compactMap { said -> (label: String, said: DreamWork.Said)? in
                if let label = labels[said.text] { return (label, said) }
                let short = said.text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
                // "yes" and "go on" follow anything.
                return short.count >= 10 && short.contains(" ") && !isCorrection(said) ? (short, said) : nil
            }
            var seen = Set<[String]>()
            for size in 2...3 where steps.count >= size {
                for start in 0...(steps.count - size) {
                    let chain = steps[start..<(start + size)]
                    let names = chain.map(\.label)
                    guard Set(names).count == size, seen.insert(names).inserted, let first = chain.first else { continue }
                    chains[names, default: []].append((work, first.said))
                }
            }
        }
        let often = chains.filter { $0.value.count >= 3 }.sorted {
            $0.key.count * $0.value.count != $1.key.count * $1.value.count ? $0.key.count * $0.value.count > $1.key.count * $1.value.count : $0.key.lexicographicallyPrecedes($1.key)
        }
        var used = Set<String>(), found: [DreamMoment] = []
        for (names, seen) in often where found.count < 3 && used.isDisjoint(with: names) {
            used.formUnion(names)
            let text = names.map { "“\($0.count > 90 ? $0.prefix(89) + "…" : $0)”" }.joined(separator: ", then ")
            found.append(moment(.routine, text, seen, key: names.joined(separator: "\n")))
        }
        return found
    }

    // MARK: Counting again

    /// Whether `count` can find it again. What you meant by a correction takes a model.
    static func isCountable(_ kind: DreamMoment.Kind) -> Bool { kind != .correction }

    /// How often `moment` happened after `start` and until `end`.
    static func count(_ moment: DreamMoment, in works: [DreamWork], after start: Date, until end: Date = .distantFuture) -> Int {
        func inside(_ date: Date) -> Bool { date > start && date <= end }
        func hits(_ items: KeyPath<DreamWork, [DreamWork.Said]>) -> Int {
            works.reduce(0) { $0 + $1[keyPath: items].filter { inside($0.date) && ($0.key ?? $0.text) == moment.key }.count }
        }
        switch moment.kind {
        case .correction: return 0
        case .failing: return hits(\.failures)
        case .approving: return hits(\.approvals)
        case .waiting: return works.reduce(0) { $0 + $1.waits.filter { inside($0.date) && $0.seconds >= longWait }.count }
        case .redoing: return works.reduce(0) { $0 + $1.undone.filter { inside($0.date) }.count }
        case .long: return works.reduce(0) { $0 + $1.prompts.dropFirst(late).filter { inside($0.date) && isCorrection($0) }.count }
        case .heavy: return works.filter { inside($0.last) && $0.output >= 60_000 && $0.changes == 0 }.count
        case .repeated, .routine:
            // A routine starts with its first request.
            let first = moment.key.components(separatedBy: "\n")[0], wanted = terms(first)
            return works.reduce(0) { $0 + $1.prompts.filter { inside($0.date) && ($0.text.lowercased() == first.lowercased() || alike(terms($0.text), wanted)) }.count }
        }
    }

    static func sessions(_ works: [DreamWork], after start: Date, until end: Date = .distantFuture) -> Int {
        works.filter { work in work.prompts.contains { $0.date > start && $0.date <= end } }.count
    }
}

/// How you worked lately, in numbers. No model, and nothing leaves this Mac.
struct DreamReport: Equatable {
    struct Stat: Equatable, Identifiable {
        enum Kind: String { case waiting, corrected, allowed, undone }

        var kind: Kind
        var now: Double
        /// The two weeks before, when there were sessions enough to compare with.
        var before: Double?
        var id: Kind { kind }

        var title: String {
            switch kind {
            case .waiting: return "Agents waited for you"
            case .corrected: return "Messages that were corrections"
            case .allowed: return "Things you allowed by hand"
            case .undone: return "Times work was stopped or undone"
            }
        }

        func text(_ value: Double) -> String {
            switch kind {
            case .waiting: return DreamReport.time(value)
            case .corrected: return DreamReport.percent(value)
            case .allowed, .undone: return "\(Int(value))"
            }
        }

        /// Up or down by a tenth or more counts as a change; every one of these is better low.
        var isBetter: Bool? {
            guard let before, before > 0 || now > 0 else { return nil }
            if abs(now - before) < max(before, now) * 0.1 { return nil }
            return now < before
        }
    }

    var sessions = 0
    var stats: [Stat] = []
    /// Moments a day for four weeks, today last.
    var days: [Int] = []
    /// What repeats, besides the waits, which have their number.
    var habits: [DreamMoment] = []
    /// The projects with sessions in these four weeks, the busiest first.
    var projects: [String] = []

    /// `found` is what `DreamMoments.find` gave for the same sessions, when it was asked already.
    static func make(_ all: [DreamWork], root: String, now: Date = Date(), calendar: Calendar = .current, found: [DreamMoment]? = nil) -> DreamReport {
        let works = DreamScope.sessions(all, in: root)
        let middle = now.addingTimeInterval(-DreamMoments.lately), start = middle.addingTimeInterval(-DreamMoments.lately)
        var report = DreamReport(sessions: DreamMoments.sessions(works, after: middle, until: now))
        let compares = DreamMoments.sessions(works, after: start, until: middle) >= 3
        func value(_ kind: Stat.Kind, _ from: Date, _ to: Date) -> Double {
            func inside(_ date: Date) -> Bool { date > from && date <= to }
            switch kind {
            case .waiting: return works.flatMap(\.waits).filter { inside($0.date) }.reduce(0) { $0 + $1.seconds }
            case .allowed: return Double(works.flatMap(\.approvals).filter { inside($0.date) }.count)
            case .undone: return Double(works.flatMap(\.undone).filter { inside($0.date) }.count)
            case .corrected:
                let prompts = works.flatMap(\.prompts).filter { inside($0.date) }
                return prompts.isEmpty ? 0 : Double(prompts.filter(DreamMoments.isCorrection).count) / Double(prompts.count)
            }
        }
        report.stats = [.waiting, .corrected, .allowed, .undone].map { Stat(kind: $0, now: value($0, middle, now), before: compares ? value($0, start, middle) : nil) }
        let today = calendar.startOfDay(for: now)
        report.days = Array(repeating: 0, count: Int(DreamLibrary.days))
        let dates = DreamMoments.corrections(works).map(\.1.date) + works.flatMap { $0.failures.map(\.date) + $0.undone.map(\.date) }
        for date in dates {
            let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? -1
            if report.days.indices.contains(ago) { report.days[report.days.count - 1 - ago] += 1 }
        }
        report.habits = (found ?? DreamMoments.find(works, since: now, now: now)).filter { $0.kind != .correction && $0.kind != .waiting }
        var busy: [String: Int] = [:]
        for work in DreamScope.sessions(all, in: DreamScope.everywhere) { busy[DreamScope.project(of: work.folder), default: 0] += 1 }
        report.projects = busy.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        return report
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    static func time(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        if hours < 10 { return rest > 0 ? "\(hours) h \(rest) min" : "\(hours) h" }
        return "\(Int((Double(minutes) / 60).rounded())) h"
    }
}
#endif
