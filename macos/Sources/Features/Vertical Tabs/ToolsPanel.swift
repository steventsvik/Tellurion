#if os(macOS)
import SwiftUI

/// The "Tools" button: every tool by name, with what it's for and its shortcut, including
/// the ones that have no icon of their own. It carries a wrench so it reads as the place
/// tools are kept, in each of the three places it sits.
struct ToolsButton: View {
    /// Weak: the title bar outlives its closed window's content, so a button there that held the
    /// tab's controller kept the tab, its terminal and whatever ran in it going after it closed.
    weak var owner: BaseTerminalController?
    @Binding var condensed: Bool
    /// In the sidebar's rail: an icon like the rail's others, in place of the worded button.
    var rail = false
    /// In the window's title bar: worded and quiet, like the chips beside it.
    var titleBar = false
    @State private var open = false
    @State private var hovering = false

    /// The mark every form of the button carries.
    static let symbol = "wrench.and.screwdriver.fill"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
        let lit = open || hovering
        Button { open.toggle() } label: {
            if titleBar {
                HStack(spacing: 5) {
                    Image(systemName: Self.symbol).font(.system(size: 10, weight: .semibold))
                    Text("Tools").font(Tellurion.font(.caption, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                        .foregroundColor(Tellurion.muted)
                }
                .foregroundColor(lit ? Tellurion.text : Tellurion.text.opacity(0.82))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(shape.fill(Tellurion.text.opacity(open ? 0.14 : hovering ? 0.1 : 0.06)))
                .overlay(shape.strokeBorder(Tellurion.text.opacity(lit ? 0.22 : 0.1), lineWidth: 1))
                .contentShape(Rectangle())
            } else if rail {
                Image(systemName: Self.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(lit ? Tellurion.text : Tellurion.text.opacity(0.82))
                    .frame(width: 30, height: 30)
                    .background(shape.fill(Tellurion.text.opacity(open ? 0.14 : hovering ? 0.1 : 0.06)))
                    .overlay(shape.strokeBorder(Tellurion.text.opacity(lit ? 0.22 : 0.1), lineWidth: 1))
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 5) {
                    Image(systemName: Self.symbol).font(.system(size: 11, weight: .semibold))
                    Text("Tools").font(Tellurion.font(.label, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                        .foregroundColor(Tellurion.muted)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .fixedSize()
                .foregroundColor(lit ? Tellurion.text : Tellurion.text.opacity(0.85))
                .padding(.horizontal, 8)
                .frame(minHeight: 28)
                .background(shape.fill(lit ? Tellurion.raised : Tellurion.panel))
                .overlay(shape.strokeBorder(lit ? Tellurion.lineStrong : Tellurion.line, lineWidth: 1))
                .contentShape(shape)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: lit)
        .help(rail || titleBar ? "Tools: every tool, with its shortcut, and the sidebar's options" : "Tools: every tool, with its shortcut")
        .accessibilityLabel("Tools")
#if TELLURION_TEST_HOOKS
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsTestSupport.showOverlay)) { _ in
            if VerticalTabsTestSupport.overlayMode == (titleBar ? "titletools" : "tools"), owner?.window?.isKeyWindow ?? false { open = true }
        }
#endif
        .popover(isPresented: $open, arrowEdge: rail ? .trailing : .bottom) {
            if let owner {
                ToolsPanel(owner: owner, condensed: $condensed) { action in
                    open = false
                    // After the popover closes, so a window it opens comes to the front.
                    DispatchQueue.main.async(execute: action)
                }
            }
        }
    }
}

private struct ToolsPanel: View {
    let owner: BaseTerminalController
    @Binding var condensed: Bool
    let run: (@escaping () -> Void) -> Void
    @ObservedObject private var settings = TellurionSettings.shared
    @State private var query = ""
    @FocusState private var searching: Bool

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

        // Beside the terminal: what opens in this tab.
        if !hermes {
            add(.editor, PixelIcon.code.symbol, "Code editor", "Watch the agent edit, live") { EditorPanel.shared.toggle(from: owner) }
            add(.visualFix, PixelIcon.target.symbol, "Visual Fix", "Point at your app, have it changed") { VisualFixPanel.shared.toggle(owner) }
            add(.commandHistory, "list.bullet.rectangle", "Command history", "Every command with its output") { CommandBlocksPanel.shared.toggle(owner) }
        }
        add(.review, "sidebar.right", "Review pane", "This turn's changes, beside the terminal") { ReviewPane.shared.toggle(owner) }
        add(.simulator, "iphone", "Simulator pane", "The project's iOS Simulator, beside the terminal") { SimulatorPane.shared.toggle(owner) }
        section("This tab", ToolsTint.tab)

        // Starting agents and watching them work.
        add(.missionControl, PixelIcon.grid.symbol, "Mission Control", "Every agent as a live card", MissionControl.toggle)
        add(.orchestrator, "point.3.connected.trianglepath.dotted", "Orchestrator", "One command for this project's agents") {
            ClassicOrchestrators.show(from: owner)
        }
        if !hermes {
            add(.races, "flag.checkered.2.crossed", "Agent races", "One task, several agents, keep the best") { AgentRaces.showSetup(from: owner) }
            add(.nightShift, "moon.stars", "Night shift", "A list of tasks, worked through while you're away") { NightShiftWindow.show(folder: pwd) }
            add(.scheduled, "person.2", "Agents", "Standing agents with a purpose and a memory") { StandingAgentsWindow.show(folder: pwd) }
            add(.scheduled, "calendar.badge.clock", "Scheduled tasks", "Agents started by the clock or by GitHub") { ScheduledWindow.show(folder: pwd) }
        }
        section("Run agents", ToolsTint.agents)

        // What's waiting on you.
        if !hermes {
            add(.inbox, "tray", "Inbox", "Issues and reviews waiting on you", IssueInboxWindow.show)
        }
        add(.review, PixelIcon.inbox.symbol, "Review changes", "Each agent's finished work", ReviewInbox.toggle)
        add(.checks, "checkmark.seal", "Checks", "Done means the project's check passed") { ProjectChecksWindow.show(folder: pwd) }
        section("Review", ToolsTint.review)

        // What already happened.
        add(.activity, PixelIcon.chart.symbol, "Agent activity", "Time, prompts, files and tokens", ActivityDashboard.toggle)
        add(.sessionSearch, "magnifyingglass", "Search sessions", "Find a prompt, message, command or file", SessionSearch.toggle)
        add(.journal, "book.closed", "Journal", "Everything that has happened, and a briefing from it", JournalWindow.show)
        section("History", ToolsTint.history)

        // What agents may do, and tests of what they built.
        add(.flightRules, "airplane", "Flight rules", "What every agent may do without asking", FlightRulesWindow.show)
        add(.budgets, "dollarsign.circle", "Budgets", "What a session may use before it stops", BudgetsWindow.show)
        add(.pentest, "exclamationmark.shield", "ARTEX Pentest", "Autonomous security tests of your own targets") {
            ArtexPentestWindow.show()
        }
        section("Limits and security", ToolsTint.security)

        add(.localhost, PixelIcon.globe.symbol, "Localhost", "Dev servers your agents started", LocalhostManager.toggle)
        add(.skills, PixelIcon.skills.symbol, "Skills", "Installed skills, updates, trending") { SkillsWindow.show(folder: pwd) }
        add(.dreams, "moon.stars", "Dream mode", "What to change in how you and your agents work") { DreamWindow.show(folder: pwd) }
        if pwd != nil {
            add(.memory, PixelIcon.memory.symbol, "Project memory", "What your agents remember here") { MemoryWindow.show(folder: pwd) }
        }
        add(.environment, PixelIcon.environment.symbol, "Environment", "Tool versions, containers, models") { EnvironmentWindow.show(folder: pwd) }
        section("Project", ToolsTint.project)

        add(.background, "gauge.with.dots.needle.67percent", "Background processes", "Servers and agents left running", HousekeepingWindow.show)
        add(.phone, PixelIcon.phone.symbol, "Phone", "Your terminal on your phone, paired devices", PhoneSetup.show)
        add(.localModels, "cpu", "Local models", "Models on this Mac or on Venice", LocalModelsWindow.show)
        add(.modelLab, "flask", "Model lab", "Teach a model your examples, or train one from nothing") { ModelLabWindow.show(folder: pwd) }
        add(.experiments, "chart.line.downtrend.xyaxis", "Experiment lab", "Improve one number, one attempt at a time") { ExperimentWindow.show(folder: pwd) }
        add(.studio, "paintbrush.pointed", "Creation studio", "Make pictures, 3D scenes, films and sound") { StudioWindow.show() }
        section("This Mac", ToolsTint.mac)

        let condense = condensed
        group = [
            Tool(feature: nil, symbol: PixelIcon.layout.symbol, title: "Layout",
                 detail: "Move the tabs, terminal and panels around", action: LayoutWindow.show),
            Tool(feature: nil, symbol: PixelIcon.design.symbol, title: "Design",
                 detail: "Templates, your own colors and logo", action: DesignWindow.show),
        ]
        group.append(Tool(feature: nil, symbol: (condense ? PixelIcon.expand : .condense).symbol,
                          title: condense ? "Expand view" : "Condense view",
                          detail: condense ? "Show agent details on each tab" : "One line per tab") { condensed.toggle() })
        group.append(Tool(feature: nil, symbol: "gearshape", title: "Settings", detail: "Turn tools on or off",
                          shortcut: "⌃⌘,", action: TellurionSettingsWindow.show))
        section("View", ToolsTint.view)
        return all
    }

    /// The groups with only the tools the search asks for; all of them when it's empty.
    private var shown: [Section] {
        let words = ToolsPanelSize.words(query)
        guard !words.isEmpty else { return sections }
        return sections.compactMap { section in
            let tools = section.tools.filter { ToolsPanelSize.matches(words, title: $0.title, detail: $0.detail, group: section.title) }
            return tools.isEmpty ? nil : Section(title: section.title, tools: tools, tint: section.tint)
        }
    }

    var body: some View {
        let sections = shown
        let screen = (owner.window?.screen ?? NSScreen.main)?.visibleFrame.height
        let counts = sections.map(\.tools.count)
        let first = ToolsPanelSize.split(counts)
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundColor(Tellurion.muted)
                TextField("Find a tool", text: $query)
                    .textFieldStyle(.plain)
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.text)
                    .focused($searching)
                    .onSubmit { if let tool = sections.first?.tools.first { run(tool.action) } }
                if !query.isEmpty {
                    Text("↩ opens the first").font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: ToolsPanelSize.search - 8)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.raised))
            .padding(.horizontal, 8).padding(.top, 8)
            ScrollView(.vertical, showsIndicators: true) {
                if sections.isEmpty {
                    Text("No tool is called that. A tool that's switched off is turned on in Settings.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        column(Array(sections.prefix(first)))
                        if first < sections.count {
                            Rectangle().fill(Tellurion.line).frame(width: 1).padding(.vertical, 8)
                            column(Array(sections.dropFirst(first)))
                        }
                    }
                }
            }
        }
        .frame(width: first < sections.count || sections.isEmpty ? ToolsPanelSize.column * 2 + 1 : ToolsPanelSize.column,
               height: ToolsPanelSize.height(columns: [Array(counts.prefix(first)), Array(counts.dropFirst(first))], screen: screen))
        .onAppear {
            searching = true
            // `TELLURION_TEST_TOOL=<title>`: choose that tool once the panel is open.
            guard let title = TestHooks.tool,
                  let tool = sections.flatMap(\.tools).first(where: { $0.title == title }) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { run(tool.action) }
        }
        .background(Tellurion.panel)
        .environment(\.colorScheme, .dark)
    }

    private func column(_ sections: [Section]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(sections) { section in
                Text(section.title)
                    .font(Tellurion.font(.caption, weight: .bold))
                    .foregroundColor(section.tint)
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
        .frame(width: ToolsPanelSize.column, alignment: .topLeading)
    }
}

