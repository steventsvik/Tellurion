#if os(macOS)
import Foundation

/// What one session says about how you work: your words, what you approved, how long the
/// agent waited for you. Read without a model, cleaned of what looks like a credential, and
/// small enough to keep, so four weeks of sessions are only read once.
struct DreamWork: Codable, Equatable {
    struct Said: Codable, Equatable {
        /// Cleaned, on one line and cut short.
        var text: String
        /// The end of what the agent had said just before.
        var before: String?
        var date: Date
        /// What makes it the same as another, when its text alone doesn't.
        var key: String?
        /// Whether it puts an agent right, worked out once when it's read.
        var corrects: Bool?
    }

    struct Wait: Codable, Equatable {
        /// When the agent had finished.
        var date: Date
        var seconds: TimeInterval
    }

    var session: String
    var agent: String
    var folder: String
    var last = Date.distantPast
    var prompts: [Said] = []
    /// Commands that ended in an error.
    var failures: [Said] = []
    /// What you were asked about and allowed by hand, and what you refused.
    var approvals: [Said] = []
    var refusals: [Said] = []
    /// Interruptions, and work that was put back.
    var undone: [Said] = []
    var waits: [Wait] = []
    /// How long the agent worked, from your message to its last word.
    var working: TimeInterval = 0
    var output = 0
    /// Files it edited, and commits.
    var changes = 0

    /// A longer gap means you were away, not that something waited for you.
    static let longestWait: TimeInterval = 2 * 3600
    static let shortestWait: TimeInterval = 5
}

/// Reads one transcript, a record at a time.
struct DreamReader {
    private(set) var work: DreamWork
    /// A program started it, so it says nothing about you.
    private(set) var automatic = false
    private var scrubber = ArtexFixScrubber()
    private var said: String?
    private var asked: Date?
    private var answered: Date?
    private var commands: [String: (name: String, text: String)] = [:]
    /// Who runs the session when it isn't you: an orchestrator writes to its agents in your place.
    private var manager: String?
    /// Codex writes a message in up to two forms; one is enough.
    private var codexItems = false

    init(agent: String, session: String) { work = DreamWork(session: session, agent: agent, folder: "") }

    /// Nil when a program ran the session, or there's nothing of yours in it.
    static func read(_ data: Data, agent: String, session: String) -> DreamWork? {
        var reader = DreamReader(agent: agent, session: session)
        for line in data.split(separator: UInt8(ascii: "\n")) where line.count < 2_000_000 {
            if agent == "codex", isUnused(line) { continue }
            autoreleasepool {
                guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
                if agent == "codex" { reader.takeCodex(entry) } else { reader.takeClaude(entry) }
            }
            if reader.automatic { return nil }
        }
        return reader.work.prompts.isEmpty ? nil : reader.work
    }

