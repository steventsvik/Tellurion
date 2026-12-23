#if os(macOS)
import Foundation

/// One command an orchestrator worked on, from the moment it was given to how it ended: what
/// was said and done on each turn, how long each took and what it cost.
///
/// It's kept on disk as it happens (see `OrchestratorJournal`), so quitting the app, an
/// update or a crash doesn't lose it: the orchestrator comes back with its log, knows it was
/// cut short, and can carry on.
struct OrchestratorRun: Identifiable, Equatable {
    /// What's known when a run starts.
    struct Header: Codable, Equatable {
        var id: UUID
        var goal: String
        /// The project's root (older runs may hold a board's name).
        var project: String
        var engine: String?
        var model: String?
        var started: Date
    }

    /// A line of its log.
    struct Entry: Codable, Equatable, Identifiable {
        var id = UUID()
        var at: Date
        /// The turn it belongs to; 0 before the first.
        var turn: Int
        /// "user", "say", "action", "event" or "error".
        var kind: String
        var text: String
        var images = 0

        private enum CodingKeys: String, CodingKey { case at, turn, kind, text, images }

        init(at: Date, turn: Int, kind: String, text: String, images: Int = 0) {
            self.at = at
            self.turn = turn
            self.kind = kind
            self.text = text
            self.images = images
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            at = try container.decode(Date.self, forKey: .at)
            turn = try container.decodeIfPresent(Int.self, forKey: .turn) ?? 0
            kind = try container.decode(String.self, forKey: .kind)
            text = try container.decode(String.self, forKey: .text)
            images = try container.decodeIfPresent(Int.self, forKey: .images) ?? 0
        }
    }

    /// One turn of the lead agent's thinking.
    struct Turn: Codable, Equatable, Identifiable {
        var turn: Int
        var started: Date
        /// How long the lead agent took to answer.
        var seconds: Double
        /// What the answer cost at API prices; nil when that isn't known (a model with no
        /// price, or an engine that didn't say what it used).
        var dollars: Double?
        var tokensIn = 0
        var tokensOut = 0
        /// The lead agent's own session, to carry on from.
        var session: String?

        var id: Int { turn }

        init(turn: Int, started: Date, seconds: Double, dollars: Double? = nil, tokensIn: Int = 0, tokensOut: Int = 0, session: String? = nil) {
            self.turn = turn
            self.started = started
            self.seconds = seconds
            self.dollars = dollars
            self.tokensIn = tokensIn
            self.tokensOut = tokensOut
            self.session = session
        }

