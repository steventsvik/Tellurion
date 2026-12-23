#if os(macOS)
import AppKit

/// Starts an agent on a prompt in a tab of its own, for the things Tellurion starts itself:
/// a scheduled task, a task from the issue inbox.
enum AgentLauncher {
    struct Started {
        let surface: Ghostty.SurfaceView
        let folder: String
        let branch: String?
    }

    struct Refusal: Error {
        let message: String
    }

    /// Opens a tab named `name` in `folder` (or, with `worktree`, in a new branch and worktree
    /// named for it) and types the agent's command with `prompt` as its one argument.
    /// `done` is called on the main thread. The tab you were on stays the one shown.
    static func start(name: String, agent: String, prompt: String, folder: String, worktree: Bool, dollars: Double? = nil, profile: String? = nil,
                      askFirst: Bool = false, done: @escaping (Result<Started, Refusal>) -> Void) {
        guard FileManager.default.fileExists(atPath: folder) else {
            done(.failure(Refusal(message: "The project's folder is gone.")))
            return
        }
        // Checked before a worktree is made for it: an agent that can't be made to ask is not
        // started some other way.
        guard !askFirst || StartableAgent.named(agent)?.askingFirst() != nil else {
            done(.failure(Refusal(message: "That agent can't be started so that it asks first.")))
            return
        }
        guard worktree else {
            done(open(name: name, line: line(agent: agent, prompt: prompt, profile: profile, askFirst: askFirst), folder: folder, branch: nil, dollars: dollars))
            return
        }
        let group = AgentWorktrees.slug(String(name.prefix(40)), fallback: "task")
        // Git runs off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let made = AgentWorktrees.create(group: group, agents: [agent], folder: folder)
            DispatchQueue.main.async {
                switch made {
                case .failure(let failure):
                    done(.failure(Refusal(message: failure.message)))
                case .success(let records):
                    guard let record = records.first else {
                        done(.failure(Refusal(message: "No worktree was made.")))
                        return
                    }
                    AgentWorktreeList.shared.add(records)
                    // The project's setup command first, if the user allowed it.
                    let line = ProjectSetup.line(setup: ProjectSetupApprovals.shared.command(for: record.root),
                                                 then: line(agent: agent, prompt: prompt, profile: profile, askFirst: askFirst))
                    done(open(name: name, line: line, folder: record.start ?? record.path, branch: record.branch, dollars: dollars))
                }
            }
        }
    }

    /// Where a prompt too long to type is kept until the agent's shell has read it.
    static let promptFolder = "agent-prompts"

    /// The line typed to start `agent` on `prompt`. Only a known agent's own command is ever
    /// typed; a long prompt, or one of several lines, is read from a file.
    static func line(agent: String, prompt: String, profile: String? = nil, askFirst: Bool = false) -> String? {
        let named = StartableAgent.named(agent)
        // Asked to ask first, an agent with no asking mode gets no line at all.
        let started = askFirst ? named?.askingFirst() : named?.on(profile: profile)
        return started?.line(starting: prompt) { text in
            AgentTools.writePrompt(text, folder: promptFolder, name: UUID().uuidString + ".md")
        }
    }

    private static func open(name: String, line: String?, folder: String, branch: String?, dollars: Double?) -> Result<Started, Refusal> {
        guard let ghostty = (NSApp.delegate as? AppDelegate)?.ghostty else {
            return .failure(Refusal(message: "Tellurion couldn't open a tab."))
        }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = folder
        config.initialInput = line
        let key = NSApp.keyWindow
        let owner = TerminalWindows.all.first { $0.window === key } ?? TerminalWindows.front ?? TerminalWindows.all.first
        let shown = owner?.window?.tabGroup?.selectedWindow ?? owner?.window
        guard let surface = TerminalWindows.newTerminal(ghostty, from: owner, config: config, title: name, behind: true) else {
            return .failure(Refusal(message: "Tellurion couldn't open a tab."))
        }
        // The tab you were looking at stays the one shown, and the keyboard stays where it was.
        if let shown, shown !== surface.window, let group = shown.tabGroup, group.selectedWindow !== shown {
            group.selectedWindow = shown
        }
        if let key, key !== surface.window, NSApp.keyWindow !== key { key.makeKeyAndOrderFront(nil) }
        if let dollars, dollars > 0, TellurionSettings.isOn(.budgets) {
            AgentBudgets.shared.setBudget(AgentBudget(dollars: dollars, tokens: nil, action: .pause, since: Date()), for: surface)
        }
        VerticalTabs.setNeedsRefresh()
        return .success(Started(surface: surface, folder: folder, branch: branch))
    }
}
#endif
