#if os(macOS)
import Foundation

/// The agents whose chat is a pane in the window: Tellurion runs one turn of the agent's own
/// program for each message and shows what it wrote and did. The others chat in a terminal tab.
enum AgentChatEngine: Equatable, RawRepresentable {
    case claude, hermes
    /// Any agent that speaks the Agent Client Protocol.
    case shared(ProtocolAgent)

    init?(rawValue: String) {
        switch rawValue {
        case "claude": self = .claude
        case "hermes": self = .hermes
        default:
            guard let agent = ProtocolAgent.named(rawValue) else { return nil }
            self = .shared(agent)
        }
    }

    var rawValue: String {
        switch self {
        case .claude: return "claude"
        case .hermes: return "hermes"
        case .shared(let agent): return agent.id
        }
    }

    var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .hermes: return "Hermes"
        case .shared(let agent): return agent.title
        }
    }

    /// What an access means on this engine.
    func detail(_ access: Access) -> String {
        if case .shared(let agent) = self { return agent.detail(access) }
        return access.detail
    }

    /// How much the agent may do in its chat without a terminal to ask in.
    enum Access: String, Codable, CaseIterable, Identifiable {
        case looks, edits, full

        var id: String { rawValue }

        var title: String {
            switch self {
            case .looks: return "Can look"
            case .edits: return "Can edit files"
            case .full: return "Full access"
            }
        }

        var detail: String {
            switch self {
            case .looks: return "Reads and searches. Anything that would need your approval is turned down."
            case .edits: return "Also changes files in its folder. Commands that would need your approval are turned down."
            case .full: return "Runs anything without asking. Your flight rules still apply."
            }
        }
    }

    /// The arguments for one turn; the message goes in on stdin. `intro` says who the agent
    /// is: Claude Code takes it beside its own system prompt on every turn, Hermes reads it
    /// at the top of the first message (see `input`).
    func arguments(session: String?, profile: String?, access: Access, intro: String, model: String? = nil, folders: [String] = []) -> [String] {
        let profile = profile.flatMap { AgentImports.isProfileName($0) ? $0 : nil }
        switch self {
        case .claude:
            let mode = access == .looks ? "default" : access == .edits ? "acceptEdits" : "bypassPermissions"
            var arguments = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                             "--permission-mode", mode, "--append-system-prompt", intro]
            if let profile { arguments += ["--agent", profile] }
            if let model, models.contains(where: { $0.id == model }) { arguments += ["--model", model] }
            if let session, Self.isSession(session) { arguments += ["--resume", session] }
            // The folders of what you attached, which it may then read without asking. Last,
            // and as one flag each, so a folder's name is never taken for anything else.
            for folder in folders { arguments.append("--add-dir=" + folder) }
            return arguments
        case .hermes:
            var arguments = profile.map { ["-p", $0] } ?? []
            arguments += ["chat", "--query-file", "-", "--format", "stream-json"]
            if access == .full { arguments += ["--yolo"] }
            if let session, Self.isSession(session) { arguments += ["--resume", session] }
            return arguments
        case .shared(let agent):
            return agent.arguments
        }
    }

    /// Whether `name` reads as a program's name for a conversation: letters, digits and
    /// `._-`, not starting with a dash. Anything else isn't handed to the program.
    static func isSession(_ name: String) -> Bool {
        guard (1...200).contains(name.utf8.count), !name.hasPrefix("-") else { return false }
        return name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    /// The models a chat can be put on, by the program's own short names. None for a program
    /// whose model is set in its own settings.
    var models: [(id: String, title: String)] {
        self == .claude ? [("fable", "Fable"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku")] : []
    }

    func input(_ text: String, session: String?, intro: String) -> Data {
        Data((self == .hermes && session == nil ? intro + "\n\n" + text : text).utf8)
    }
}

/// One thing the agent did during a turn: a file read, a command run.
struct AgentChatWork: Codable, Equatable, Identifiable {
    var id = UUID()
    var text: String
    var failed = false
    /// The program's own name for the call, to match its result to it.
    var call: String?
}

struct AgentChatMessage: Codable, Equatable, Identifiable {
    enum Role: String, Codable { case you, agent }

    var id = UUID()
    var role: Role
    var text: String
    var date = Date()
    var work: [AgentChatWork] = []
    /// How long the turn took.
    var seconds: Double?
    /// What it asked Tellurion to keep in its memory.
    var noted: [String] = []
    /// Why the turn stopped short, when it did.
    var problem: String?
    /// The automation it proposed in this reply, and when that would run, in words.
    var proposal: UUID?
    var proposed: String?
}

/// One turn as it comes in, a line of the program's output at a time.
struct AgentChatTurn: Equatable {
    var session: String?
    /// Finished pieces of the reply, and the piece being written.
    var texts: [String] = []
    var live = ""
    var work: [AgentChatWork] = []
    var final: String?
    var failure: String?
    var denied: [String] = []
    var dollars: Double?
    var finished = false
    /// Goes up whenever a line changed what the turn shows, so a reader can tell without
    /// comparing the whole reply.
    private(set) var revision = 0
    /// It couldn't pick up the earlier conversation and began a new one.
    var forgot = false
    private var message: String?
    private var seen: Set<String> = []

    static let textLimit = 400_000
    static let workLimit = 400

    /// How much has been written, in bytes.
    var size: Int { texts.reduce(live.utf8.count) { $0 + $1.utf8.count } }

    /// How long to leave between two looks at a reply this long, in seconds: a few times a
    /// second is as often as the window needs, and a long one takes longer to lay out.
    static func pause(size: Int) -> TimeInterval { size > 100_000 ? 1 : size > 20_000 ? 0.5 : 0.2 }

    /// The reply so far.
    var text: String {
        let parts = (texts + [live]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if parts.isEmpty { return (final ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        return parts.joined(separator: "\n\n")
    }

    mutating func take(_ line: Data, from engine: AgentChatEngine) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        switch engine {
        case .claude: takeClaude(json)
        case .hermes: takeHermes(json)
        case .shared: break
        }
    }

    /// A `session/update` of the Agent Client Protocol. `call`: all that's known by now of the
    /// tool call it is about. `spent`: what the conversation had cost before.
    mutating func take(_ update: [String: Any], call: [String: Any], spent: Double) {
        switch update["sessionUpdate"] as? String {
        case "agent_message_chunk":
            guard let content = update["content"] as? [String: Any], let chunk = content["text"] as? String else { return }
            let id = update["messageId"] as? String
            if id != message { closeLive() }
            message = id
            add(chunk)
        case "tool_call", "tool_call_update":
            guard let id = update["toolCallId"] as? String, id.utf8.count <= 500 else { return }
            let text = Self.describe(call: call)
            if let index = work.lastIndex(where: { $0.call == id }) {
                if work[index].text != text {
                    work[index].text = text
                    revision += 1
                }
            } else {
                closeLive()
                did(text, call: id)
            }
            if call["status"] as? String == "failed" { failed(id) }
        case "usage_update":
            // The whole conversation's cost; only what this turn added is new.
            guard let cost = update["cost"] as? [String: Any], cost["currency"] as? String == "USD",
                  let amount = (cost["amount"] as? NSNumber)?.doubleValue, (0..<1_000_000).contains(amount) else { return }
            dollars = amount >= spent ? amount - spent : amount
        default: break
        }
    }

    /// The turn is over, for the reason the agent gave.
    mutating func end(_ reason: String?, agent: String, refused: Bool = false) {
        finished = true
        revision += 1
        switch reason {
        case "max_tokens": failure = "\(agent) ran out of room for this answer."
        case "max_turn_requests": failure = "\(agent) stopped at its own limit of steps. Tell it to go on."
        case "refusal": failure = "\(agent) wouldn't answer that, and has forgotten the message."
        case "cancelled" where refused: failure = "\(agent) stopped when you didn't allow that. Tell it what to do instead."
        default: break
        }
    }

    /// One line for a call, by the kind of act the protocol says it is.
    static func describe(call: [String: Any]) -> String {
        let input = call["rawInput"] as? [String: Any] ?? [:]
        let file = ProtocolAsk.paths(of: call).first.map { ScheduledGitHub.line(($0 as NSString).lastPathComponent, limit: 80) }
        let title = ScheduledGitHub.line(call["title"] as? String ?? call["name"] as? String ?? "", limit: 110)
        switch ProtocolAsk.kind(of: call) {
        case .read: return "Read " + (file ?? "a file")
        case .edit: return "Edited " + (file ?? "a file")
        case .delete: return "Deleted " + (file ?? "a file")
        case .move: return "Moved " + (file ?? "a file")
        case .execute:
            let command = (input["command"] as? String).map { ScheduledGitHub.line($0, limit: 110) } ?? title
            return "Ran " + (command.isEmpty ? "a command" : command)
        default: return title.isEmpty ? "Used a tool" : title
        }
    }

    private mutating func add(_ chunk: String) {
        let room = Self.textLimit - size
        guard !chunk.isEmpty, room > 0 else { return }
        live += chunk.utf8.count > room ? String(chunk.prefix(room)) : chunk
        revision += 1
    }

    private mutating func closeLive() {
        guard !live.isEmpty else { return }
        if !live.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { texts.append(live) }
        live = ""
        revision += 1
    }

    private mutating func did(_ text: String, call: String?) {
        guard work.count < Self.workLimit else { return }
        work.append(AgentChatWork(text: text, call: call))
        revision += 1
    }

    private mutating func failed(_ call: String?) {
        guard let call, let index = work.lastIndex(where: { $0.call == call }), !work[index].failed else { return }
        work[index].failed = true
        revision += 1
    }

    private mutating func takeClaude(_ json: [String: Any]) {
        let type = json["type"] as? String
        if let id = json["session_id"] as? String, !id.isEmpty { session = id }
        switch type {
        case "stream_event":
            guard let event = json["event"] as? [String: Any], let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta", let chunk = delta["text"] as? String else { return }
            add(chunk)
        case "assistant":
            guard let message = json["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return }
            let id = message["id"] as? String ?? ""
            for block in content {
                switch block["type"] as? String {
                case "text":
                    guard let text = block["text"] as? String else { continue }
                    // The whole piece, which the deltas were building.
                    live = ""
                    revision += 1
                    if seen.insert(id + "\u{1}" + text).inserted, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        texts.append(String(text.prefix(Self.textLimit)))
                    }
                case "tool_use":
                    let call = block["id"] as? String
                    guard seen.insert("tool\u{1}" + (call ?? UUID().uuidString)).inserted else { continue }
                    closeLive()
                    did(Self.describe(block["name"] as? String ?? "tool", block["input"] as? [String: Any] ?? [:]), call: call)
                default: break
                }
            }
        case "user":
            guard let message = json["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return }
            for block in content where block["type"] as? String == "tool_result" && block["is_error"] as? Bool == true {
                failed(block["tool_use_id"] as? String)
            }
        case "result":
            finished = true
            revision += 1
            final = json["result"] as? String
            dollars = (json["total_cost_usd"] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            if json["is_error"] as? Bool == true { failure = final?.isEmpty == false ? final : "The turn failed." }
            let names = (json["permission_denials"] as? [[String: Any]] ?? []).compactMap { $0["tool_name"] as? String }
            for name in names where !denied.contains(name) { denied.append(name) }
        default: break
        }
    }

    private mutating func takeHermes(_ json: [String: Any]) {
        if let id = json["session_id"] as? String, !id.isEmpty { session = id }
        switch json["type"] as? String {
        case "text":
            if let chunk = json["text"] as? String { add(chunk) }
        case "tool_use":
            closeLive()
            did(Self.describe(json["name"] as? String ?? "tool", json["input"] as? [String: Any] ?? [:]),
                call: json["tool_call_id"] as? String ?? json["name"] as? String)
        case "tool_result":
            guard json["is_error"] as? Bool == true else { return }
            failed(json["tool_call_id"] as? String ?? json["name"] as? String)
        case "result":
            finished = true
            revision += 1
            final = json["text"] as? String
            // What was streamed stopped short: the result has the whole reply.
            if json["replay_gap"] as? Bool == true, final?.isEmpty == false { texts = []; live = "" }
            if let error = json["error"] as? String, !error.isEmpty {
                failure = error
            } else if let code = json["exit_code"] as? NSNumber, code.intValue != 0 {
                failure = "Hermes stopped (exit \(code.intValue))."
            }
        default: break
        }
    }

    /// One line for a tool call: what it did, to what.
    static func describe(_ tool: String, _ input: [String: Any]) -> String {
        func string(_ keys: String...) -> String? {
            for key in keys {
                if let value = input[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return ScheduledGitHub.line(value, limit: 110)
                }
            }
            return nil
        }
        func file(_ keys: String...) -> String? {
            for key in keys { if let path = input[key] as? String, !path.isEmpty { return ScheduledGitHub.line((path as NSString).lastPathComponent, limit: 80) } }
            return nil
        }
        switch tool.lowercased() {
        case "read", "read_file": return "Read " + (file("file_path", "path") ?? "a file")
        case "edit", "multiedit", "write", "notebookedit", "write_file", "patch": return "Edited " + (file("file_path", "path", "notebook_path") ?? "a file")
        case "bash", "terminal", "shell", "execute_code": return "Ran " + (string("command", "code") ?? "a command")
        case "grep", "glob", "search_files": return "Searched for " + (string("pattern", "query") ?? "files")
        case "webfetch", "web_extract": return "Fetched " + (string("url") ?? "a page")
        case "websearch", "web_search": return "Searched the web for " + (string("query") ?? "something")
        case "task", "agent", "delegate_task": return "Started a helper: " + (string("description", "goal", "prompt") ?? "a task")
        case "todowrite", "todo": return "Updated its to-do list"
        default:
            let name = ScheduledGitHub.line(tool, limit: 60)
            return string("command", "query", "path", "file_path", "url").map { "\(name): \($0)" } ?? name
        }
    }

    /// How many files one message can carry.
    static let mostFiles = 8

    /// A message with the files you attached listed under it, as the agent reads it.
    static func message(_ text: String, files: [URL]) -> String {
        let paths = files.prefix(mostFiles).map(\.path)
        guard !paths.isEmpty else { return text }
        let list = (paths.count == 1 ? "Attached file:" : "Attached files:") + paths.map { "\n- " + $0 }.joined()
        return text.isEmpty ? list : text + "\n\n" + list
    }

    /// The folders those files are in (a folder is its own), each once.
    static func folders(of files: [URL]) -> [String] {
        var seen: [String] = []
        for file in files.prefix(mostFiles) {
            let folder = (file.hasDirectoryPath ? file : file.deletingLastPathComponent()).standardizedFileURL.path
            if !seen.contains(folder) { seen.append(folder) }
        }
        return seen
    }

    /// The reply with its `REMEMBER:` lines taken out, and those lines' notes.
    static func notes(in text: String, limit: Int = 3) -> (text: String, notes: [String]) {
        var kept: [Substring] = []
        var notes: [String] = []
        var fenced = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { fenced.toggle() }
            if !fenced, trimmed.hasPrefix("REMEMBER:") {
                let note = trimmed.dropFirst("REMEMBER:".count).trimmingCharacters(in: .whitespaces)
                if !note.isEmpty, notes.count < limit { notes.append(note) }
                continue
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), notes)
    }

    /// The reply with its `PROPOSE:` lines taken out, and the first one's two halves:
    /// `PROPOSE: daily 09:00 | what to do each time`. Whether they make a proposal is
    /// `AutomationProposal`'s to say.
    static func proposal(in text: String) -> (text: String, when: String?, prompt: String?) {
        var kept: [Substring] = []
        var found: (when: String, prompt: String)?
        var fenced = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { fenced.toggle() }
            if !fenced, trimmed.hasPrefix("PROPOSE:") {
                let parts = trimmed.dropFirst("PROPOSE:".count).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                if found == nil {
                    found = (parts[0].split(separator: " ").joined(separator: " ").lowercased(),
                             parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "")
                }
                continue
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), found?.when, found?.prompt)
    }

    /// What of a reply is shown: without the lines that are for Tellurion.
    static func shown(_ text: String) -> String {
        proposal(in: notes(in: text).text).text
    }
}
#endif