#if TELLURION_TEST_HOOKS
/// Test-only: the Tools panel and its button drawn into a PNG without opening anything, for
/// the demo script's `toolspanel` and `toolsbuttons` lines.
enum ToolsPanelSnapshot {
    @MainActor
    static func write(owner: BaseTerminalController, to path: String) -> Bool {
        draw(ToolsPanel(owner: owner, condensed: .constant(false)) { _ in }, to: path)
    }

    /// The button's three forms side by side (title bar, rail, sidebar), for the
    /// `toolsbuttons` line.
    @MainActor
    static func writeButtons(owner: BaseTerminalController, to path: String) -> Bool {
        draw(HStack(spacing: 24) {
            ToolsButton(owner: owner, condensed: .constant(false), titleBar: true)
            ToolsButton(owner: owner, condensed: .constant(false), rail: true)
            ToolsButton(owner: owner, condensed: .constant(false))
        }
        .padding(20)
        .background(Tellurion.panel)
        .environment(\.colorScheme, .dark), to: path)
    }

    @MainActor
    private static func draw(_ view: some View, to path: String) -> Bool {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }
}
#endif

/// How the tools panel is laid out: its groups in two columns under a search box.
enum ToolsPanelSize {
    /// A row with its spacing, a group's heading, the search box and a column's width.
    static let row: CGFloat = 33
    static let heading: CGFloat = 27
    static let search: CGFloat = 44
    static let column: CGFloat = 286

