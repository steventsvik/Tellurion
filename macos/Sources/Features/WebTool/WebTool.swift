#if os(macOS)
import AppKit
import Combine

/// The web tool: one web search and page reader that any agent can be given.
///
/// It's a local MCP server (`agent-hooks/web-tool.py`), the one sessions on Venice and local
/// models already search with. An agent that has it searches through Exa without a key, then a
/// SearXNG on this Mac, and is told to use its own search when neither answers. Links to
/// platforms such as YouTube and GitHub go to Agent Reach when the user has installed it;
/// Tellurion never installs it, and only says whether it's there. This asks the script what's
/// set up (`doctor`) and has it connect agents through their own commands.
enum WebTool {
    static let windowID = "web-tool"

    /// The agents that can be given the tool, by the name their CLI goes by.
    static let agents: [(id: String, name: String)] = [("claude", "Claude Code"), ("codex", "Codex")]

    /// The installed script, or the one inside the app before the hooks are installed.
    static var script: URL? {
        let installed = HookInstaller.hooksFolder.appendingPathComponent("web-tool.py")
        if FileManager.default.fileExists(atPath: installed.path) { return installed }
        return HookInstaller.bundled?.appendingPathComponent("web-tool.py")
    }

    /// Agent Reach on this Mac, as the script found it.
    struct AgentReach: Decodable, Equatable {
        var installed = false
        /// Installed, and version 1.6 or later.
        var usable = false
        var version: String?
        var problem: String?
        /// The command that installs it, for the user to run.
        var install = ""
        /// The command that brings one from before 1.6 up to date.
        var upgrade = ""
        var page = ""

        /// One line for the page: "Version 1.6.3", or why it isn't used.
        var summary: String {
            if usable { return "Version \(version ?? "unknown"). Platform links and site searches go through it" }
            if installed, let version { return "Version \(version) is too old. It needs 1.6 or later" }
            if installed { return problem ?? "It's installed, but didn't say which version" }
            return "Not installed. Pages are still read, without transcripts and the like"
        }
    }

    /// MinerU on this Mac, as the script found it.
    struct MinerU: Decodable, Equatable {
        var installed = false
        var version: String?
        var page = ""

        var summary: String {
            if installed { return "\(version.map { "Version \($0)" } ?? "Installed"). Documents are converted to Markdown on this Mac" }
            return "Not installed. Agents and ARTEX get documents as they are"
        }
    }

    struct Setup: Decodable, Equatable {
        var agentReach = AgentReach()
        var mineru = MinerU()
        var connected: [String: Bool] = [:]

        enum CodingKeys: String, CodingKey {
            case agentReach = "agent_reach"
            case mineru
            case connected
        }

        init(agentReach: AgentReach = AgentReach(), mineru: MinerU = MinerU(), connected: [String: Bool] = [:]) {
            (self.agentReach, self.mineru, self.connected) = (agentReach, mineru, connected)
        }

        /// The script installed by an earlier version says nothing of MinerU.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            agentReach = try values.decode(AgentReach.self, forKey: .agentReach)
            mineru = try values.decodeIfPresent(MinerU.self, forKey: .mineru) ?? MinerU()
            connected = try values.decode([String: Bool].self, forKey: .connected)
        }
    }

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Runs the script through the login shell, so `python3`, the agents' own commands and
    /// `agent-reach` are found even when the app was opened from the Dock. With `-I`, as an agent
    /// runs it. Blocks: call off the main thread.
    static func run(_ arguments: [String], timeout: TimeInterval) -> Result<Data, Failure> {
        guard let script else { return .failure(Failure(message: "This build of Tellurion doesn't include the web tool.")) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CheckRunner.loginShell)
        process.arguments = ["-lc", #"exec python3 -I "$0" "$@""#, script.path] + arguments
        let output = ProcessRunner.run(process, timeout: timeout)
        if output.ok { return .success(output.stdout) }
        if output.timedOut { return .failure(Failure(message: "It took too long and was stopped.")) }
        return .failure(Failure(message: message(from: output.launchError ?? output.errorText)))
    }

    /// The last line the script said, without its own name in front.
    static func message(from said: String) -> String {
        let last = said.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init)
        guard let last else { return "It failed without saying why." }
        return last.hasPrefix("web-tool: ") ? String(last.dropFirst(10)) : last
    }

    static func setup(from data: Data) -> Result<Setup, Failure> {
        Result { try JSONDecoder().decode(Setup.self, from: data) }
            .mapError { _ in Failure(message: "The web tool answered with something unreadable.") }
    }
}

/// What the web tool's window shows. Used from the main thread; the script runs off it.
final class WebToolModel: ObservableObject {
    static let shared = WebToolModel()

    @Published private(set) var setup: WebTool.Setup?
    @Published private(set) var loaded = false
    /// What's being done now, in words: "Connecting…".
    @Published private(set) var working: String?
    @Published private(set) var failure: String?

    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.web-tool", qos: .userInitiated)

    func reload() {
        queue.async { [weak self] in
            let setup = WebTool.run(["doctor"], timeout: 60).flatMap(WebTool.setup(from:))
            DispatchQueue.main.async {
                guard let self else { return }
                switch setup {
                case .success(let value): if value != self.setup { self.setup = value }
                case .failure(let error): if self.failure == nil { self.failure = error.message }
                }
                self.loaded = true
            }
        }
    }

    func setConnected(_ agent: String, _ connected: Bool) {
        guard working == nil else { return }
        working = connected ? "Connecting…" : "Disconnecting…"
        failure = nil
        queue.async { [weak self] in
            // Switched off before its turn came: nothing is connected.
            let result = TellurionSettings.isOn(.webTool) || !connected
                ? WebTool.run([connected ? "connect" : "disconnect", agent], timeout: 150)
                : .failure(WebTool.Failure(message: "The web tool was switched off."))
            DispatchQueue.main.async {
                guard let self else { return }
                self.working = nil
                if case .failure(let error) = result { self.failure = error.message }
                self.reload()
            }
        }
    }

    /// Switched off: takes the tool back from every agent that has it.
    func turnedOff() {
        queue.async {
            guard case .success(let setup) = WebTool.run(["doctor"], timeout: 60).flatMap(WebTool.setup(from:)) else { return }
            for (agent, connected) in setup.connected where connected && !TellurionSettings.isOn(.webTool) {
                _ = WebTool.run(["disconnect", agent], timeout: 150)
            }
        }
    }
}
#endif