        /// Read leniently: a line from an older version, or one that left something out, is
        /// still a turn.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            turn = try container.decode(Int.self, forKey: .turn)
            started = try container.decodeIfPresent(Date.self, forKey: .started) ?? Date(timeIntervalSince1970: 0)
            seconds = try container.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
            dollars = try container.decodeIfPresent(Double.self, forKey: .dollars)
            tokensIn = try container.decodeIfPresent(Int.self, forKey: .tokensIn) ?? 0
            tokensOut = try container.decodeIfPresent(Int.self, forKey: .tokensOut) ?? 0
            session = try container.decodeIfPresent(String.self, forKey: .session)
        }
    }

    /// What one wired agent's own session used on the work a turn handed out.
    struct Spend: Codable, Equatable {
        var turn: Int
        /// The agent's name on its tab.
        var name: String
        var tokens: Int
        /// At API prices; nil when its model has no price Tellurion knows.
        var dollars: Double?
    }

    /// How a run ended.
    enum Ending: String, Codable {
        /// You, a turn limit or paused agents stopped it.
        case stopped
        case done
    }

    var header: Header
    var entries: [Entry] = []
    var turns: [Turn] = []
    /// What the wired agents used, an entry per agent and turn.
    var spends: [Spend] = []
    /// The plan you approved, if the run began with one.
    var plan: [OrchestratorPlan.Step]?
    /// A plan the lead agent made that hasn't been answered.
    var proposed: [OrchestratorPlan.Step]?
    /// Nil while it's going, and for one that was cut short (the app quit under it).
    var ending: Ending?
    var ended: Date?

    var id: UUID { header.id }

    /// The lead agent's session as of its last turn.
    var session: String? { turns.last(where: { $0.session != nil })?.session }
    var turn: Int { max(turns.map(\.turn).max() ?? 0, entries.map(\.turn).max() ?? 0) }
    /// It was going when the app stopped: nothing says how it ended.
    var wasCutShort: Bool { ending == nil }

    /// What the lead agent's own thinking cost; nil when no turn's cost is known.
    var dollars: Double? {
        let known = turns.compactMap(\.dollars)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    /// What the wired agents' own sessions cost; nil when none of it is known.
    var agentDollars: Double? {
        let known = spends.compactMap(\.dollars)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    /// Whether some of what the agents used isn't in `agentDollars`.
    var hasUnpricedSpend: Bool { spends.contains { $0.dollars == nil } }

    /// "$1.20", or "$1.20+" when some of it has no price; nil when none of it is known.
    var agentCostLine: String? {
        guard let agentDollars else { return nil }
        return OrchestratorRun.money(agentDollars) + (hasUnpricedSpend ? "+" : "")
    }

    /// Adds what an agent used on a turn to what's already down for it there.
    mutating func add(_ spend: Spend) {
        guard let index = spends.firstIndex(where: { $0.turn == spend.turn && $0.name == spend.name }) else {
            spends.append(spend)
            return
        }
        spends[index].tokens += spend.tokens
        // One part without a price leaves the whole without one.
        spends[index].dollars = spends[index].dollars.flatMap { had in spend.dollars.map { had + $0 } }
    }

    /// Whether some turns' cost isn't in `dollars`.
    var hasUnpricedTurns: Bool { turns.contains { $0.dollars == nil } }
    var thinking: Double { turns.reduce(0) { $0 + $1.seconds } }

    /// From the first thing in it to the last.
    var span: Double {
        let last = ended ?? entries.last?.at ?? header.started
        return max(last.timeIntervalSince(header.started), 0)
    }

    /// The entries of one turn, in order.
    func entries(of turn: Int) -> [Entry] { entries.filter { $0.turn == turn } }

    /// "$0.42", "$0.42+" when some turns aren't priced, or nil when none are.
    var costLine: String? {
        guard let dollars else { return nil }
        return OrchestratorRun.money(dollars) + (hasUnpricedTurns ? "+" : "")
    }

    static func money(_ dollars: Double) -> String {
        if dollars > 0, dollars < 0.01 { return "<$0.01" }
        return String(format: dollars >= 100 ? "$%.0f" : "$%.2f", dollars)
    }

    /// "45s", "3m 20s", "1h 05m".
    static func time(_ seconds: Double) -> String {
        let whole = Int(max(seconds, 0).rounded())
        if whole < 60 { return "\(whole)s" }
        if whole < 3600 { return "\(whole / 60)m \(String(format: "%02d", whole % 60))s" }
        return "\(whole / 3600)h \(String(format: "%02d", whole % 3600 / 60))m"
    }
}

/// A run's file: one JSON object a line, added to and never rewritten, so a crash part-way
/// through a write loses at most the line being written.
///
/// The file is plain text any program running as you can write, so everything read from it
/// is cut to size, and nothing in it is ever run or used as a path.
final class OrchestratorJournal {
    /// One line of the file.
    private struct Line: Codable {
        var run: OrchestratorRun.Header?
        var entry: OrchestratorRun.Entry?
        var turn: OrchestratorRun.Turn?
        var spend: OrchestratorRun.Spend?
        var plan: OrchestratorPlan.Record?
        /// A run that had ended is being carried on.
        var reopened: Bool?
        var end: OrchestratorRun.Ending?
        var at: Date?
    }

    static var folder: URL { AgentTools.root.appendingPathComponent("orchestrator-runs", isDirectory: true) }
    /// The most runs kept, and for how long.
    static let mostRuns = 50
    static let keptFor: TimeInterval = 30 * 24 * 3600
    /// The most of one run that's read back: a long night's worth, not a file someone grew.
    static let largest = 8 * 1024 * 1024
    static let mostEntries = 4000
    /// The most agent-and-turn pairs read back.
    static let mostSpends = 20_000
    private static let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.orchestrator-journal", qos: .utility)
    private static let log = StoredFile.logger("Orchestrator")

    let id: UUID
    private let file: URL
    private let folder: URL

    static func file(for id: UUID, in folder: URL = OrchestratorJournal.folder) -> URL {
        folder.appendingPathComponent(id.uuidString + ".jsonl")
    }

    /// Starts a run's file with what's known at its start.
    init(_ header: OrchestratorRun.Header, in folder: URL = OrchestratorJournal.folder) {
        id = header.id
        self.folder = folder
        file = Self.file(for: header.id, in: folder)
        write(Line(run: header))
    }

    /// Carries on a run that's already on disk.
    init(continuing id: UUID, in folder: URL = OrchestratorJournal.folder) {
        self.id = id
        self.folder = folder
        file = Self.file(for: id, in: folder)
    }

    func add(_ entry: OrchestratorRun.Entry) { write(Line(entry: entry)) }
    func add(_ turn: OrchestratorRun.Turn) { write(Line(turn: turn)) }
    func add(_ spend: OrchestratorRun.Spend) { write(Line(spend: spend)) }
    func add(_ plan: OrchestratorPlan.Record) { write(Line(plan: plan)) }
    func end(_ ending: OrchestratorRun.Ending, at: Date = Date()) { write(Line(end: ending, at: at)) }
    /// A run that had ended is going again: until it ends once more, it's one that can be cut short.
    func reopen() { write(Line(reopened: true)) }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private func write(_ line: Line) {
        guard var data = try? Self.encoder.encode(line) else { return }
        data.append(0x0A)
        let file = file, folder = folder
        Self.queue.async {
            let fm = FileManager.default
            if !fm.fileExists(atPath: file.path) {
                try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: file) else {
                Self.log.error("Couldn't add to an orchestrator's run at \(file.lastPathComponent, privacy: .public)")
                return
            }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    /// Waits for everything added so far to be on disk (tests, and before reading a run back).
    static func flush() { queue.sync {} }

    // MARK: Reading

    /// A run read back from its file; nil when there's no such run or its file doesn't
    /// start as one. Call off the main thread.
    static func load(_ id: UUID, in folder: URL = OrchestratorJournal.folder) -> OrchestratorRun? {
        flush()
        return read(file(for: id, in: folder), expecting: id)
    }

    static func read(_ file: URL, expecting id: UUID? = nil) -> OrchestratorRun? {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= largest, let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var run: OrchestratorRun?
        for raw in data.split(separator: 0x0A) {
            guard let line = try? decoder.decode(Line.self, from: raw) else { continue }
            if let header = line.run {
                guard run == nil, id == nil || header.id == id else { continue }
                var header = header
                header.goal = OrchestratorTeams.clip(header.goal, 4000)
                header.project = OrchestratorTeams.clip(header.project, 1024)
                header.engine = header.engine.flatMap { HeadlessAgent.Engine(rawValue: $0)?.rawValue }
                header.model = header.model.flatMap { OrchestratorControls.isModelName($0) ? $0 : nil }
                run = OrchestratorRun(header: header)
                continue
            }
            guard run != nil else { continue }
            if var entry = line.entry, (run?.entries.count ?? 0) < mostEntries,
               ["user", "say", "action", "event", "error"].contains(entry.kind) {
                entry.text = OrchestratorTeams.clip(entry.text, 8000)
                entry.turn = min(max(entry.turn, 0), 10_000)
                entry.images = min(max(entry.images, 0), 20)
                run?.entries.append(entry)
            }
            if var turn = line.turn, (run?.turns.count ?? 0) < 10_000 {
                turn.turn = min(max(turn.turn, 0), 10_000)
                turn.seconds = turn.seconds.isFinite ? min(max(turn.seconds, 0), 86_400) : 0
                turn.dollars = turn.dollars.flatMap { $0.isFinite && $0 >= 0 && $0 < 100_000 ? $0 : nil }
                turn.tokensIn = max(turn.tokensIn, 0)
                turn.tokensOut = max(turn.tokensOut, 0)
                // A session is handed to the CLI as an argument: only what one looks like.
                turn.session = turn.session.flatMap { isSession($0) ? $0 : nil }
                run?.turns.removeAll { $0.turn == turn.turn }
                run?.turns.append(turn)
            }
            // What agents used is added up after the fact: it doesn't reopen a run that ended.
            if var spend = line.spend, (run?.spends.count ?? 0) < mostSpends, spend.tokens > 0 {
                spend.turn = min(max(spend.turn, 0), 10_000)
                spend.name = OrchestratorTeams.clip(spend.name.replacingOccurrences(of: "\n", with: " "), 80)
                spend.tokens = min(spend.tokens, 1_000_000_000_000)
                spend.dollars = spend.dollars.flatMap { $0.isFinite && $0 >= 0 && $0 < 100_000 ? $0 : nil }
                run?.add(spend)
            }
            if let plan = line.plan {
                let steps = OrchestratorPlan.checked(plan.steps)
                if plan.approved, !steps.isEmpty {
                    run?.plan = steps
                    run?.proposed = nil
                } else {
                    run?.proposed = steps.isEmpty ? nil : steps
                }
            }
            // Only carrying it on reopens a run. What's noted after it ended (an agent that
            // finished later, a check that failed) is part of its log, and it stays ended.
            if let end = line.end {
                run?.ending = end
                run?.ended = line.at
            } else if line.reopened == true {
                run?.ending = nil
                run?.ended = nil
            }
        }
        return run
    }

    /// Whether `text` could be a CLI's session id: letters, digits and dashes, of a sane length.
    static func isSession(_ text: String) -> Bool {
        (8...128).contains(text.utf8.count)
            && text.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }
    }

    /// The runs on disk for a project, newest first, without their logs' text read into
    /// memory twice: each is read whole, so this is for a list someone opened. Call off the
    /// main thread.
    static func runs(project: String, in folder: URL = OrchestratorJournal.folder) -> [OrchestratorRun] {
        flush()
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "jsonl" }
        return files.compactMap { read($0) }.filter { $0.header.project == project }.sorted { $0.header.started > $1.header.started }
    }

    /// Removes runs older than a month and all but the newest fifty. Call off the main thread.
    static func prune(in folder: URL = OrchestratorJournal.folder, now: Date = Date()) {
        flush()
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])) ?? [])
            .filter { $0.pathExtension == "jsonl" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        for (index, entry) in files.enumerated() where index >= mostRuns || now.timeIntervalSince(entry.1) > keptFor {
            try? FileManager.default.removeItem(at: entry.0)
        }
    }
}
/// The words for a run that can be carried on.
enum OrchestratorResume {
    static func title(ending: OrchestratorBrain.Ending?, turn: Int) -> String {
        switch ending {
        case .interrupted: return turn > 0 ? "Cut short at turn \(turn)" : "Cut short before its first turn"
        default: return turn > 0 ? "Stopped at turn \(turn)" : "Stopped"
        }
    }

