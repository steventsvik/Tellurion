#if os(macOS)
import Foundation

/// An agent Tellurion can start on a prompt: from the Inbox, a scheduled task, or another
/// agent's `tellurion task create`. Each takes its first prompt its own way, as its `--help`
/// says, and the prompt is always one quoted argument.
struct StartableAgent: Identifiable, Equatable {
    /// The program's name, and the name used everywhere a task says which agent it wants.
    let id: String
    let title: String
    /// What comes before the quoted prompt, and what is typed when there is none.
    private let withPrompt: String
    private let alone: String

    static let all: [StartableAgent] = [
        StartableAgent(id: "claude", title: "Claude Code", withPrompt: "claude ", alone: "claude"),
        StartableAgent(id: "codex", title: "Codex", withPrompt: "codex ", alone: "codex"),
        // `-q` on a terminal seeds an interactive session with the prompt as its first turn.
        StartableAgent(id: "hermes", title: "Hermes", withPrompt: "hermes chat --query=", alone: "hermes"),
        StartableAgent(id: "opencode", title: "OpenCode", withPrompt: "opencode --prompt ", alone: "opencode"),
        // `run -s` carries on as a chat after the first answer.
        StartableAgent(id: "goose", title: "Goose", withPrompt: "goose run -s --text=", alone: "goose session"),
    ]

    static let ids = all.map(\.id)

    static func named(_ id: String) -> StartableAgent? { all.first { $0.id == id } }

    /// The line typed into the new session's shell. A leading space keeps it out of history.
    func line(prompt: String?) -> String {
        let prompt = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return " " + (prompt.isEmpty ? alone : withPrompt + AgentTools.shellQuote(prompt)) + "\n"
    }

    // MARK: Which are on this Mac

    private static var found: (at: Date, ids: Set<String>)?

    /// Whether the agent's program is on the login shell's PATH. Looked up at most once a
    /// minute: menus ask every time they are drawn.
    var isInstalled: Bool {
        if let found = Self.found, Date().timeIntervalSince(found.at) < 60 { return found.ids.contains(id) }
        let ids = Set(Self.all.filter { SetupChecks.locate($0.id) != nil }.map(\.id))
        Self.found = (Date(), ids)
        return ids.contains(id)
    }

    /// The agents to offer in a menu: Claude Code and Codex always (as before, so a Mac
    /// without them still says what the choice is), the others when they are installed.
    /// `keeping` stays listed whatever is installed: a task's own choice.
    static func offered(keeping current: String? = nil, installed: (StartableAgent) -> Bool = { $0.isInstalled }) -> [StartableAgent] {
        all.filter { $0.id == "claude" || $0.id == "codex" || $0.id == current || installed($0) }
    }
}
#endif
