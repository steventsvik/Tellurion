#if os(macOS)
import SwiftUI

/// The sidebar's "Tools" button: every tool by name, with what it's for and its shortcut,
/// including the ones that don't fit as icons in the header.
struct ToolsButton: View {
    let owner: BaseTerminalController
    @Binding var condensed: Bool
    /// In the sidebar's rail: an icon like the rail's others, in place of the worded button.
    var rail = false
    /// In the window's title bar: worded and quiet, like the chips beside it.
    var titleBar = false
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
        let lit = open || hovering
        Button { open.toggle() } label: {
            if titleBar {
                HStack(spacing: 4) {
                    Text("Tools").font(Tellurion.font(.caption, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                }
                .foregroundColor(lit ? Tellurion.text : Tellurion.muted)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(shape.fill(open ? Tellurion.text.opacity(0.1) : hovering ? Tellurion.text.opacity(0.05) : .clear))
                .contentShape(Rectangle())
            } else if rail {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundColor(lit ? Tellurion.text : Tellurion.muted)
                    .frame(width: 30, height: 30)
                    .background(shape.fill(open ? Tellurion.text.opacity(0.1) : hovering ? Tellurion.text.opacity(0.05) : .clear))
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 3) {
                    Text("Tools").font(Tellurion.font(.label, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .fixedSize()
                .foregroundColor(lit ? Tellurion.gold : Tellurion.text.opacity(0.85))
                .padding(.horizontal, 7)
                .frame(minHeight: 28)
                .background(shape.fill(lit ? Tellurion.raised : Tellurion.panel))
                .overlay(shape.strokeBorder(lit ? Tellurion.gold.opacity(0.55) : Tellurion.line, lineWidth: 1))
                .contentShape(shape)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: lit)
        .help(rail || titleBar ? "Every tool, with its shortcut, and the sidebar's options" : "Every tool, with its shortcut")
        .accessibilityLabel("Tools")
#if TELLURION_TEST_HOOKS
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsTestSupport.showOverlay)) { _ in
            if VerticalTabsTestSupport.overlayMode == (titleBar ? "titletools" : "tools"), owner.window?.isKeyWindow ?? false { open = true }
        }
#endif
        .popover(isPresented: $open, arrowEdge: rail ? .trailing : .bottom) {
            ToolsPanel(owner: owner, condensed: $condensed) { action in
                open = false
                // After the popover closes, so a window it opens comes to the front.
                DispatchQueue.main.async(execute: action)
            }
        }
    }
}

private struct ToolsPanel: View {
    let owner: BaseTerminalController
    @Binding var condensed: Bool
    let run: (@escaping () -> Void) -> Void
    @ObservedObject private var settings = TellurionSettings.shared

    private struct Tool: Identifiable {
        let feature: TellurionFeature?
        let symbol: String
        let title: String
        let detail: String
        var shortcut: String?
        let action: () -> Void
        var id: String { title }
    }

    private struct Section: Identifiable {
        let title: String
        let tools: [Tool]
        let tint: Color
        var id: String { title }
    }

    /// The tools in groups; a group whose tools are all off isn't shown.
    private var sections: [Section] {
        let pwd = owner.focusedSurface?.pwd
        let hermes = HermesSessions.shared.isHermes(owner)
        let board = owner as? BoardController
        var group: [Tool] = []
        var all: [Section] = []
        func add(_ feature: TellurionFeature, _ symbol: String, _ title: String, _ detail: String,
                 _ action: @escaping () -> Void) {
            guard settings.isOn(feature) else { return }
            group.append(Tool(feature: feature, symbol: symbol, title: title, detail: detail,
                              shortcut: feature.shortcut.map { "⌃⌘" + $0 }, action: action))
        }
        func section(_ title: String, _ tint: Color) {
            if !group.isEmpty { all.append(Section(title: title, tools: group, tint: tint)) }
            group = []
        }

        if !hermes {
            if board == nil {
                add(.editor, PixelIcon.code.symbol, "Code editor", "Watch the agent edit, live") { EditorPanel.shared.toggle(from: owner) }
            }
            add(.visualFix, PixelIcon.target.symbol, "Visual Fix", "Point at your app, have it changed") { VisualFixPanel.shared.toggle(owner) }
            add(.commandHistory, "list.bullet.rectangle", "Command history", "Every command with its output") { CommandBlocksPanel.shared.toggle(owner) }
        }
        section(board == nil ? "This tab" : "This tile", ToolsTint.tab)

        if let board {
            group.append(Tool(feature: nil, symbol: "map", title: "Agent map", detail: "Where agents are working, file by file",
                              shortcut: "⌃⌘M") { [weak board] in board?.showAgentMap() })
        } else {
            add(.missionControl, PixelIcon.grid.symbol, "Mission Control", "Every agent as a live card", MissionControl.toggle)
        }
        if board == nil {
            add(.orchestrator, "point.3.connected.trianglepath.dotted", "Orchestrator", "One command for this project's agents") {
                ClassicOrchestrators.show(from: owner)
            }
        }
        if !hermes {
            add(.races, "flag.checkered.2.crossed", "Agent races", "One task, several agents, keep the best") { AgentRaces.showSetup(from: owner) }
            add(.nightShift, "moon.stars", "Night shift", "A list of tasks, worked through while you're away") { NightShiftWindow.show(folder: pwd) }
            add(.scheduled, "person.2", "Agents", "Standing agents with a purpose and a memory") { StandingAgentsWindow.show(folder: pwd) }
            add(.inbox, "tray", "Inbox", "Issues and reviews waiting on you", IssueInboxWindow.show)
            add(.scheduled, "calendar.badge.clock", "Scheduled tasks", "Agents started by the clock or by GitHub") { ScheduledWindow.show(folder: pwd) }
        }
        add(.review, PixelIcon.inbox.symbol, "Review changes", "Each agent's finished work", ReviewInbox.toggle)
        add(.review, "sidebar.right", "Review pane", "This turn's changes, beside the terminal") { ReviewPane.shared.toggle(owner) }
        add(.simulator, "iphone", "Simulator pane", "The project's iOS Simulator, beside the terminal") { SimulatorPane.shared.toggle(owner) }
        add(.checks, "checkmark.seal", "Checks", "Done means the project's check passed") { ProjectChecksWindow.show(folder: pwd) }
        add(.activity, PixelIcon.chart.symbol, "Agent activity", "Time, prompts, files and tokens", ActivityDashboard.toggle)
        add(.sessionSearch, "magnifyingglass", "Search sessions", "Find a prompt, message, command or file", SessionSearch.toggle)
        add(.journal, "book.closed", "Journal", "Everything that has happened, and a briefing from it", JournalWindow.show)
        add(.budgets, "dollarsign.circle", "Budgets", "What a session may use before it stops", BudgetsWindow.show)
        add(.flightRules, "airplane", "Flight rules", "What every agent may do without asking", FlightRulesWindow.show)
        section("Agents", ToolsTint.agents)

        add(.localhost, PixelIcon.globe.symbol, "Localhost", "Dev servers your agents started", LocalhostManager.toggle)
        add(.skills, PixelIcon.skills.symbol, "Skills", "Installed skills, updates, trending") { SkillsWindow.show(folder: pwd) }
        if pwd != nil {
            add(.memory, PixelIcon.memory.symbol, "Project memory", "What your agents remember here") { MemoryWindow.show(folder: pwd) }
        }
        add(.environment, PixelIcon.environment.symbol, "Environment", "Tool versions, containers, models") { EnvironmentWindow.show(folder: pwd) }
        section("Project", ToolsTint.project)

        add(.background, "gauge.with.dots.needle.67percent", "Background processes", "Servers and agents left running", HousekeepingWindow.show)
        add(.phone, PixelIcon.phone.symbol, "Phone", "Your terminal on your phone, paired devices", PhoneSetup.show)
        add(.localModels, "cpu", "Local models", "Models on this Mac or on Venice", LocalModelsWindow.show)
        add(.modelLab, "flask", "Model lab", "Teach a model your examples, or train one from nothing") { ModelLabWindow.show(folder: pwd) }
        section("This Mac", ToolsTint.mac)

        add(.pentest, "exclamationmark.shield", "ARTEX Pentest", "Autonomous security tests of your own targets") {
            ArtexPentestWindow.show()
        }
        section("Security", ToolsTint.security)

        let condense = condensed
        group = [
            Tool(feature: nil, symbol: PixelIcon.layout.symbol, title: "Layout",
                 detail: "Move the tabs, terminal and panels around", action: LayoutWindow.show),
            Tool(feature: nil, symbol: PixelIcon.design.symbol, title: "Design",
                 detail: "Templates, your own colors and logo", action: DesignWindow.show),
        ]
        // Boards list their tiles their own way.
        if !(owner is BoardController) {
            group.append(Tool(feature: nil, symbol: (condense ? PixelIcon.expand : .condense).symbol,
                              title: condense ? "Expand view" : "Condense view",
                              detail: condense ? "Show agent details on each tab" : "One line per tab") { condensed.toggle() })
        }
        group.append(Tool(feature: nil, symbol: "gearshape", title: "Settings", detail: "Turn tools on or off",
                          shortcut: "⌃⌘,", action: TellurionSettingsWindow.show))
        section("View", ToolsTint.view)
        return all
    }

    var body: some View {
        let sections = sections
        let screen = (owner.window?.screen ?? NSScreen.main)?.visibleFrame.height
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(sections) { section in
                    HStack(spacing: 6) {
                        Circle().fill(section.tint).frame(width: 6, height: 6)
                        Text(section.title)
                            .font(Tellurion.font(.caption, weight: .semibold))
                            .foregroundColor(Tellurion.muted)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, section.id == sections.first?.id ? 4 : 10)
                    .padding(.bottom, 3)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(section.tools) { tool in
                        ToolsPanelRow(symbol: tool.symbol, title: tool.title, detail: tool.detail,
                                      shortcut: tool.shortcut, tint: section.tint) { run(tool.action) }
                    }
                }
            }
            .padding(6)
        }
        .frame(width: 300, height: ToolsPanelSize.height(rows: sections.reduce(0) { $0 + $1.tools.count }, sections: sections.count, screen: screen))
        .onAppear {
            // `TELLURION_TEST_TOOL=<title>`: choose that tool once the panel is open.
            guard let title = TestHooks.tool,
                  let tool = sections.flatMap(\.tools).first(where: { $0.title == title }) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { run(tool.action) }
        }
        .background(Tellurion.panel)
        .environment(\.colorScheme, .dark)
    }
}