    static func note(turn: Int, limit: Int) -> String {
        if turn >= limit { return "It has used its \(limit) turns. Raise the limit to carry on, or send a new command." }
        return "Tellurion was closed while this was going, or it was stopped. Its agents may have finished since: it's told where each one is."
    }
}
/// A run laid out turn by turn: what was decided, who was sent what, what came back, how
/// long the lead agent took and what it cost.
enum OrchestratorTimeline {
    struct Row: Identifiable, Equatable {
        /// 0 is before the first turn: your command.
        let turn: Int
        /// What the lead agent said it would do.
        var said: [String] = []
        /// What it did: messages sent, agents started.
        var did: [String] = []
        /// What happened around it: agents finishing or asking, things going wrong.
        var heard: [String] = []
        var problems: [String] = []
        /// What you typed.
        var asked: [String] = []
        var seconds: Double?
        var dollars: Double?
        var at: Date?
        /// What each agent used on the work this turn handed out.
        var agents: [OrchestratorRun.Spend] = []

        var id: Int { turn }

        /// "Ada $0.42 · Bo 18k tokens", for the agents that used something on this turn.
        var agentCost: String? {
            guard !agents.isEmpty else { return nil }
            return agents.map { spend in
                "\(spend.name) " + (spend.dollars.map(OrchestratorRun.money) ?? "\(OrchestratorTimeline.count(spend.tokens)) tokens")
            }
            .joined(separator: " · ")
        }

