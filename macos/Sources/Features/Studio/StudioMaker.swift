#if os(macOS)
import Foundation

/// Who writes what a project is made from: your own Claude Code or Codex, allowed to change files
/// in the project's "work" folder. (Codex's own sandbox also lets it read elsewhere, and write in
/// the temporary folders.)
enum StudioMaker: String, Codable, CaseIterable, Identifiable {
    case claude, codex

    var id: String { rawValue }
    var title: String { self == .claude ? "Claude Code" : "Codex" }
    var models: [(id: String, title: String)] {
        self == .claude ? [("sonnet", "Sonnet"), ("opus", "Opus"), ("haiku", "Haiku")] : []
    }

    /// The most one message may cost, at API prices, with all the asking again it leads to.
    static let cap = 2.0
    /// Less than this is left of it: not worth starting.
    static let least = 0.05

    struct Answer: Equatable {
        var text = ""
        var session: String?
        var dollars: Double?
        var problem: String?
    }

    func arguments(instructions: String, session: String?, model: String?, pictures: [URL] = [], budget: Double = cap) -> [String] {
        switch self {
        case .claude:
            // No commands, servers, hooks or settings of yours: it reads and writes files here.
            var arguments = ["-p", "--output-format", "stream-json", "--verbose", "--model", model ?? "sonnet", "--tools", "Read,Edit,Write",
                             "--strict-mcp-config", "--setting-sources", "", "--permission-mode", "acceptEdits",
                             "--max-budget-usd", String(format: "%.2f", locale: nil, budget), "--system-prompt", instructions]
            if let session, AgentChatEngine.isSession(session) { arguments += ["--resume", session] }
            return arguments
        case .codex:
            // The pictures first: Codex takes every word after -i for one more, up to the next option.
            let options = pictures.flatMap { ["-i", $0.path] } + ["--json", "--skip-git-repo-check", "--sandbox", "workspace-write", "-c", "sandbox_mode=\"workspace-write\"",
                           "-c", "sandbox_workspace_write.network_access=false", "-c", "notify=[]", "-c", "mcp_servers={}"]
            if let session, AgentChatEngine.isSession(session) { return ["exec"] + options + ["resume", "--", session, "-"] }
            return ["exec"] + options + ["--", "-"]
        }
    }

    /// One message to it, to the end of its answer. Off the main thread.
    func ask(_ text: String, instructions: String, session: String?, model: String?, pictures: [URL] = [], budget: Double = cap, folder: URL,
             handle: StudioRun, limit: TimeInterval = 600, tool: String? = nil, step: @escaping (String) -> Void = { _ in }) -> Answer {
        guard let tool = tool ?? TestHooks.chatTool ?? ToolPath.find(rawValue) else { return Answer(problem: "\(title) isn't installed.") }
        var turn = AgentChatTurn(), codex = Codex()
        let input = self == .codex && session == nil ? instructions + "\n\n" + text : text
        let result = HeadlessAgent.run(handle.agent, tool: tool, arguments: arguments(instructions: instructions, session: session, model: model, pictures: pictures, budget: budget),
                                       input: Data(input.utf8), limit: limit, folder: folder) { line in
            if self == .claude {
                turn.take(line, from: .claude)
                if let last = turn.work.last { step(last.text) }
            } else if let said = codex.take(line) {
                step(said)
            }
        }
        if handle.isStopped { return Answer(session: self == .claude ? turn.session : codex.session, problem: "Stopped.") }
        var answer = self == .claude ? Answer(text: turn.text, session: turn.session, dollars: turn.dollars, problem: turn.failure)
            : Answer(text: codex.text, session: codex.session, problem: codex.failure)
        if handle.agent.timedOut { answer.problem = "\(title) took too long, so it was stopped." }
        if answer.problem == nil, answer.text.isEmpty, result.status != 0 {
            let said = result.error.split(separator: "\n").last.map { ScheduledGitHub.line(CheckOutput.clean(String($0)), limit: 200) }
            answer.problem = "\(title) didn't answer: \(said ?? "exit \(result.status)")"
        }
        return answer
    }

    struct Plan {
        var json: Data?
        var dollars: Double?
        var problem: String?
    }

    /// One answer as JSON, from a maker with no tools at all. Off the main thread.
    func plan(_ text: String, instructions: String, schema: String, model: String?, handle: StudioRun, tool: String? = nil) -> Plan {
        guard let tool = tool ?? TestHooks.chatTool ?? ToolPath.find(rawValue) else { return Plan(problem: "\(title) isn't installed.") }
        let engine: HeadlessAgent.Engine = self == .claude ? .claude : .codex
        let told = self == .claude ? instructions : instructions + "\n\nAnswer with one JSON object of this schema and nothing else, and use no tools:\n" + schema
        var arguments = HeadlessAgent.arguments(engine, instructions: told, schema: schema, session: nil, model: model)
        if self == .claude { arguments += ["--max-budget-usd", String(Self.cap)] }
        let input = HeadlessAgent.prompt(engine, instructions: told, session: nil, body: text)
        let result = HeadlessAgent.run(handle.agent, tool: tool, arguments: arguments, input: Data(input.utf8), limit: 400)
        if handle.isStopped { return Plan(problem: "Stopped.") }
        if handle.agent.timedOut { return Plan(problem: "\(title) took too long, so it was stopped.") }
        let parsed = HeadlessAgent.parse(result, engine: engine, model: model)
        return Plan(json: parsed.json, dollars: parsed.usage?.dollars, problem: parsed.json == nil ? parsed.error.map { ScheduledGitHub.line(CheckOutput.clean($0), limit: 300) } ?? "\(title) didn't answer." : nil)
    }

    /// Codex's events, a line at a time.
    struct Codex {
        var session: String?
        var text = ""
        var failure: String?

        /// What it is doing, when the line says so.
        mutating func take(_ line: Data) -> String? {
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
            let item = json["item"] as? [String: Any]
            switch json["type"] as? String {
            case "thread.started": session = json["thread_id"] as? String
            case "error": failure = (json["message"] as? String).map { ScheduledGitHub.line($0, limit: 300) }
            case "turn.failed": failure = ((json["error"] as? [String: Any])?["message"] as? String).map { ScheduledGitHub.line($0, limit: 300) } ?? "The turn failed."
            // An error it got over isn't one.
            case "turn.completed": failure = nil
            case "item.completed" where item?["type"] as? String == "agent_message": text = item?["text"] as? String ?? text
            case "item.started":
                switch item?["type"] as? String {
                case "command_execution": return "Running a command"
                case "file_change": return "Writing"
                case "tool_call" where item?["tool"] as? String == "image_generation": return "Painting"
                default: return nil
                }
            default: break
            }
            return nil
        }
    }
}
#endif
