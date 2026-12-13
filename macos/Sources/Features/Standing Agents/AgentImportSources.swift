#if os(macOS)
import Foundation

/// Agents kept as one plain file each: Claude Code's subagents and OpenCode's agents. Both
/// are a Markdown file whose top lines, between two `---`, say what the agent is, and whose
/// text is its instructions. Only those files are opened; settings and logins never are.
///
/// One brought over runs on the app it comes from, started as that agent, so it has the
/// tools and the model its file gives it. "Runs on" in the plan can put it on another agent,
/// and then its instructions come over as its persona.
extension AgentImports {
    static let claudeCode = "Claude Code"
    static let openCode = "OpenCode"

    /// The agent a source's own program is, as `StartableAgent` names it.
    static func engineID(ofApp app: String?) -> String? {
        switch app {
        case "Hermes": return "hermes"
        case claudeCode: return "claude"
        case openCode: return "opencode"
        default: return nil
        }
    }

    /// Where Claude Code keeps the subagents every project has.
    static var claudeAgentsFolder: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/agents", isDirectory: true) }

    /// Where OpenCode keeps its agents: `agent` in older versions, `agents` in newer ones.
    static var openCodeAgentFolders: [URL] {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/opencode", isDirectory: true)
        return ["agents", "agent"].map { root.appendingPathComponent($0, isDirectory: true) }
    }

    /// What the top of an agent's file says, and the instructions under it.
    struct AgentFile: Equatable {
        var name: String?
        var description = ""
        var body: String
    }

    /// Reads an agent's file apart. The top lines are taken a line at a time, `key: value`;
    /// anything more involved there is skipped, since only the name and description are used.
    static func agentFile(_ text: String) -> AgentFile {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return AgentFile(body: text)
        }
        var file = AgentFile(body: lines[(end + 1)...].joined(separator: "\n"))
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            switch line[..<colon].trimmingCharacters(in: .whitespaces) {
            case "name": file.name = value
            case "description": file.description = value.replacingOccurrences(of: "\\n", with: " ")
            default: break
            }
        }
        return file
    }

    /// The agents in a folder of agent files, by name. `named` says whether the file's own
    /// `name:` is what the app calls the agent (Claude Code) or its file's name is (OpenCode).
    /// Reads files: call it off the main thread.
    static func fileAgents(in folders: [URL], app: String, named: Bool) -> [Found] {
        var found: [Found] = []
        var seen: Set<String> = []
        for folder in folders {
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".md") }.sorted()
            for file in files {
                let url = folder.appendingPathComponent(file)
                // A plain file of its own: not a link to something elsewhere.
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let parsed = agentFile(text(url))
                let stem = String(file.dropLast(3))
                let id = named ? (parsed.name ?? stem) : stem
                guard isProfileName(id), seen.insert(id).inserted else { continue }
                let soul = parsed.body.split(separator: "\n", omittingEmptySubsequences: false).filter { !looksSecret(String($0)) }
                    .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let said = looksSecret(parsed.description) ? "" : parsed.description
                found.append(Found(app: app, profile: id, name: name(of: id),
                                   purpose: purpose(from: said.isEmpty ? soul : said), notes: [], soul: soul))
                if found.count >= mostProfiles { return found }
            }
        }
        return found
    }

    /// Claude Code's subagents: the ones every project has, then `project`'s own.
    static func claudeAgents(in folder: URL = claudeAgentsFolder, project: String? = nil) -> [Found] {
        var folders = [folder]
        if let project, !project.isEmpty {
            folders.append(URL(fileURLWithPath: project).appendingPathComponent(".claude/agents", isDirectory: true))
        }
        return fileAgents(in: folders, app: claudeCode, named: true)
    }

    static func openCodeAgents(in folders: [URL] = openCodeAgentFolders) -> [Found] {
        fileAgents(in: folders, app: openCode, named: false)
    }

    /// Every agent found on this Mac that could be brought over. Reads files: call it off the main thread.
    static func everything(project: String?) -> [Found] {
        hermes() + claudeAgents(project: project) + openCodeAgents()
    }
}
#endif