#if TELLURION_TEST_HOOKS
/// Test-only: the Tools panel drawn into a PNG without opening it, for the demo script's
/// `toolspanel` line.
enum ToolsPanelSnapshot {
    @MainActor
    static func write(owner: BaseTerminalController, to path: String) -> Bool {
        let host = NSHostingView(rootView: ToolsPanel(owner: owner, condensed: .constant(false)) { _ in })
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }
}
#endif

/// How tall the tools panel is.
enum ToolsPanelSize {
    /// A row with its spacing, and a group's heading.
    static let row: CGFloat = 33
    static let heading: CGFloat = 27

    /// The list's own height with everything showing, up to the most of the screen it may
    /// take: past that it scrolls, so the panel never runs off the display.
    static func height(rows: Int, sections: Int, screen: CGFloat?) -> CGFloat {
        let wanted = CGFloat(rows) * row + CGFloat(sections) * heading + 14
        let most = max(((screen ?? 800) * 0.72).rounded(), 260)
        return min(wanted, most)
    }
}

/// A light colour for each group of tools, so a long list reads by kind at a glance. Soft
/// enough to sit on the panel in any design; the names next to them still say what's what.
enum ToolsTint {
    static let tab = Color(red: 0.62, green: 0.78, blue: 0.98)
    static let agents = Color(red: 0.98, green: 0.80, blue: 0.52)
    static let project = Color(red: 0.62, green: 0.88, blue: 0.70)
    static let mac = Color(red: 0.80, green: 0.72, blue: 0.98)
    static let view = Color(red: 0.80, green: 0.82, blue: 0.86)
    static let security = Color(red: 0.98, green: 0.66, blue: 0.62)
}

private struct ToolsPanelRow: View {
    let symbol: String
    let title: String
    let detail: String
    var shortcut: String?
    var tint: Color = Tellurion.gold
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(tint.opacity(hovering ? 0.26 : 0.14)))
                    .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                        .strokeBorder(tint.opacity(hovering ? 0.7 : 0.28), lineWidth: 1))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Tellurion.font(.label, weight: .semibold))
                        .foregroundColor(hovering ? tint : Tellurion.text)
                    Text(detail).font(Tellurion.font(.micro)).foregroundColor(Tellurion.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let shortcut {
                    Text(shortcut).font(Tellurion.mono(.micro)).foregroundColor(Tellurion.dim)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(hovering ? Tellurion.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackStyle())
        .onHover { hovering = $0 }
    }
}
#endif
