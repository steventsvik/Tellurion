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

    /// The agent started as one of its own named agents: a Hermes profile, a Claude Code
    /// subagent or an OpenCode agent. Only a plain name is ever typed; anything else gives
    /// the agent as it is.
    func on(profile: String?) -> StartableAgent {
        guard let profile, AgentImports.isProfileName(profile) else { return self }
        switch id {
        case "hermes":
            return StartableAgent(id: id, title: title, withPrompt: "hermes -p \(profile) chat --query=", alone: "hermes -p \(profile)")
        case "claude":
            return StartableAgent(id: id, title: title, withPrompt: "claude --agent \(profile) ", alone: "claude --agent \(profile)")
        case "opencode":
            return StartableAgent(id: id, title: title, withPrompt: "opencode --agent \(profile) --prompt ", alone: "opencode --agent \(profile)")
        default:
            return self
        }
    }

    /// The agent started in the mode where it asks before it changes a file or runs a command;
    /// nil for an agent with no such way to be started. Claude Code is given its asking mode by
    /// name. Codex is kept from writing at all, so each change is one it has to ask for. What
    /// the person already allowed in the agent's own settings still runs without asking.
    func askingFirst() -> StartableAgent? {
        guard let command = Self.askFirstCommands[id] else { return nil }
        return StartableAgent(id: id, title: title, withPrompt: command + " ", alone: command)
    }

    /// How each agent that can be made to ask first is started. The line is typed into the
    /// person's own shell, where `claude` or `codex` may be an alias that adds a flag that skips
    /// approvals, so neither name is typed bare. `command` passes over aliases and functions.
    /// Codex's name is quoted instead, which passes over aliases only: Tellurion's own `codex`
    /// function, which ties the session to its pane, has to run.
    static let askFirstCommands = [
        "claude": "command claude --permission-mode default",
        "codex": "'codex' --sandbox read-only --ask-for-approval on-request",
    ]

    /// The line typed into the new session's shell. A leading space keeps it out of history.
    /// For a short prompt of one line; see `line(starting:write:)` for any other.
    func line(prompt: String?) -> String {
        let prompt = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return " " + (prompt.isEmpty ? alone : withPrompt + AgentTools.shellQuote(prompt)) + "\n"
    }

    /// The same with the prompt read from a file by the shell, for one that is long or has
    /// more than one line. Typed whole, such a prompt doesn't survive: a terminal takes about
    /// a thousand characters of a line before the shell is reading, and drops the rest.
    func line(promptFile: URL) -> String {
        " " + withPrompt + "\"$(cat " + AgentTools.shellQuote(promptFile.path) + ")\"\n"
    }

    /// The line for `prompt`: typed as it is when it's one short line, from a file otherwise.
    /// `write` saves the prompt and returns its file, or nil when it couldn't.
    func line(starting prompt: String, write: (String) -> URL?) -> String {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > Self.typedWhole || text.contains(where: \.isNewline), let file = write(text) else { return line(prompt: text) }
        return line(promptFile: file)
    }

    /// The line for a prompt that is only ever read from a file, whatever its length: nil when
    /// it couldn't be saved. For a prompt that quotes text someone else wrote, since a terminal
    /// that drops part of a long line can drop a closing quote with it.
    func line(onlyFromFile prompt: String, write: (String) -> URL?) -> String? {
        write(prompt.trimmingCharacters(in: .whitespacesAndNewlines)).map(line(promptFile:))
    }

    /// The longest prompt typed as it is.
    static let typedWhole = 400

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
