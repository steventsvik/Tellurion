#if os(macOS)
import AppKit
import SwiftUI

/// What a right-click on an agent's sidebar row offers.
struct AgentRowMenu: View {
    let agent: ScheduledTask
    let folder: String?

    enum Item: Equatable {
        case chat, newChat, terminalChat, runNow, pause, resume, page, copyPath, showFolder, divider

        var title: String {
            switch self {
            case .chat: return "Chat"
            case .newChat: return "New Chat"
            case .terminalChat: return "Chat in a Terminal Tab"
            case .runNow: return "Run Now"
            case .pause: return "Pause Its Automation"
            case .resume: return "Resume Its Automation"
            case .page: return "Its Automations, Memory and Runs"
            case .copyPath: return "Copy Its Folder's Path"
            case .showFolder: return "Show Its Folder in Finder"
            case .divider: return ""
            }
        }
    }

    /// The items for an agent: only what it can do. `inPane`: it chats in the window, so a
    /// terminal chat and a new chat are choices; `talked`: there is a chat to start over from.
    static func items(for agent: ScheduledTask, inPane: Bool, talked: Bool) -> [Item] {
        var items: [Item] = [.chat]
        if inPane {
            if talked { items.append(.newChat) }
            // Some only chat in the window: there's no tried way to start them in a tab.
            if StartableAgent.named(agent.agent) != nil { items.append(.terminalChat) }
        }
        if agent.hasAutomation { items += [.divider, .runNow, agent.enabled ? .pause : .resume] }
        return items + [.divider, .page, .copyPath, .showFolder]
    }

    var body: some View {
        let model = ScheduledTasks.shared
        let inPane = AgentChats.inPane(agent)
        let items = Self.items(for: agent, inPane: inPane, talked: inPane && !AgentChats.shared.chat(for: agent).messages.isEmpty)
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            if item == .divider {
                Divider()
            } else {
                Button(item.title) {
                    switch item {
                    case .chat: model.chat(agent.id)
                    case .newChat:
                        AgentChats.shared.chat(for: agent).clear()
                        model.chat(agent.id)
                    case .terminalChat: model.chat(agent.id, inTab: true)
                    case .runNow: model.runNow(agent.id)
                    case .pause: model.setEnabled(false, for: agent.id)
                    case .resume: model.setEnabled(true, for: agent.id)
                    case .page: StandingAgentsWindow.show(folder: folder, agent: agent.id)
                    case .copyPath:
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(StandingAgents.folder(for: agent).path, forType: .string)
                    case .showFolder:
                        StandingAgents.prepare(agent)
                        NSWorkspace.shared.open(StandingAgents.folder(for: agent))
                    case .divider: break
                    }
                }
            }
        }
    }
}
#endif