    /// How tall a column of groups with these many tools each is.
    static func tall(_ groups: [Int]) -> CGFloat {
        CGFloat(groups.reduce(0, +)) * row + CGFloat(groups.count) * heading
    }

    /// How many of the groups go in the first column: the split that leaves the two columns
    /// nearest the same height, the first the taller when they can't be equal. A short list
    /// (six tools or fewer, as a search leaves) stays in one column.
    static func split(_ groups: [Int]) -> Int {
        guard groups.count > 1, groups.reduce(0, +) > 6 else { return groups.count }
        var best = groups.count
        var gap = CGFloat.greatestFiniteMagnitude
        for count in 1..<groups.count {
            let left = tall(Array(groups.prefix(count))), right = tall(Array(groups.dropFirst(count)))
            if left >= right, left - right < gap {
                gap = left - right
                best = count
            }
        }
        return best
    }

    /// The panel's height with everything showing, up to the most of the screen it may
    /// take: past that it scrolls, so the panel never runs off the display.
    static func height(columns: [[Int]], screen: CGFloat?) -> CGFloat {
        let wanted = max((columns.map(tall).max() ?? 0) + 14, 60) + search
        let most = max(((screen ?? 800) * 0.82).rounded(), 260)
        return min(wanted, most)
    }

    /// What was typed in the search box, as lowercased words.
    static func words(_ query: String) -> [String] {
        query.lowercased().split(separator: " ").map(String.init)
    }

