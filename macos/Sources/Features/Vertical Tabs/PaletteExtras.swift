#if os(macOS)
import AppKit
import SwiftUI

/// Tellurion's additions to the command palette (⌘P / ⌘⇧P): agents waiting on the
/// user, new sessions, and the sidebar, editor and usage toggles. Tabs already appear as
/// Ghostty's own "Focus:" entries; `agentBadge` adds each one's agent status.
enum PaletteExtras {
    /// Agents waiting for permission or an answer, shown first so they're one Enter away.
    /// `short` names the project in place of the tab's whole path.
    static func waitingOptions(short: Bool = false) -> [CommandOption] {
        TerminalWindows.all.flatMap { controller in
            controller.surfaceTree.compactMap { surface -> CommandOption? in
                guard let info = VerticalTabsAgents.shared.info(for: surface),
                      AgentAlerts.isWaiting(info.activity) else { return nil }
                let tab = TerminalWindows.title(of: surface, in: controller)
                    ?? (short ? surface.pwd.map { ProjectPath.displayName(LocalhostProject(folder: $0).root) } : surface.pwd?.abbreviatedPath)
                return CommandOption(
                    title: "Answer \(info.name): \(info.detail ?? info.activity.label)",
                    subtitle: [tab, info.task].compactMap { $0 }.joined(separator: " · "),
                    leadingIcon: info.activity == .needsPermission ? "hand.raised.fill" : "questionmark.bubble.fill",
                    leadingColor: info.kind.brandColor,
                    badge: info.activity.label,
                    emphasis: true
                ) {
                    NotificationCenter.default.post(name: Ghostty.Notification.ghosttyPresentTerminal, object: surface)
                }
            }
        }
    }

    /// The jump box: what waits on you, then every other session (the one you're in last),
    /// then the tools. In that order, so the likeliest place is the nearest.
    static func jumpOptions(from current: Ghostty.SurfaceView) -> [CommandOption] {
        var sessions: [CommandOption] = []
        var here: [CommandOption] = []
        var beside: [CommandOption] = []
        let currentController = current.window?.windowController as? BaseTerminalController
        for controller in TerminalWindows.all {
            for surface in controller.surfaceTree {
                let info = VerticalTabsAgents.shared.info(for: surface)
                if let info, AgentAlerts.isWaiting(info.activity) { continue }
                let project = surface.pwd.map { ProjectPath.displayName(LocalhostProject(folder: $0).root) }
                let branch = VerticalTabsGit.shared.info(for: surface.pwd)?.branch
                let title = TerminalWindows.title(of: surface, in: controller) ?? info?.task
                    ?? (surface.title.isEmpty ? "Terminal" : surface.title)
                let option = CommandOption(
                    title: title,
                    subtitle: [project, branch, surface === current ? "you are here" : nil].compactMap { $0 }.joined(separator: " · "),
                    leadingIcon: info == nil ? "terminal" : "sparkle",
                    leadingColor: info?.kind.brandColor,
                    badge: agentBadge(for: surface),
                    sortKey: ObjectIdentifier(surface)
                ) {
                    NotificationCenter.default.post(name: Ghostty.Notification.ghosttyPresentTerminal, object: surface)
                }
                if surface === current { here.append(option) } else { sessions.append(option) }
                // A session in another tab can come here, beside this one.
                if controller !== currentController, let currentController {
                    beside.append(CommandOption(
                        title: "Open beside: \(title)",
                        subtitle: [project, branch].compactMap { $0 }.joined(separator: " · "),
                        leadingIcon: "rectangle.split.2x1",
                        leadingColor: info?.kind.brandColor,
                        sortKey: ObjectIdentifier(surface)
                    ) { [weak currentController] in
                        currentController?.openBeside(surface)
                    })
                }
            }
        }
        return waitingOptions(short: true) + sessions + here + toolOptions(from: current) + beside
    }

