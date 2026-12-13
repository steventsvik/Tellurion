#if os(macOS)
import Foundation

/// What an orchestrator's turn is doing while it runs, read from its engine's stream a line
/// at a time: whether it is thinking, writing or deciding, and its reasoning so far.
///
/// Claude Code streams its answer as it is written, so the `thinking` the answer opens with
/// shows as it comes. Its own private thinking arrives without words (only that it is
/// happening). Codex gives its reasoning in finished pieces and its answer whole.
struct OrchestratorLive: Equatable {
    enum Phase: Equatable {
        case starting, thinking, writing, deciding

        var title: String {
            switch self {
            case .starting: return "Starting"
            case .thinking: return "Thinking"
            case .writing: return "Reasoning"
            case .deciding: return "Deciding what to do"
            }
        }
    }

    /// The most reasoning held, and the most of a half-written answer looked through.
    static let most = 4000
    static let mostAnswer = 64 * 1024

    private(set) var phase = Phase.starting
    /// What it wrote before its answer, if anything.
    private(set) var aloud = ""
    /// The answer's `thinking`, as far as it has been written.
    private(set) var reasoning = ""
    private var answer = ""
    private var inAnswer = false

    /// What to show: its reasoning, else what it said on the way.
    var text: String { reasoning.isEmpty ? aloud : reasoning }

    /// Takes one line of the stream. Returns whether anything to show changed.
    @discardableResult
    mutating func take(_ line: Data, engine: HeadlessAgent.Engine) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return false }
        let before = self
        switch engine {
        case .claude: claude(json)
        case .codex: codex(json)
        }
        return self != before
    }

    private mutating func claude(_ json: [String: Any]) {
        guard json["type"] as? String == "stream_event", let event = json["event"] as? [String: Any] else { return }
        switch event["type"] as? String {
        case "content_block_start":
            let block = event["content_block"] as? [String: Any]
            switch block?["type"] as? String {
            case "thinking": phase = .thinking
            case "text": phase = .writing
            case "tool_use":
                inAnswer = block?["name"] as? String == "StructuredOutput"
                if inAnswer { answer = "" }
            default: break
            }
        case "content_block_delta":
            guard let delta = event["delta"] as? [String: Any] else { return }
            if let chunk = delta["text"] as? String {
                if aloud.count < Self.most { aloud += chunk }
            } else if inAnswer, let chunk = delta["partial_json"] as? String {
                guard answer.utf8.count < Self.mostAnswer else { return }
                answer += chunk
                guard let found = Self.partial("thinking", in: answer) else { return }
                reasoning = String(found.text.prefix(Self.most))
                phase = found.closed ? .deciding : .writing
            }
        default: break
        }
    }

    private mutating func codex(_ json: [String: Any]) {
        guard let item = json["item"] as? [String: Any] else { return }
        switch item["type"] as? String {
        case "reasoning":
            phase = .thinking
            if let text = item["text"] as? String, !text.isEmpty, aloud.count < Self.most {
                aloud += (aloud.isEmpty ? "" : "\n") + text
            }
        case "agent_message":
            if let text = item["text"] as? String, let found = Self.partial("thinking", in: text) {
                reasoning = String(found.text.prefix(Self.most))
            }
            phase = .deciding
        default: break
        }
    }

    /// The value of the string `key` in JSON that may stop anywhere: as much of it as is
    /// there, and whether its closing quote is.
    static func partial(_ key: String, in json: String) -> (text: String, closed: Bool)? {
        guard let start = json.range(of: #""\#(key)"\s*:\s*""#, options: .regularExpression) else { return nil }
        var text = ""
        var index = start.upperBound
        while index < json.endIndex {
            let character = json[index]
            index = json.index(after: index)
            if character == "\"" { return (text, true) }
            guard character == "\\" else {
                text.append(character)
                continue
            }
            // An escape cut in two waits for its other half.
            guard index < json.endIndex else { break }
            let escaped = json[index]
            index = json.index(after: index)
            switch escaped {
            case "n": text.append("\n")
            case "t": text.append("\t")
            case "r", "b", "f": break
            case "u":
                guard let end = json.index(index, offsetBy: 4, limitedBy: json.endIndex) else { return (text, false) }
                if let value = UInt32(json[index..<end], radix: 16), let scalar = Unicode.Scalar(value) { text.unicodeScalars.append(scalar) }
                index = end
            default: text.append(escaped)
            }
        }
        return (text, false)
    }
}

/// A turn in progress, for the conversation's last lines.
struct OrchestratorLiveTurn: Equatable {
    var phase = OrchestratorLive.Phase.starting
    var text = ""
    var since = Date()
}

/// Holds a turn's stream while it's read off the main thread, and says a few times a second
/// what has changed.
final class OrchestratorLiveReader {
    private var live = OrchestratorLive()
    private var sent = Date.distantPast
    private let engine: HeadlessAgent.Engine
    private let changed: (OrchestratorLive) -> Void

    init(engine: HeadlessAgent.Engine, changed: @escaping (OrchestratorLive) -> Void) {
        self.engine = engine
        self.changed = changed
    }

    /// Called from the one thread that reads the stream.
    func take(_ line: Data) {
        let phase = live.phase
        guard live.take(line, engine: engine) else { return }
        guard live.phase != phase || Date().timeIntervalSince(sent) > 0.12 else { return }
        sent = Date()
        changed(live)
    }
}
#endif