        /// "12s · $0.02", "12s", or nothing for a turn with no record of its own.
        var cost: String? {
            guard let seconds else { return nil }
            return OrchestratorRun.time(seconds) + (dollars.map { " · " + OrchestratorRun.money($0) } ?? "")
        }
    }

    static func rows(_ run: OrchestratorRun) -> [Row] {
        var rows: [Int: Row] = [:]
        for entry in run.entries {
            var row = rows[entry.turn] ?? Row(turn: entry.turn)
            if row.at == nil { row.at = entry.at }
            switch entry.kind {
            case "user": row.asked.append(entry.text)
            case "say": row.said.append(entry.text)
            // Its reasoning is the conversation's; the timeline is what was asked, said and done.
            case "thought": break
            case "action": row.did.append(entry.text)
            case "error": row.problems.append(entry.text)
            default: row.heard.append(entry.text)
            }
            rows[entry.turn] = row
        }
        for turn in run.turns {
            var row = rows[turn.turn] ?? Row(turn: turn.turn)
            row.seconds = turn.seconds
            row.dollars = turn.dollars
            if row.at == nil { row.at = turn.started }
            rows[turn.turn] = row
        }
        for spend in run.spends {
            var row = rows[spend.turn] ?? Row(turn: spend.turn)
            row.agents.append(spend)
            rows[spend.turn] = row
        }
        return rows.values.sorted { $0.turn < $1.turn }
    }