    /// The tools a jump can open, each under its own name.
    private static func toolOptions(from current: Ghostty.SurfaceView) -> [CommandOption] {
        struct Tool { let title: String; var words: String?; let icon: String; let keys: [String]?; let feature: TellurionFeature?; let open: () -> Void }
        let owner = TerminalWindows.controller(of: current.window)
        let tools: [Tool] = [
            Tool(title: "Review Changes", icon: "checklist", keys: ["⌃", "⌘", "I"], feature: .review) { ReviewInbox.toggle() },
            Tool(title: "Mission Control", icon: "square.grid.2x2", keys: ["⌃", "⌘", "M"], feature: .missionControl) { MissionControl.toggle() },
            Tool(title: "Code Editor", icon: "chevron.left.forwardslash.chevron.right", keys: ["⌃", "⌘", "E"], feature: .editor) {
                if let owner { EditorPanel.shared.show(from: owner, folder: current.pwd) }
            },
            Tool(title: "Search Sessions", icon: "magnifyingglass", keys: nil, feature: .sessionSearch) { SessionSearch.toggle() },
            Tool(title: "Agent Activity", icon: "chart.bar", keys: ["⌃", "⌘", "A"], feature: .activity) { ActivityDashboard.toggle() },
            Tool(title: "Localhost Manager", icon: "globe", keys: ["⌃", "⌘", "L"], feature: .localhost) { LocalhostManager.toggle() },
            Tool(title: "Teams", words: "Managers (orchestrators) and the agents they run", icon: "point.3.connected.trianglepath.dotted", keys: ["⌃", "⌘", "O"], feature: .orchestrator) {
                ClassicOrchestrators.toggleForFrontTab()
            },
            Tool(title: "Decepticon", icon: "shield.lefthalf.filled", keys: nil, feature: .decepticon) { DecepticonWindow.show() },
        ]
        return tools.filter { $0.feature.map(TellurionSettings.isOn) ?? true }.map { tool in
            CommandOption(title: tool.title, subtitle: "Tool", description: tool.words, symbols: tool.keys, leadingIcon: tool.icon, action: tool.open)
        }
    }