    /// Most of what Codex writes is what the model was sent and answered, which isn't looked at.
    /// It says so at the start of the line. In a value a quote would have a backslash before it.
    private static func isUnused(_ line: Data) -> Bool { line.prefix(120).range(of: unused) != nil }
    private static let unused = Data(#""type":"response_item""#.utf8)

    // MARK: What both have

    private mutating func cleaned(_ text: String, before: String? = nil, date: Date, key: String? = nil) -> DreamWork.Said? {
        let short = scrubber.short(text)
        guard !short.isEmpty else { return nil }
        return DreamWork.Said(text: short, before: before.map { ending($0) }, date: date, key: key)
    }

    /// The end of what an agent said, which is what you were answering. Credentials are taken
    /// out before it's cut: half of one no longer looks like one.
    private mutating func ending(_ text: String) -> String {
        var end = text.suffix(4000)
        if end.startIndex > text.startIndex { end = end.drop { !$0.isWhitespace } }
        return scrubber.short(String(scrubber.long(String(end)).text.suffix(240)))
    }

    private mutating func prompt(_ text: String, _ date: Date?) {
        guard let date else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[Request interrupted") {
            if let item = cleaned("You stopped the agent", before: said, date: date, key: "stopped") { work.undone.append(item) }
            answered = nil
            return
        }
        guard let text = Self.typed(text) else { return }
        if let name = DreamWords.manager(text) { manager = name }
        if let manager, DreamWords.manager(text) != nil || text.hasPrefix("From \(manager)") {
            (said, answered) = (nil, nil)
            return
        }
        // An orchestrator's agent waits for the orchestrator.
        if let answered, manager == nil {
            let gap = date.timeIntervalSince(answered)
            if (DreamWork.shortestWait...DreamWork.longestWait).contains(gap) { work.waits.append(.init(date: answered, seconds: gap)) }
        }
        close()
        if var item = cleaned(text, before: said, date: date) {
            item.corrects = DreamWords.isCorrection(item.text, answering: item.before != nil)
            work.prompts.append(item)
            if DreamWords.asksToUndo(text) { work.undone.append(item) }
        }
        work.last = max(work.last, date)
        (said, asked, answered) = (nil, date, nil)
    }

    private mutating func spoke(_ text: String?, _ date: Date?) {
        if let text, !text.isEmpty { said = text }
        if let date {
            answered = date
            work.last = max(work.last, date)
        }
    }

    /// Adds up the turn that just ended.
    private mutating func close() {
        if let asked, let answered, answered > asked { work.working += min(answered.timeIntervalSince(asked), DreamWork.longestWait) }
    }

    private mutating func ran(_ command: String, failed: Bool, _ date: Date?) {
        guard let date else { return }
        // Cleaned whole: what makes a command the same as another is kept and shown too.
        let command = failed ? scrubber.long(DreamWords.command(command)).text : DreamWords.command(command)
        if failed, let item = cleaned(command, date: date, key: DreamWords.key(command)) { work.failures.append(item) }
        guard !failed else { return }
        if DreamWords.putsBack(command), let item = cleaned(command, date: date, key: "put back") { work.undone.append(item) }
        if command.contains("git commit") { work.changes += 1 }
    }

    // MARK: Claude Code

    private mutating func takeClaude(_ entry: [String: Any]) {
        if (entry["entrypoint"] as? String)?.hasPrefix("sdk") == true { automatic = true }
        guard entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true else { return }
        if work.folder.isEmpty { work.folder = Self.folder(entry["cwd"]) }
        let message = entry["message"] as? [String: Any]
        guard let content = message?["content"] else { return }
        let date = (entry["timestamp"] as? String).flatMap(Self.date)
        let parts = content as? [[String: Any]] ?? []
        let text = content as? String ?? parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
        switch entry["type"] as? String {
        case "assistant":
            spoke(text, date)
            work.output = FileNumber.sum(work.output, FileNumber.count((message?["usage"] as? [String: Any])?["output_tokens"]))
            for part in parts where part["type"] as? String == "tool_use" {
                guard let id = part["id"] as? String, let name = part["name"] as? String else { continue }
                let input = part["input"] as? [String: Any]
                commands[id] = (name, input?["command"] as? String ?? "")
            }
        case "user":
            let results = parts.filter { $0["type"] as? String == "tool_result" }
            for part in results { result(part, entry, date) }
            let kind = (entry["origin"] as? [String: Any])?["kind"] as? String
            if results.isEmpty, kind == nil || kind == "human" { prompt(text, date) }
        default: break
        }
    }

    private mutating func result(_ part: [String: Any], _ entry: [String: Any], _ date: Date?) {
        guard let id = part["tool_use_id"] as? String, let tool = commands.removeValue(forKey: id) else { return }
        let failed = part["is_error"] as? Bool == true
        let decision = entry["permissionDecision"] as? [String: Any]
        let source = decision?["source"] as? String ?? ""
        let refused = entry["toolDenialKind"] as? String
        if let date, refused == "user-rejected" || source.hasPrefix("user") {
            let what = scrubber.long(tool.text.isEmpty ? tool.name : tool.text).text
            let key = DreamWords.permission(scrubber.short(tool.name), tool.text.isEmpty ? "" : what)
            if refused == "user-rejected", let item = cleaned(what, date: date, key: key) { work.refusals.append(item) }
            // Answering an agent's question isn't allowing it something.
            if refused == nil, source.hasPrefix("user"), !["AskUserQuestion", "ExitPlanMode", "EnterPlanMode"].contains(tool.name), decision?["decision"] as? String == "accept", let item = cleaned(what, date: date, key: key) {
                work.approvals.append(item)
            }
        }
        if !failed, ["Edit", "Write", "NotebookEdit", "MultiEdit"].contains(tool.name) { work.changes += 1 }
        guard !tool.text.isEmpty, refused == nil, !(failed && Self.declined(part["content"])) else { return }
        ran(tool.text, failed: failed, date)
    }

    /// Whether a tool's error is only that it wasn't allowed, which says nothing about the command.
    private static func declined(_ content: Any?) -> Bool {
        let text = content as? String ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        return ["doesn't want to proceed", "requires approval", "haven't granted", "was denied by"].contains { text.contains($0) }
    }

    // MARK: Codex

    private mutating func takeCodex(_ entry: [String: Any]) {
        guard let payload = entry["payload"] as? [String: Any] else { return }
        let date = (entry["timestamp"] as? String).flatMap(Self.date)
        switch (entry["type"] as? String, payload["type"] as? String) {
        case ("session_meta", _):
            if payload["source"] as? String == "exec" { automatic = true }
            if work.folder.isEmpty { work.folder = Self.folder(payload["cwd"]) }
        case ("event_msg", "user_message"):
            if !codexItems, let text = payload["message"] as? String { prompt(text, date) }
        case ("event_msg", "agent_message"):
            if !codexItems { spoke(payload["message"] as? String, date) }
        case ("event_msg", "turn_aborted"):
            prompt("[Request interrupted", date)
        case ("event_msg", "token_count"):
            let total = (payload["info"] as? [String: Any])?["total_token_usage"] as? [String: Any]
            work.output = max(work.output, FileNumber.count(total?["output_tokens"]))
        case ("event_msg", "item_completed"):
            guard let item = payload["item"] as? [String: Any] else { return }
            takeItem(item, date)
        default: break
        }
    }

    private mutating func takeItem(_ item: [String: Any], _ date: Date?) {
        let text = (item["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
        switch item["type"] as? String {
        case "UserMessage":
            codexItems = true
            prompt(text ?? "", date)
        case "AgentMessage":
            codexItems = true
            spoke(text, date)
        case "CommandExecution":
            // The last part is the command; what comes before starts the shell.
            guard let command = (item["command"] as? [String])?.last, let code = item["exit_code"] as? Int else { return }
            ran(command, failed: code != 0, date)
        case "FileChange":
            if item["status"] as? String == "completed" { work.changes += 1 }
        default: break
        }
    }

    // MARK: Words

    /// Something you wrote yourself, or nil: programs write in your place too.
    private static func typed(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count < 6000, !text.hasPrefix("<"), !text.hasPrefix("Caveat:"),
              !text.hasPrefix("# AGENTS.md"), !text.hasPrefix("This session is being continued") else { return nil }
        return text
    }

    /// A folder is only ever a whole path: a file could say anything there.
    static func folder(_ value: Any?) -> String { (value as? String).flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "" }

    private static let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plain = Date.ISO8601FormatStyle()

    private static func date(_ text: String) -> Date? { (try? precise.parse(text)) ?? (try? plain.parse(text)) }
}

/// What words and commands mean, without a model.
enum DreamWords {
    private static func expression(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) }

    /// Words that put an agent right or say how you want things, near the start of a message.
    private static let correction = expression(#"^(?:no|nope|wrong|stop|wait|undo|revert)\b|\b(?:don['’]?t|do not|never|always|from now on|remember (?:to|that)|instead of|i (?:said|told|asked)|not what i|that['’]?s (?:not|wrong)|you (?:forgot|missed|didn['’]?t|keep|broke)|why did you|should(?:n['’]?t)? have|still (?:not|does|is|broken|fails)|stop \w+ing)\b"#)
    private static let lasting = expression(#"\b(?:never|always|from now on|remember (?:to|that))\b"#)
    private static let undo = expression(#"^(?:please )?(?:undo|revert|roll ?back|put (?:it|that|this) back|go back to)\b"#)
    private static let back = expression(#"(?:^|[;&|]\s*)git (?:revert\b|reset --hard\b|restore (?!--staged)|checkout (?:\S+ )?-- )"#)

    private static func hit(_ expression: NSRegularExpression?, _ text: String) -> Bool {
        expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// It's an answer to something the agent did, or a rule for the future.
    static func isCorrection(_ text: String, answering: Bool) -> Bool {
        let start = String(text.prefix(240))
        return hit(correction, start) && (answering || hit(lasting, start))
    }

    static func asksToUndo(_ text: String) -> Bool { hit(undo, String(text.prefix(80))) }

    /// A command that throws away work in the files.
    static func putsBack(_ command: String) -> Bool { hit(back, command) }

    /// The orchestrator's name, when `text` is how one opens an agent's session.
    static func manager(_ text: String) -> String? {
        let start = String(text.prefix(300))
        // To a session you started and wired to it later.
        if let label = start.range(of: #"^From [^\n:]{1,60}?(?=, to you as the )|^From (?:Orchestrator|Manager(?: \([^\n()]{1,40}\))?)(?=:)"#, options: .regularExpression) {
            return String(start[label].dropFirst("From ".count))
        }
        guard start.contains("agents in the user's Tellurion terminal") || start.contains("agents on the user's Tellurion board"),
              let from = start.range(of: " working for "),
              let to = start.range(of: ", which coordinates", range: from.upperBound..<start.endIndex) else { return nil }
        return String(start[from.upperBound..<to.lowerBound])
    }

    /// A command without the step into its folder, which says nothing about it.
    static func command(_ text: String) -> String {
        guard let step = text.range(of: #"^\s*cd (?:"[^"]*"|'[^']*'|[^\s;&|]+)\s*(?:&&|;|\n)\s*"#, options: .regularExpression), step.upperBound < text.endIndex else { return text }
        return String(text[step.upperBound...])
    }

    /// What makes two commands the same: the line, or all of a script.
    static func key(_ command: String) -> String {
        let lines = command.split(whereSeparator: \.isNewline).filter { !$0.drop { $0 == " " }.hasPrefix("#") }
        let line = String((lines.first ?? "").split(separator: " ").joined(separator: " ").prefix(120))
        guard lines.count > 1 else { return line }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in command.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return line + " #" + String(hash, radix: 16)
    }

    /// What a permission was about: the program and what it was told to do ("npm test"), or
    /// the tool. A command made of several is kept whole: allowing one part isn't allowing the rest.
    static func permission(_ tool: String, _ command: String) -> String {
        guard !command.isEmpty else { return tool }
        let line = key(command)
        guard command.range(of: #"[;&|<>`$\n]"#, options: .regularExpression) == nil else { return line }
        let words = line.split(separator: " ")
        return words.prefix(words.dropFirst().first?.hasPrefix("-") == true ? 1 : 2).joined(separator: " ")
    }
}

/// The sessions' summaries, kept between dreams. Only files that changed are read again.
/// Used from one background thread at a time.
final class DreamLibrary {
    private struct Entry: Codable {
        var size: Int
        var modified: Date
        /// Nil for a session that isn't yours, so it isn't read again to find that out.
        var work: DreamWork?
    }

    static let days = 28.0
    static let mostSessions = 500
    /// The most of one transcript that's read, from its end.
    static let mostBytes = 40 * 1024 * 1024

    private let file: URL
    /// What an earlier version kept, which was cleaned less thoroughly.
    private var earlier: URL { file.deletingLastPathComponent().appendingPathComponent("v1.json") }
    private let roots: SessionSearchRoots
    private let lock = NSLock()
    private static let log = StoredFile.logger("Dreams")

    init(file: URL, roots: SessionSearchRoots) {
        self.file = file
        self.roots = roots
    }

    /// Four weeks of your sessions, newest first. What was read before a stop is kept.
    func sessions(now: Date = Date(), stopped: () -> Bool = { false }) -> [DreamWork] {
        lock.lock()
        defer { lock.unlock() }
        let old = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        if old.isEmpty { StoredFile.remove(earlier, what: "what the sessions said", log: Self.log) }
        var kept: [String: Entry] = [:]
        var changed = false
        let since = now.addingTimeInterval(-Self.days * 86_400)
        for session in roots.sessions().prefix(while: { $0.modified > since }).prefix(Self.mostSessions) {
            let main = session.main, path = main.url.path
            if let entry = old[path], entry.size == main.size, entry.modified == main.modified {
                kept[path] = entry
                continue
            }
            guard !stopped() else {
                kept[path] = old[path]
                continue
            }
            kept[path] = Entry(size: main.size, modified: main.modified, work: autoreleasepool { Self.read(main) })
            changed = true
        }
        if changed || kept.count != old.count {
            do {
                try StoredFile.writePrivately(JSONEncoder().encode(kept), to: file)
            } catch {
                Self.log.error("Couldn't keep what the sessions say: \(error.localizedDescription, privacy: .public)")
            }
        }
        return kept.values.compactMap(\.work).filter { $0.last > since }.sorted { $0.last > $1.last }
    }

    func forget() {
        lock.lock()
        defer { lock.unlock() }
        StoredFile.remove(file, what: "what the sessions say", log: Self.log)
        StoredFile.remove(earlier, what: "what the sessions said", log: Self.log)
    }

    private static func read(_ file: SessionFileInfo) -> DreamWork? {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else { return nil }
        defer { try? handle.close() }
        if file.size > mostBytes { try? handle.seek(toOffset: UInt64(file.size - mostBytes)) }
        guard let data = try? handle.read(upToCount: mostBytes) else { return nil }
        var work = DreamReader.read(data, agent: file.agent, session: file.session)
        // Codex says where it ran only at the start, which a long session's end leaves out.
        if work?.folder.isEmpty == true { work?.folder = DreamReader.folder(SessionSearchMeta.read(file).cwd) }
        return work
    }
}
#endif