    /// Whether a tool answers a search: every word typed is in its name, its line of
    /// description or its group's name.
    static func matches(_ words: [String], title: String, detail: String, group: String) -> Bool {
        let text = (title + " " + detail + " " + group).lowercased()
        return words.allSatisfy { text.contains($0) }
    }
}

/// A colour for each group of tools, on its heading and its tools' icons, so the list reads
/// by kind at a glance. Each is a different hue (one warm one, not several), soft enough to
/// sit on the panel in any design; the names stay in the text colour.
enum ToolsTint {
    static let tab = Color(red: 0.55, green: 0.76, blue: 1.0)
    static let agents = Color(red: 0.76, green: 0.68, blue: 1.0)
    static let review = Color(red: 0.52, green: 0.86, blue: 0.62)
    static let history = Color(red: 0.42, green: 0.84, blue: 0.86)
    static let security = Color(red: 1.0, green: 0.60, blue: 0.60)
    static let project = Color(red: 0.98, green: 0.76, blue: 0.46)
    static let mac = Color(red: 0.96, green: 0.62, blue: 0.86)
    static let view = Color(red: 0.78, green: 0.80, blue: 0.84)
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
                // The icon alone carries the group's colour; a box and border round every
                // one made a long group a wall of a single colour.
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 22, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Tellurion.font(.label, weight: .semibold))
                        .foregroundColor(Tellurion.text)
                    Text(detail).font(Tellurion.font(.micro)).foregroundColor(Tellurion.text.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let shortcut {
                    Text(shortcut).font(Tellurion.mono(.micro)).foregroundColor(Tellurion.text.opacity(0.5))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(hovering ? Tellurion.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackStyle())
        .onHover { hovering = $0 }
        .help(detail)
    }
}
#endif