    /// New sessions and Tellurion's own view toggles. Sorted in with Ghostty's commands.
    static func commandOptions(for surfaceView: Ghostty.SurfaceView) -> [CommandOption] {
        var options: [CommandOption] = []
        if let owner = TerminalWindows.controller(of: surfaceView.window) {
            for kind in NewSessionKind.allCases {
                options.append(CommandOption(
                    title: "New Session: \(kind.title)",
                    description: owner is BoardController ? "Open a new tile running \(kind.title)" : "Open a new tab running \(kind.title)",
                    leadingIcon: kind == .terminal ? "terminal" : "plus.bubble",
                    leadingColor: kind.agent?.brandColor
                ) {
                    kind.open(from: owner)
                })
            }
            for kind in DockerSessionKind.allCases {
                options.append(CommandOption(
                    title: "New Isolated Session: \(kind.title)",
                    subtitle: "Docker · \(kind.detail)",
                    description: owner is BoardController ? "Open a new tile in a throwaway Docker container" : "Open a new tab in a throwaway Docker container",
                    leadingIcon: "shippingbox",
                    leadingColor: kind.agent?.brandColor
                ) {
                    DockerSessions.open(kind, from: owner)
                })
            }
            if surfaceView.pwd != nil && !HermesSessions.shared.isHermes(owner) {
                options.append(CommandOption(
                    title: "Hand Off…",
                    description: "Pass this pane's work to another agent, new or running, with its context",
                    leadingIcon: "arrow.triangle.branch"
                ) {
                    AgentHandoff.showWindow(from: surfaceView, in: owner)
                })
                if VerticalTabsAgents.shared.info(for: surfaceView) != nil {
                    options.append(CommandOption(
                        title: "Start a Review Loop…",
                        description: "Another agent reviews this one's work in rounds until it approves",
                        leadingIcon: "arrow.triangle.2.circlepath"
                    ) {
                        PipelineSetup.show(writer: surfaceView, in: owner)
                    })
                }
                for mode in AgentHandoff.Mode.allCases {
                    for target in AgentHandoff.targets {
                        options.append(CommandOption(
                            title: "Hand Off: \(AgentHandoff.title(mode, target))",
                            description: "Open \(target.displayName) beside this pane: \(mode.detail.lowercased())",
                            leadingIcon: "arrow.triangle.branch",
                            leadingColor: target.brandColor
                        ) {
                            AgentHandoff.handOff(from: surfaceView, in: owner, to: target, mode: mode)
                        })
                    }
                }
                if TellurionSettings.isOn(.races) { options.append(CommandOption(
                    title: "Race Agents…",
                    description: "Give the same task to several agents in separate copies and keep the best",
                    symbols: ["⌃", "⌘", "R"],
                    leadingIcon: "flag.checkered.2.crossed"
                ) {
                    AgentRaces.showSetup(from: owner)
                }) }
                if TellurionSettings.isOn(.races) { options.append(CommandOption(
                    title: "Race Scoreboard",
                    description: "Which agent's work you kept, by project and kind of task",
                    leadingIcon: "chart.bar"
                ) {
                    AgentRaceScores.showScoreboard()
                }) }
            }
            if TellurionSettings.isOn(.memory), let pwd = surfaceView.pwd {
                options.append(CommandOption(
                    title: "Project Memory",
                    description: "What Claude Code and Codex remember about this project, to read, edit or delete",
                    symbols: ["⌃", "⌘", "Y"],
                    leadingIcon: "brain"
                ) {
                    MemoryWindow.show(folder: pwd)
                })
            }
            if let night = NightShiftWindow.paletteOption(folder: surfaceView.pwd) { options.append(night) }
            if let scheduled = ScheduledWindow.paletteOption(folder: surfaceView.pwd) { options.append(scheduled) }
            if let inbox = IssueInboxWindow.paletteOption() { options.append(inbox) }
            if let journal = JournalWindow.paletteOption() { options.append(journal) }
            if let agents = StandingAgentsWindow.paletteOption(folder: surfaceView.pwd) { options.append(agents) }
            if let lab = ModelLabWindow.paletteOption(folder: surfaceView.pwd) { options.append(lab) }
            if let lab = ExperimentWindow.paletteOption(folder: surfaceView.pwd) { options.append(lab) }
            if let dreams = DreamWindow.paletteOption(folder: surfaceView.pwd) { options.append(dreams) }
            if let studio = StudioWindow.paletteOption() { options.append(studio) }
            if TellurionSettings.isOn(.checks) { options.append(ProjectChecksWindow.paletteOption(folder: surfaceView.pwd)) }
            if let proofs = ProofsWindow.paletteOption() { options.append(proofs) }
            if TellurionSettings.isOn(.skills) {
                options.append(CommandOption(
                    title: "Skills",
                    description: "Every skill your agents have installed, updates, and what's trending on skills.sh",
                    symbols: ["⌃", "⌘", "U"],
                    leadingIcon: "puzzlepiece.extension"
                ) {
                    SkillsWindow.show(folder: surfaceView.pwd)
                })
            }
            if TellurionSettings.isOn(.environment) {
                options.append(CommandOption(
                    title: "Environment",
                    description: "This folder's tool versions and variables, your containers, and local models",
                    symbols: ["⌃", "⌘", "N"],
                    leadingIcon: "shippingbox"
                ) {
                    EnvironmentWindow.show(folder: surfaceView.pwd)
                })
            }
            if !HermesSessions.shared.isHermes(owner), !(owner is BoardController), TellurionSettings.isOn(.editor) {
                options.append(CommandOption(
                    title: "Toggle Code Editor",
                    description: "Show or hide this tab's code editor",
                    symbols: ["⌃", "⌘", "E"],
                    leadingIcon: "chevron.left.forwardslash.chevron.right"
                ) {
                    SidebarPages.besideTerminal(isOpen: EditorPanel.shared.isVisible(owner)) { EditorPanel.shared.toggle(from: owner) }
                })
            }
            if !HermesSessions.shared.isHermes(owner), TellurionSettings.isOn(.visualFix) {
                options.append(CommandOption(
                    title: "Visual Fix",
                    description: "Point at anything in your running app and have the agent change it",
                    symbols: ["⌃", "⌘", "V"],
                    leadingIcon: "scope"
                ) {
                    SidebarPages.besideTerminal(isOpen: VisualFixPanel.shared.isVisible(owner)) { VisualFixPanel.shared.toggle(owner) }
                })
            }
        }
        options += AgentBudgets.paletteOptions(for: surfaceView)
        if let rules = FlightRulesWindow.paletteOption() { options.append(rules) }
        options.append(CommandOption(
            title: "Toggle Aurora",
            description: "The light behind the terminal that follows your agents",
            leadingIcon: "sparkles"
        ) {
            let defaults = UserDefaults.standard
            defaults.set(!(defaults.object(forKey: AgentAurora.enabledKey) as? Bool ?? false), forKey: AgentAurora.enabledKey)
        })
        if TellurionSettings.isOn(.sessionSearch) { options.append(SessionSearch.paletteOption) }
        if TellurionSettings.isOn(.background) { options.append(CommandOption(
            title: "Background Processes",
            description: "Dev servers, VMs, agents and more left running; close what's stale",
            symbols: ["⌃", "⌘", "K"],
            leadingIcon: "gauge.with.dots.needle.67percent"
        ) {
            HousekeepingWindow.show()
        }) }
        if let worktrees = AgentWorktreesWindow.paletteOption() { options.append(worktrees) }
        if let board = TerminalWindows.controller(of: surfaceView.window) as? BoardController {
            options.append(CommandOption(
                title: "Agent Map",
                description: "Where this project's agents are working, file by file",
                symbols: ["⌥", "⌘", "M"],
                leadingIcon: "map"
            ) { [weak board] in
                board?.showAgentMap()
            })
            if TellurionSettings.isOn(.orchestrator) { options.append(CommandOption(
                title: "Teams",
                description: BoardOrchestratorsPage.summary,
                symbols: ["⌃", "⌘", "O"],
                leadingIcon: "point.3.connected.trianglepath.dotted"
            ) { ClassicOrchestrators.toggleForFrontTab() }) }
        }
        if TellurionSettings.isOn(.missionControl) { options.append(CommandOption(
            title: "Mission Control",
            description: "Every agent at a glance",
            symbols: ["⌃", "⌘", "M"],
            leadingIcon: "square.grid.2x2"
        ) {
            MissionControl.toggle()
        }) }
        if TellurionSettings.isOn(.orchestrator),
           let tab = TerminalWindows.controller(of: surfaceView.window) as? TerminalController { options.append(CommandOption(
            title: "Teams",
            description: "Your managers (orchestrators): tell one what you want, and it splits the work between its agents and follows up",
            symbols: ["⌃", "⌘", "O"],
            leadingIcon: "point.3.connected.trianglepath.dotted"
        ) { [weak tab] in
            ClassicOrchestrators.show(from: tab)
        }) }
        options.append(CommandOption(
            title: "Toggle Vertical Tabs",
            description: "Show or hide the sidebar",
            symbols: ["⌃", "⌘", "S"],
            leadingIcon: "sidebar.left"
        ) {
            VerticalTabsMenu.shared.toggle(nil)
        })
        // Layout arranges a window of tabs; a board has Auto Layout on the board itself.
        if !(TerminalWindows.controller(of: surfaceView.window) is BoardController) { options.append(CommandOption(
            title: "Layout…",
            description: "Arrange the window: drag the tabs, terminal, editor and panels into place",
            leadingIcon: PixelIcon.layout.symbol
        ) {
            LayoutWindow.show()
        }) }
        options.append(CommandOption(
            title: "Design…",
            description: "Terminal colors, chrome, font, window and logo: twenty templates or your own",
            leadingIcon: PixelIcon.design.symbol
        ) {
            DesignWindow.show()
        })
        options.append(CommandOption(
            title: "Tellurion Settings",
            description: "Features, animation and the sidebar",
            symbols: ["⌃", "⌘", ","],
            leadingIcon: "gearshape"
        ) {
            TellurionSettingsWindow.show()
        })
        options.append(CommandOption(
            title: "Check Setup",
            description: "Whether agent status is set up and working, with fixes",
            leadingIcon: "stethoscope"
        ) {
            SetupCheckWindow.show()
        })
        options.append(CommandOption(
            title: "Keyboard Shortcuts",
            description: "Every ⌃⌘ shortcut (or hold ⌃⌘ for a moment)",
            symbols: ["⌃", "⌘", "/"],
            leadingIcon: "keyboard"
        ) {
            ShortcutSheet.shared.show(sticky: true)
        })
        let showsPercent = UserDefaults.standard.bool(forKey: UsagePanel.showsPercentKey)
        if TellurionSettings.isOn(.usage) { options.append(CommandOption(
            title: showsPercent ? "Usage: Hide Percentages" : "Usage: Show Percentages",
            description: "Switch the sidebar's usage rings between graph and numbers",
            leadingIcon: "chart.pie"
        ) {
            UserDefaults.standard.set(!showsPercent, forKey: UsagePanel.showsPercentKey)
        }) }
        return options
    }

    /// The pane's agent and what it's doing, for its "Focus:" entry.
    static func agentBadge(for surface: Ghostty.SurfaceView) -> String? {
        guard let info = VerticalTabsAgents.shared.info(for: surface), info.kind != .hermes else { return nil }
        return info.activity == .ready ? info.name : "\(info.name) · \(info.activity.label)"
    }
}
#endif
