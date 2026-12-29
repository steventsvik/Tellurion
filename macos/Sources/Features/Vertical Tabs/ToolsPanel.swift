#if os(macOS)
import SwiftUI

/// The "Tools" button: what helps with the tab, the project, the Mac and the window you're on,
/// with a search that finds everything else in Tellurion too. It carries a wrench so it reads as the place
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
        .help(rail || titleBar ? "Tools: for the tab, project and window you're on, and a search of everything" : "Tools: for the tab, project and window you're on")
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
    @State var query = ""
    @FocusState private var searching: Bool

    private struct Tool: Identifiable {
        let feature: TellurionFeature?
        let symbol: String
        let title: String
        let detail: String
        var shortcut: String?
        /// Where it is, for a search's results that aren't kept in this list.
        var place: String?
        let action: () -> Void
        var id: String { title }
    }

    private struct Section: Identifiable {
        let title: String
        let tools: [Tool]
        let tint: Color
        var id: String { title }
    }

    /// A tool, if its feature is on. `keys`: the feature's shortcut opens this, not another of its tools.
    private func tool(_ feature: TellurionFeature, _ symbol: String, _ title: String, _ detail: String,
                      in place: String? = nil, keys: Bool = true, _ action: @escaping () -> Void) -> Tool? {
        guard settings.isOn(feature) else { return nil }
        return Tool(feature: feature, symbol: symbol, title: title, detail: detail,
                    shortcut: (keys ? feature.shortcut : nil).map { "⌃⌘" + $0 }, place: place, action: action)
    }

    /// The list: what helps with the tab, project, Mac and window you're on. A group whose tools
    /// are all off isn't shown. The big tools are pages on the sidebar, and what is set once is
    /// in Settings; `elsewhere` has those, for the search.
    private var sections: [Section] {
        let owner = owner
        let pwd = owner.focusedSurface?.pwd
        let hermes = HermesSessions.shared.isHermes(owner)
        let board = owner as? BoardController
        let tab = [
            hermes || board != nil ? nil : tool(.editor, PixelIcon.code.symbol, "Code editor", "Watch the agent edit, live") {
                SidebarPages.besideTerminal(isOpen: EditorPanel.shared.isVisible(owner)) { EditorPanel.shared.toggle(from: owner) }
            },
            hermes ? nil : tool(.visualFix, PixelIcon.target.symbol, "Visual Fix", "Point at your app, have it changed") {
                SidebarPages.besideTerminal(isOpen: VisualFixPanel.shared.isVisible(owner)) { VisualFixPanel.shared.toggle(owner) }
            },
            tool(.review, "sidebar.right", "Review pane", "This turn's changes, beside the terminal", keys: false) {
                SidebarPages.besideTerminal(isOpen: ReviewPane.shared.isVisible(owner)) { ReviewPane.shared.toggle(owner) }
            },
            hermes ? nil : tool(.commandHistory, "list.bullet.rectangle", "Command history", "Every command with its output") {
                SidebarPages.besideTerminal(isOpen: CommandBlocksPanel.shared.isVisible(owner)) { CommandBlocksPanel.shared.toggle(owner) }
            },
            tool(.simulator, "iphone", "Simulator pane", "The project's iOS Simulator, beside it") {
                SidebarPages.besideTerminal(isOpen: SimulatorPane.shared.isVisible(owner)) { SimulatorPane.shared.toggle(owner) }
            },
        ]
        let project = [
            tool(.localhost, PixelIcon.globe.symbol, "Localhost", "Dev servers your agents started", LocalhostManager.toggle),
            tool(.checks, "checkmark.seal", "Checks", "Done means the project's check passed") { ProjectChecksWindow.show(folder: pwd) },
            tool(.skills, PixelIcon.skills.symbol, "Skills", "Installed skills, updates, trending") { SkillsWindow.show(folder: pwd) },
            pwd == nil ? nil : tool(.memory, PixelIcon.memory.symbol, "Project memory", "What your agents remember here") { MemoryWindow.show(folder: pwd) },
            tool(.environment, PixelIcon.environment.symbol, "Environment", "Tool versions, containers, models") { EnvironmentWindow.show(folder: pwd) },
        ]
        let mac = [
            tool(.background, "gauge.with.dots.needle.67percent", "Background processes", "Servers and agents left running", HousekeepingWindow.show),
            tool(.decepticon, "shield.lefthalf.filled", "Decepticon", "Autonomous red team engagements in its full CLI", DecepticonWindow.show),
        ]
        let window: [Tool?] = [
            // Layout arranges a window of tabs; a board is arranged on the board (Auto Layout).
            board != nil ? nil : Tool(feature: nil, symbol: PixelIcon.layout.symbol, title: "Layout",
                 detail: "Move the tabs, terminal and panels around", action: LayoutWindow.show),
            Tool(feature: nil, symbol: PixelIcon.design.symbol, title: "Design",
                 detail: "Templates, your own colors and logo", action: DesignWindow.show),
            // A board lists its tiles one line each already.
            board != nil ? nil : Tool(feature: nil, symbol: (condensed ? PixelIcon.expand : .condense).symbol,
                 title: condensed ? "Expand view" : "Condense view",
                 detail: condensed ? "Show agent details on each tab" : "One line per tab") { condensed.toggle() },
        ]
        return [Section(title: board == nil ? "This tab" : "This tile", tools: tab.compactMap { $0 }, tint: ToolsTint.tab),
                Section(title: "This project", tools: project.compactMap { $0 }, tint: ToolsTint.project),
                Section(title: "This Mac", tools: mac.compactMap { $0 }, tint: ToolsTint.mac),
                Section(title: "This window", tools: window.compactMap { $0 }, tint: ToolsTint.window)].filter { !$0.tools.isEmpty }
    }

    /// Everything that isn't in the list, for the search to find by the name it's known by.
    private var elsewhere: Section {
        let owner = owner
        let pwd = owner.focusedSurface?.pwd
        /// Its page, over this window; a window of its own from one that has no pages.
        func page(_ page: SidebarPage, _ section: String? = nil, or window: @escaping () -> Void) -> () -> Void {
            { if TerminalWindows.controller(of: owner.window) != nil { SidebarPages.shared.open(page, section: section, over: owner.window) } else { window() } }
        }
        let board = owner as? BoardController
        let sidebar = "Sidebar", inSettings = "Settings"
        var tools = [
            tool(.orchestrator, "point.3.connected.trianglepath.dotted", "Teams",
                 board == nil ? "Managers (orchestrators) and the agents they run" : BoardOrchestratorsPage.summary, in: sidebar,
                 page(.orchestrator, "map") { ClassicOrchestrators.show(from: owner) }),
            tool(.missionControl, PixelIcon.grid.symbol, "Mission Control", "Every agent as a live card", in: sidebar, page(.orchestrator, "all") { MissionControl.show() }),
            tool(.scheduled, "person.2", "Agents", "Standing agents with a purpose and a memory", in: sidebar,
                 page(.agents, "standing") { StandingAgentsWindow.show(folder: pwd) }),
            tool(.scheduled, "calendar.badge.clock", "Scheduled tasks", "Agents started by the clock or by GitHub", in: sidebar,
                 page(.agents, "scheduled") { ScheduledWindow.show(folder: pwd) }),
            tool(.nightShift, "moon", "Night shift", "A list of tasks, worked through while you're away", in: sidebar,
                 page(.agents, "night") { NightShiftWindow.show(folder: pwd) }),
            tool(.races, "flag.checkered.2.crossed", "Agent races", "One task, several agents, keep the best", in: sidebar,
                 page(.agents, "races") { AgentRaces.showSetup(from: owner) }),
            tool(.inbox, "tray", "Inbox", "Issues and reviews waiting on you", in: sidebar, page(.inbox, "issues", or: IssueInboxWindow.show)),
            tool(.review, PixelIcon.inbox.symbol, "Review changes", "Each agent's finished work", in: sidebar, page(.inbox, "changes") { ReviewInbox.show() }),
            tool(.journal, "book.closed", "Journal", "Everything that has happened, and a briefing from it", in: sidebar, page(.history, "journal", or: JournalWindow.show)),
            tool(.activity, PixelIcon.chart.symbol, "Agent activity", "Time, prompts, files and tokens", in: sidebar, page(.history, "activity", or: ActivityDashboard.show)),
            tool(.sessionSearch, "magnifyingglass", "Search sessions", "Find a prompt, message, command or file", in: sidebar,
                 page(.history, "sessions") { SessionSearch.show(folder: pwd) }),
        ]
        let single: [(SidebarPage, TellurionFeature, () -> Void)] = [
            (.dreams, .dreams, { DreamWindow.show(folder: pwd) }), (.studio, .studio, { StudioWindow.show() }), (.artex, .pentest, { ArtexPentestWindow.show() }),
            (.localModels, .localModels, LocalModelsWindow.show), (.modelLab, .modelLab, { ModelLabWindow.show(folder: pwd) }),
            (.experiments, .experiments, { ExperimentWindow.show(folder: pwd) }), (.proofs, .proofs, ProofsWindow.show),
        ]
        tools += single.map { item, feature, window in
            tool(feature, item.symbol, item.title, item.detail, in: sidebar, page(item, or: window))
        }
        tools += TellurionFeature.allCases.compactMap { feature in
            feature.settingsWindow.map { tool(feature, $0.symbol, feature.title, $0.detail, in: inSettings, $0.open) }
        }
        tools.append(Tool(feature: nil, symbol: "gearshape", title: "Settings", detail: "Turn tools on or off",
                          shortcut: "⌃⌘,", action: TellurionSettingsWindow.show))
        return Section(title: "Elsewhere", tools: tools.compactMap { $0 }, tint: ToolsTint.elsewhere)
    }

    /// The list, or what a search finds in all of Tellurion.
    private var shown: [Section] {
        let words = ToolsPanelSize.words(query)
        guard !words.isEmpty else { return sections }
        let named: (Tool) -> Bool = { ToolsPanelSize.matches(words, title: $0.title, detail: "", group: "") }
        let found = (sections + [elsewhere]).compactMap { section -> Section? in
            let tools = section.tools.filter { ToolsPanelSize.matches(words, title: $0.title, detail: $0.detail, group: $0.place ?? section.title) }
            return tools.isEmpty ? nil : Section(title: section.title, tools: ToolsPanelSize.first(named, of: tools), tint: section.tint)
        }
        // Return opens the first, so what was asked for by name comes before what mentions it.
        return ToolsPanelSize.first({ $0.tools.contains(where: named) }, of: found)
    }

    var body: some View {
        let sections = shown
        let screen = (owner.window?.screen ?? NSScreen.main)?.visibleFrame.height
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundColor(Tellurion.muted)
                TextField("Find anything in Tellurion", text: $query)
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
                    column(sections)
                }
            }
        }
        .frame(width: ToolsPanelSize.column, height: ToolsPanelSize.height(sections.map(\.tools.count), screen: screen))
        .onAppear {
            searching = true
            // `TELLURION_TEST_TOOL=<title>`: choose that tool once the panel is open.
            guard let title = TestHooks.tool,
                  let tool = (sections + [elsewhere]).flatMap(\.tools).first(where: { $0.title == title }) else { return }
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
                                  trailing: tool.place ?? tool.shortcut, tint: section.tint) { run(tool.action) }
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
    static func write(owner: BaseTerminalController, to path: String, search: String) -> Bool {
        draw(ToolsPanel(owner: owner, condensed: .constant(false), run: { _ in }, query: search), to: path)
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

/// How the tools panel is laid out: its groups in one column under a search box.
enum ToolsPanelSize {
    /// A row with its spacing, a group's heading, the search box and the panel's width.
    static let row: CGFloat = 36
    static let heading: CGFloat = 28
    static let search: CGFloat = 44
    static let column: CGFloat = 300

    /// The panel's height for groups with these many tools each, up to the most of the screen
    /// it may take: past that it scrolls, so the panel never runs off the display.
    static func height(_ groups: [Int], screen: CGFloat?) -> CGFloat {
        let wanted = max(CGFloat(groups.reduce(0, +)) * row + CGFloat(groups.count) * heading + 14, 60) + search
        let most = max(((screen ?? 800) * 0.82).rounded(), 260)
        return min(wanted, most)
    }

    /// `text` for comparing: without capitals or accents.
    static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// What was typed in the search box, as plain words.
    static func words(_ query: String) -> [String] {
        plain(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// `items` with the ones that pass first, each part in the order it was.
    static func first<T>(_ passes: (T) -> Bool, of items: [T]) -> [T] { items.filter(passes) + items.filter { !passes($0) } }

    /// Whether a tool answers a search: every word typed is in its name, its line of
    /// description or the name of its group (for one that isn't in the list, of where it is).
    static func matches(_ words: [String], title: String, detail: String, group: String) -> Bool {
        let text = plain(title + " " + detail + " " + group)
        return words.allSatisfy { text.contains($0) }
    }
}

/// A colour for each group of tools, on its heading and its tools' icons, so the list reads
/// by kind at a glance. Each is a different hue (one warm one, not several), soft enough to
/// sit on the panel in any design; the names stay in the text colour.
enum ToolsTint {
    static let tab = Color(red: 0.55, green: 0.76, blue: 1.0)
    static let project = Color(red: 0.98, green: 0.76, blue: 0.46)
    static let mac = Color(red: 0.96, green: 0.62, blue: 0.86)
    static let window = Color(red: 0.78, green: 0.80, blue: 0.84)
    static let elsewhere = Color(red: 0.76, green: 0.68, blue: 1.0)
}

private struct ToolsPanelRow: View {
    let symbol: String
    let title: String
    let detail: String
    /// Its shortcut, or where it is.
    var trailing: String?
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
                if let trailing {
                    Text(trailing).font(trailing.hasPrefix("⌃") ? Tellurion.mono(.micro) : Tellurion.font(.micro))
                        .foregroundColor(Tellurion.text.opacity(0.62)).fixedSize()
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
