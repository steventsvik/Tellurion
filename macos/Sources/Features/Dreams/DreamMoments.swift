#if os(macOS)
import Foundation

/// Something in your sessions worth learning from, found without a model.
struct DreamMoment: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        /// You put an agent right, or told it how you want things.
        case correction
        /// You asked for much the same thing in several sessions.
        case repeated
        /// The same command kept failing.
        case failing

        var title: String {
            switch self {
            case .correction: return "You corrected an agent"
            case .repeated: return "You asked for this again"
            case .failing: return "This kept failing"
            }
        }
    }

    var id: String
    var kind: Kind
    /// Your words, or the command. Cleaned of what looks like a credential, and cut short.
    var text: String
    /// The end of what the agent had said just before.
    var before: String?
    var times = 1
    var date: Date
}

/// Reads a project's sessions for moments. Call it off the main thread.
enum DreamMoments {
    static let most = 40
    /// How far back the first dream looks.
    static let firstLook: TimeInterval = 14 * 86_400
    static let mostSessions = 60
    /// The most of one transcript that's read, from its end.
    static let mostBytes = 40 * 1024 * 1024

    struct Found: Equatable {
        var moments: [DreamMoment] = []
        var sessions = 0
    }

    /// One thing you wrote, and what the agent had said before it.
    struct Prompt: Equatable {
        var text: String
        var before: String?
        var date: Date
        var session: String
    }

    struct Reading: Equatable {
        var prompts: [Prompt] = []
        /// Commands that ended in an error.
        var failures: [Prompt] = []
    }

    static func find(root: String, since: Date, roots: SessionSearchRoots = .standard, stopped: () -> Bool = { false }) -> Found {
        var found = Found()
        var all = Reading()
        for session in roots.sessions() where session.modified > since {
            guard !stopped(), found.sessions < mostSessions else { break }
            guard let cwd = SessionSearchMeta.read(session.main).cwd, belongs(cwd, to: root) else { continue }
            found.sessions += 1
            autoreleasepool {
                let reading = read(session.main, since: since)
                all.prompts += reading.prompts
                all.failures += reading.failures
            }
        }
        found.moments = moments(in: all)
        return found
    }

    static func belongs(_ folder: String, to root: String) -> Bool {
        let folder = ConflictPaths.real(folder) ?? folder, root = ConflictPaths.real(root) ?? root
        return folder == root || folder.hasPrefix(root + "/")
    }

    // MARK: Reading a transcript

    static func read(_ file: SessionFileInfo, since: Date) -> Reading {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else { return Reading() }
        defer { try? handle.close() }
        if file.size > mostBytes { try? handle.seek(toOffset: UInt64(file.size - mostBytes)) }
        guard let data = try? handle.read(upToCount: mostBytes) else { return Reading() }
        return read(data, agent: file.agent, session: file.session, since: since)
    }

