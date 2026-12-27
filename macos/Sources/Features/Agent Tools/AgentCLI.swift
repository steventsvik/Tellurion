#if os(macOS)
import Foundation

/// The agent CLIs Tellurion can start, and how. Agents are typed into a normal login shell in
/// the terminal, so they run with your own PATH, logins and settings.
struct AgentCLI: Identifiable, Hashable {
    let kind: VerticalTabAgentKind
    /// The executable on PATH.
    let binary: String
    /// The flag that starts an interactive session with a first prompt, if the CLI has one.
    /// Claude Code and Codex take the prompt as their first argument.
    let promptFlag: String?
    let takesPrompt: Bool

    var id: String { binary }

    static let catalog: [AgentCLI] = [
        AgentCLI(kind: .claude, binary: "claude", promptFlag: nil, takesPrompt: true),
        AgentCLI(kind: .codex, binary: "codex", promptFlag: nil, takesPrompt: true),
        AgentCLI(kind: .gemini, binary: "gemini", promptFlag: "-i", takesPrompt: true),
        AgentCLI(kind: .qwen, binary: "qwen", promptFlag: "-i", takesPrompt: true),
        AgentCLI(kind: .opencode, binary: "opencode", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .amp, binary: "amp", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .copilot, binary: "copilot", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .cursor, binary: "cursor-agent", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .droid, binary: "droid", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .goose, binary: "goose", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .kimi, binary: "kimi", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .mistral, binary: "vibe", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .aider, binary: "aider", promptFlag: nil, takesPrompt: false),
        AgentCLI(kind: .crush, binary: "crush", promptFlag: nil, takesPrompt: false),
    ]

    static func forKind(_ kind: VerticalTabAgentKind) -> AgentCLI? {
        catalog.first { $0.kind == kind }
    }

    /// The agents installed on this Mac. Looks on the login shell's PATH, so call it off the
    /// main thread.
    static func installed() -> [AgentCLI] {
        catalog.filter { ToolPath.find($0.binary) != nil }
    }

    /// The shell line that starts the agent, with `prompt` as its first message when it takes one.
    func command(prompt: String?) -> String {
        guard let prompt, !prompt.isEmpty, takesPrompt,
              // "board": the folder these prompts have always been saved in (see AgentTools.promptFolders).
              let file = AgentTools.writePrompt(prompt, folder: "board", name: UUID().uuidString) else {
            return binary + "\n"
        }
        if promptFlag == nil, kind == .claude || kind == .codex {
            return AgentTools.agentCommand(kind, promptFile: file)
        }
        let flag = promptFlag.map { $0 + " " } ?? ""
        return "\(binary) \(flag)\"$(cat \(AgentTools.shellQuote(file.path)))\"\n"
    }
}
#endif