    /// "950", "18k", "2.4M".
    static func count(_ tokens: Int) -> String {
        if tokens < 1000 { return "\(tokens)" }
        if tokens < 1_000_000 { return "\(Int((Double(tokens) / 1000).rounded()))k" }
        return String(format: "%.1fM", Double(tokens) / 1_000_000)
    }

    /// "4 turns · 38s thinking · $0.11", for the top of the timeline. Once the agents' own
    /// spend is known the two are told apart: "… · lead $0.11 · agents $1.20".
    static func summary(_ run: OrchestratorRun) -> String {
        let count = run.turns.count
        var parts = ["\(count) turn\(count == 1 ? "" : "s")"]
        if run.thinking >= 1 { parts.append(OrchestratorRun.time(run.thinking) + " thinking") }
        if let agents = run.agentCostLine {
            if let cost = run.costLine { parts.append("lead " + cost) }
            parts.append("agents " + agents)
        } else if let cost = run.costLine {
            parts.append(cost)
        }
        return parts.joined(separator: " · ")
    }

    /// How a run ended, in a word or two, for a list of them.
    static func outcome(_ run: OrchestratorRun) -> String {
        switch run.ending {
        case .done: return "Done"
        case .stopped: return "Stopped"
        case nil: return "Cut short"
        }
    }
}
#endif