    static func read(_ data: Data, agent: String, session: String, since: Date) -> Reading {
        var reading = Reading()
        var said: String?
        var commands: [String: String] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) where line.count < 2_000_000 {
            guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true else { continue }
            let date = (entry["timestamp"] as? String).flatMap(Self.date)
            func prompt(_ text: String) {
                guard let date, date > since, let text = typed(text) else { return }
                reading.prompts.append(Prompt(text: text, before: said, date: date, session: session))
                said = nil
            }
            if agent == "codex" {
                guard entry["type"] as? String == "event_msg", let payload = entry["payload"] as? [String: Any],
                      let message = payload["message"] as? String else { continue }
                if payload["type"] as? String == "user_message" { prompt(message) }
                if payload["type"] as? String == "agent_message" { said = message }
                continue
            }
            guard let content = (entry["message"] as? [String: Any])?["content"] else { continue }
            let parts = content as? [[String: Any]] ?? []
            let text = content as? String ?? parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            switch entry["type"] as? String {
            case "assistant":
                if !text.isEmpty { said = text }
                for part in parts where part["type"] as? String == "tool_use" {
                    if let id = part["id"] as? String, let command = (part["input"] as? [String: Any])?["command"] as? String { commands[id] = command }
                }
            case "user":
                let results = parts.filter { $0["type"] as? String == "tool_result" }
                for part in results where part["is_error"] as? Bool == true {
                    guard let id = part["tool_use_id"] as? String, let command = commands[id], let date, date > since,
                          !declined(part["content"]) else { continue }
                    reading.failures.append(Prompt(text: command, date: date, session: session))
                }
                if results.isEmpty { prompt(text) }
            default: break
            }
        }
        return reading
    }

    /// Whether a tool's error is only that you turned it down, which says nothing about the command.
    private static func declined(_ content: Any?) -> Bool {
        let text = content as? String ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        return text.contains("doesn't want to proceed") || text.contains("requires approval") || text.contains("haven't granted")
    }

    /// Something you wrote yourself, or nil: programs write in your place too.
    private static func typed(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count < 6000, !text.hasPrefix("<"), !text.hasPrefix("Caveat:"), !text.hasPrefix("[Request interrupted"),
              !text.hasPrefix("# AGENTS.md"), !text.hasPrefix("This session is being continued") else { return nil }
        return text
    }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }

    // MARK: What counts

    static func moments(in reading: Reading) -> [DreamMoment] {
        var scrubber = ArtexFixScrubber()
        var found: [DreamMoment] = []
        func add(_ kind: DreamMoment.Kind, _ prompt: Prompt, times: Int = 1) {
            let text = scrubber.short(prompt.text)
            guard !text.isEmpty else { return }
            // The end is what you were answering.
            let before = kind == .correction ? prompt.before.map { scrubber.short(String($0.suffix(240))) } : nil
            found.append(DreamMoment(id: "", kind: kind, text: text, before: before, times: times, date: prompt.date))
        }
        for group in repeats(reading.failures, alike: { $0 == $1 }, key: { command($0.text) }) where group.count >= 3 { add(.failing, group[0], times: group.count) }
        let asks = reading.prompts.filter { !isCorrection($0) }
        for group in repeats(asks, alike: alike, key: { Set(SkillAdvisor.terms($0.text).map(\.term)) })
        where Set(group.map(\.session)).count >= 3 && !isAutomatic(group) { add(.repeated, group[0], times: group.count) }
        for prompt in reading.prompts.filter(isCorrection).sorted(by: { $0.date > $1.date }) { add(.correction, prompt) }
        return found.prefix(most).enumerated().map { index, moment in
            var moment = moment
            moment.id = "m\(index + 1)"
            return moment
        }
    }

    /// Words that put an agent right or say how you want things, near the start of a message.
    private static let correction = try? NSRegularExpression(
        pattern: #"^(?:no|nope|wrong|stop|wait|undo|revert)\b|\b(?:don['’]?t|do not|never|always|from now on|remember (?:to|that)|instead of|i (?:said|told|asked)|not what i|that['’]?s (?:not|wrong)|you (?:forgot|missed|didn['’]?t|keep|broke)|why did you|should(?:n['’]?t)? have|still (?:not|does|is|broken|fails)|stop \w+ing)\b"#,
        options: .caseInsensitive)

    /// It's an answer to something the agent did, or a rule for the future.
    static func isCorrection(_ prompt: Prompt) -> Bool {
        let start = String(prompt.text.prefix(240))
        guard let correction, correction.firstMatch(in: start, range: NSRange(start.startIndex..., in: start)) != nil else { return false }
        if prompt.before != nil { return true }
        return start.range(of: #"\b(?:never|always|from now on|remember (?:to|that))\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// What makes two commands the same: the first line, or all of a script that's passed in.
    private static func command(_ text: String) -> String {
        let first = text.split(whereSeparator: \.isNewline).first ?? ""
        if first.contains("<<") { return text }
        return String(first.split(separator: " ").joined(separator: " ").prefix(160))
    }

    private static func alike(_ a: Set<String>, _ b: Set<String>) -> Bool {
        guard min(a.count, b.count) >= 4 else { return false }
        return Double(a.intersection(b).count) / Double(a.union(b).count) >= 0.6
    }

    /// The very same long text each time was sent by a schedule, not typed.
    private static func isAutomatic(_ group: [Prompt]) -> Bool {
        group[0].text.count > 200 && Set(group.map(\.text)).count == 1
    }

    /// Groups of prompts that are alike, each newest first, the largest group first.
    private static func repeats<Key>(_ prompts: [Prompt], alike: (Key, Key) -> Bool, key: (Prompt) -> Key) -> [[Prompt]] {
        var groups: [(key: Key, prompts: [Prompt])] = []
        // Every prompt is compared with every group, so only so many are looked at.
        for prompt in prompts.sorted(by: { $0.date > $1.date }).prefix(1500) {
            let own = key(prompt)
            if let index = groups.firstIndex(where: { alike($0.key, own) }) { groups[index].prompts.append(prompt) } else { groups.append((own, [prompt])) }
        }
        return groups.map(\.prompts).sorted { $0.count > $1.count }
    }
}
#endif
