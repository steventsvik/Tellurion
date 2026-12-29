#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Places the vertical tabs sidebar, the terminal content and the side panels in the
/// order the Layout window sets (by default the sidebar on the left).
struct VerticalTabsLayout<Content: View>: View {
    let controller: TerminalController
    @ObservedObject var ghostty: Ghostty.App
    @StateObject private var model: VerticalTabsModel
    @StateObject private var overlay = VerticalTabsOverlayState()
    @ObservedObject private var editorPanel = EditorPanel.shared
    @ObservedObject private var hermes = HermesSessions.shared
    @ObservedObject private var commandBlocks = CommandBlocksPanel.shared
    @ObservedObject private var visualFix = VisualFixPanel.shared
    @ObservedObject private var reviewPane = ReviewPane.shared
    @ObservedObject private var simulatorPane = SimulatorPane.shared
    @AppStorage(SimulatorPane.widthKey) private var simulatorWidth: Double = SimulatorPane.defaultWidth
    @AppStorage(ReviewPane.widthKey) private var reviewWidth: Double = ReviewPane.defaultWidth
    /// Pauses the chrome's animations while this window (tab) isn't on screen.
    @StateObject private var motion = WindowMotion()
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var design = DesignStore.shared
    @AppStorage(EditorPanel.widthKey) private var editorWidth: Double = EditorPanel.defaultWidth
    @AppStorage(VisualFixPanel.widthKey) private var visualFixWidth: Double = VisualFixPanel.defaultWidth
    @AppStorage(AgentAurora.enabledKey) private var aurora = false
    @AppStorage(VerticalTabs.visibleKey) private var visible: Bool = true
    @AppStorage(VerticalTabs.widthKey) private var width: Double = VerticalTabs.defaultWidth
    @ObservedObject private var layout = WindowLayout.shared
    @ObservedObject private var pages = SidebarPages.shared
    /// Where the sidebar is, so the hover card opens beside it on the terminal's side.
    @State private var sidebarFrame: CGRect = .zero
    private let content: Content

    init(controller: TerminalController, ghostty: Ghostty.App, @ViewBuilder content: () -> Content) {
        self.controller = controller
        self.ghostty = ghostty
        self._model = StateObject(wrappedValue: VerticalTabsModel(owner: controller))
        self.content = content()
    }

    /// The terminal never gets narrower than this to make room for side panels.
    private var minTerminalWidth: CGFloat { 320 }

    var body: some View {
        // Side panels have set widths; when the window is narrower than they need (macOS can
        // hand a window back smaller, e.g. from Stage Manager), the editor gives way so
        // nothing is pushed past the window's edge.
        GeometryReader { geometry in
            let limits = panelLimits(in: geometry.size.width)
            layout(maxEditorWidth: limits.editor, maxVisualFixWidth: limits.visualFix)
        }
        // "Status only" in Settings stops the decorative motion everywhere.
        .environment(\.tellurionMotion, motion.active && settings.motion == .full)
        .environment(\.tellurionOnScreen, motion.active || TestHooks.drawsHidden)
        .onAppear { motion.attach(controller.window) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in motion.attach(controller.window) }
    }

    /// The most room the editor and Visual Fix can each have. When both want more than the
    /// window has, they share it in proportion.
    private func panelLimits(in total: CGFloat) -> (editor: CGFloat, visualFix: CGFloat) {
        let sidebar = visible && ghostty.readiness == .ready ? CGFloat(width) + 1 + VerticalTabs.railWidth : 0
        let history: CGFloat = commandBlocks.isVisible(controller) ? 400 : 0
        let review: CGFloat = reviewPane.isVisible(controller) ? CGFloat(reviewWidth) + 1 : 0
        let simulator: CGFloat = simulatorPane.isVisible(controller) ? CGFloat(simulatorWidth) + 1 : 0
        let available = max(0, total - sidebar - history - review - simulator - minTerminalWidth - 2)
        let editor = editorPanel.isVisible(controller) ? CGFloat(editorWidth) : 0
        let fix = visualFix.isVisible(controller) ? CGFloat(visualFixWidth) : 0
        guard editor + fix > available, editor + fix > 0 else { return (max(240, available), max(360, available)) }
        let scale = available / (editor + fix)
        return (max(240, editor * scale), max(300, fix * scale))
    }

    private func layout(maxEditorWidth: CGFloat, maxVisualFixWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(layout.order) { box in
                part(box, maxEditorWidth: maxEditorWidth, maxVisualFixWidth: maxVisualFixWidth)
            }
        }
        .coordinateSpace(name: verticalTabsSpace)
        .overlay {
            if visible && ghostty.readiness == .ready {
                VerticalTabsOverlayLayer(
                    state: overlay,
                    palette: VerticalTabsPalette(config: ghostty.config),
                    sidebarFrame: sidebarFrame,
                    sidebarOnLeft: layout.isLeftOfTerminal(.tabs))
                .id(design.revision)
            }
        }
        // A page takes everything but the sidebar. Only the window on screen builds it.
        .overlay {
            if let page = pages.page, !pages.overBoard, ghostty.readiness == .ready, motion.active || TestHooks.drawsHidden {
                GeometryReader { geometry in
                    let shown = visible && sidebarFrame.width > 0
                    let left = layout.isLeftOfTerminal(.tabs)
                    PageHost(page: page, owner: controller)
                        .id(design.revision)
                        .padding(.leading, shown && left ? sidebarFrame.maxX + 1 : 0)
                        .padding(.trailing, shown && !left ? max(0, geometry.size.width - sidebarFrame.minX + 1) : 0)
                }
                .transition(.opacity)
            }
        }
        .onChange(of: visible) { _ in overlay.dismissAll() }
        .onAppear {
            VerticalTabsMenu.shared.installIfNeeded()
            TellurionLaunch.start()
            ReviewInbox.start()
            TurnCheckpoints.start()
            ProjectChecks.start()
            ArtexFixModel.start()
            ClassicOrchestrators.start()
            VerticalTabsTestSupport.openTestTabsIfRequested(from: controller)
        }
    }

    @ViewBuilder
    private func part(_ box: LayoutBox, maxEditorWidth: CGFloat, maxVisualFixWidth: CGFloat) -> some View {
        switch box {
        case .tabs:
            if visible && ghostty.readiness == .ready {
                // The handle is on the side facing the terminal.
                let left = layout.isLeftOfTerminal(.tabs)
                let handle = ColumnResizeHandle(color: Tellurion.line, width: $width,
                                                range: VerticalTabs.widthRange, onTrailingEdge: left)
                if !left { handle }
                VerticalTabsSidebar(model: model, owner: controller, config: ghostty.config)
                    .id(design.revision)
                    .frame(width: width + VerticalTabs.railWidth)
                    .environmentObject(overlay)
                    .background(
                        GeometryReader { geometry in
                            Color.clear
                                .onAppear { sidebarFrame = geometry.frame(in: .named(verticalTabsSpace)) }
                                .onChange(of: geometry.frame(in: .named(verticalTabsSpace))) { sidebarFrame = $0 }
                        })
                if left { handle }
            }
        case .terminal:
            // A Hermes tab shows Hermes's own app over its (hidden, idle) terminal.
            ZStack {
                content
                if hermes.isHermes(controller) {
                    HermesSessionView(controller: controller)
                }
                // Light behind the terminal that follows the tab's agents.
                if aurora, !hermes.isHermes(controller) {
                    AgentAurora(controller: controller)
                }
                // "Your app is live" when a localhost session starts listening.
                LocalhostToastLayer(controller: controller)
                // Branding: pixel corner brackets (a traveling light while an agent works)
                // and the sigil assembling when the tab opens.
                Group {
                    TerminalFrameOverlay(controller: controller)
                    NewTabSplash()
                }
                .id(design.revision)
            }
        case .editor:
            // Each tab has its own editor.
            if editorPanel.isVisible(controller) {
                EditorPanelColumn(controller: controller, maxWidth: maxEditorWidth)
            }
        case .visualFix:
            // Point at the running app and have the agent change it.
            if visualFix.isVisible(controller) {
                VisualFixColumn(controller: controller, maxWidth: maxVisualFixWidth)
            }
        case .history:
            if commandBlocks.isVisible(controller) {
                CommandBlocksColumn(controller: controller)
            }
        case .review:
            // What the tab's agent changed, beside it.
            if reviewPane.isVisible(controller) {
                ReviewPaneColumn(controller: controller)
            }
        case .simulator:
            // The project's iOS Simulator, beside the agent that drives it.
            if simulatorPane.isVisible(controller) {
                SimulatorPaneColumn(controller: controller)
            }
        }
    }
}

/// Which tab groups are collapsed. Shared so every window's sidebar agrees.
final class VerticalTabsCollapse: ObservableObject {
    static let shared = VerticalTabsCollapse()
    @Published var collapsed: Set<ObjectIdentifier> = []

    func toggle(_ id: ObjectIdentifier) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }
}

struct VerticalTabsSidebar: View {
    @ObservedObject var model: VerticalTabsModel
    let owner: TerminalController
    let config: Ghostty.Config

    @AppStorage(VerticalTabs.condensedKey) private var condensed = false
    @ObservedObject private var collapse = VerticalTabsCollapse.shared
    @ObservedObject private var localhost = LocalhostSessions.shared
    @ObservedObject private var projects = VerticalTabsProjects.shared
    @ObservedObject private var settings = TellurionSettings.shared

    var body: some View {
        let palette = VerticalTabsPalette(config: config)
        // Localhost sessions get their own cards at the end, whatever their tab order
        // (unless the feature is off; then they're ordinary tabs).
        let localhostOn = settings.isOn(.localhost)
        let isLocalhost: (VerticalTabEntry) -> Bool = { entry in
            localhostOn && (entry.controller.map { localhost.session(for: $0) != nil } ?? false)
        }
        let localhostTabs = model.tabs.filter(isLocalhost)

        HStack(spacing: 0) {
            SidebarRail(owner: owner, condensed: $condensed)
            Rectangle().fill(Tellurion.line).frame(width: 1)
            list(palette: palette, localhostTabs: localhostTabs, isLocalhost: isLocalhost)
        }
        .background(sidebarBackground)
        .onAppear { Tellurion.registerFonts() }
    }

    private func list(palette: VerticalTabsPalette, localhostTabs: [VerticalTabEntry],
                      isLocalhost: @escaping (VerticalTabEntry) -> Bool) -> some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let updates = (NSApp.delegate as? AppDelegate)?.updateViewModel {
                UpdateCard(model: updates)
            }
            MoveToApplicationsNotice()

            ScrollView {
                // Not lazy: a lazy stack estimates the height of rows scrolled out of view, so
                // when agent rows change height it loses the scroll position and jumps.
                VStack(alignment: .leading, spacing: 2) {
                    // What waits on you comes first, whichever project it is in.
                    NeedsYouSection(owner: owner)
                    StandingAgentsSection(folder: owner.focusedSurface?.pwd)
                    TellurionSectionLabel("Projects") {
                        Text("\(model.tabs.count - localhostTabs.count)")
                            .font(Tellurion.font(.caption)).monospacedDigit().foregroundColor(Tellurion.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                    if settings.isOn(.decepticon) {
                        DecepticonSidebarRow()
                    }
                    ForEach(items(excluding: isLocalhost)) { item in
                        switch item {
                        case .tab(let index, let entry):
                            if let controller = entry.controller {
                                tabGroup(controller, entry: entry, index: index, palette: palette)
                                    .transition(.opacity)
                            }
                        case .project(let group, let members):
                            VerticalTabsProjectGroupView(
                                group: group,
                                controllers: members.compactMap(\.1.controller),
                                owner: owner
                            ) { branchInHeader in
                                VStack(spacing: 2) {
                                    ForEach(members, id: \.1.id) { index, entry in
                                        if let controller = entry.controller {
                                            tabGroup(controller, entry: entry, index: index, palette: palette,
                                                     inProject: true, branchInProjectHeader: branchInHeader)
                                        }
                                    }
                                }
                            }
                            .transition(.asymmetric(insertion: .scale(scale: 0.97, anchor: .top).combined(with: .opacity),
                                                    removal: .opacity))
                        }
                    }
                }
                .padding(.bottom, 10)
                .animation(Motion.settle, value: groupLayout)
            }

            // Localhost sessions stay in view, whatever else is open.
            if !localhostTabs.isEmpty {
                Rectangle().fill(Tellurion.line).frame(height: 1)
                LocalhostSidebarSection(entries: localhostTabs, owner: owner)
            }

            // Everything else that used to stack up here is one line.
            Rectangle().fill(Tellurion.line).frame(height: 1)
            SidebarStatusLine(owner: owner, palette: palette)
        }
    }

    /// What the list's layout depends on: which groups exist and how many tabs each holds.
    private var groupLayout: [String] {
        projects.groups.values.map { "\($0.id):\($0.members.count)" }.sorted()
    }

    /// One sidebar entry: a tab on its own, or a project's tabs bracketed together.
    private enum Item: Identifiable {
        case tab(Int, VerticalTabEntry)
        case project(VerticalTabsProjects.Group, [(Int, VerticalTabEntry)])

        var id: String {
            switch self {
            case .tab(_, let entry): return "tab-\(entry.id.hashValue)"
            case .project(let group, _): return "project-" + group.id
            }
        }
    }

    /// Tabs in order, with each project's tabs gathered where its first tab is.
    private func items(excluding isLocalhost: (VerticalTabEntry) -> Bool) -> [Item] {
        var result: [Item] = []
        var placed: Set<String> = []
        let tabs = Array(model.tabs.enumerated()).filter { !isLocalhost($0.element) }
        for (offset, entry) in tabs {
            guard let controller = entry.controller else { continue }
            if let group = projects.group(for: controller) {
                guard placed.insert(group.id).inserted else { continue }
                let members = tabs.filter { $0.element.controller.map { group.members.contains(ObjectIdentifier($0)) } ?? false }
                result.append(.project(group, members.map { ($0.offset + 1, $0.element) }))
            } else {
                result.append(.tab(offset + 1, entry))
            }
        }
        return result
    }

    private func tabGroup(_ controller: TerminalController, entry: VerticalTabEntry, index: Int,
                          palette: VerticalTabsPalette, inProject: Bool = false,
                          branchInProjectHeader: Bool = false) -> some View {
        VerticalTabGroup(
            controller: controller,
            owner: owner,
            index: index,
            tabColor: entry.tabColor,
            condensed: condensed,
            collapsed: collapse.collapsed.contains(entry.id),
            palette: palette,
            inProject: inProject,
            branchInProjectHeader: branchInProjectHeader,
            onToggleCollapse: { collapse.toggle(entry.id) })
    }

    private struct DecepticonSidebarRow: View {
        @State private var hovering = false

        var body: some View {
            Button {
                DecepticonWindow.show()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Tellurion.gold)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control)
                            .fill(Tellurion.gold.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control)
                            .strokeBorder(Tellurion.gold.opacity(0.35), lineWidth: 1))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Decepticon")
                            .font(Tellurion.font(.label, weight: .semibold))
                            .foregroundColor(Tellurion.text)
                        Text("Red team engagements")
                            .font(Tellurion.font(.micro))
                            .foregroundColor(Tellurion.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Tellurion.dim)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card)
                    .fill(hovering ? Tellurion.raised : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Open Decepticon")
        }
    }

    /// The terminal's own background, a shade deeper (just a touch on a light design,
    /// where a dark wash would gray it out).
    private var sidebarBackground: some View {
        ZStack {
            config.backgroundColor.opacity(config.backgroundOpacity)
            Color.black.opacity(Tellurion.chrome.isLight ? 0.05 : 0.28)
        }
    }

    /// The sigil and wordmark, and what you reach for most: this tab's editor and a new session.
    /// Everything else is a page in the rail or under its "…".
    private var header: some View {
        HStack(spacing: 6) {
            LivingSigil(size: 20)
            Text("Tellurion")
                .font(Tellurion.font(.body, weight: .semibold))
                .foregroundColor(Tellurion.text)
                .lineLimit(1)
            Text(TellurionRelease.name)
                .font(Tellurion.font(.caption)).monospacedDigit()
                .foregroundColor(Tellurion.muted)
                .help("Tellurion \(TellurionRelease.name)")
            Spacer(minLength: 0)
            if settings.isOn(.editor) { EditorHeaderButton(owner: owner) }
            NewSessionMenu(owner: owner, compact: true, quiet: true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 40)
    }
}

/// A small action icon in the row's hover chip, lit on hover.
private struct ChipIcon: View {
    let icon: PixelIcon
    @State private var hovering = false

    var body: some View {
        PixelIconView(icon: icon, color: hovering ? Tellurion.gold : Tellurion.muted, pixel: 1.1)
            .frame(width: 24, height: 20)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.small, style: .continuous).fill(hovering ? Tellurion.raised : .clear))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// The pane's "Review N" chip when its agent's work is waiting, otherwise `diff`. Watches the
/// inbox itself, so the chip appears the moment a review is ready.
private struct ReviewOrDiffChip<Diff: View>: View {
    let surface: Ghostty.SurfaceView?
    @ViewBuilder let diff: () -> Diff
    @ObservedObject private var inbox = ReviewInbox.shared

    var body: some View {
        if let surface, inbox.item(for: surface)?.stage == .ready {
            ReviewPaneChip(surface: surface)
        } else {
            diff()
        }
    }
}

/// Opens this tab's code editor; while it's open, the same button closes it.
struct EditorHeaderButton: View {
    let owner: BaseTerminalController
    @ObservedObject private var panel = EditorPanel.shared

    var body: some View {
        let open = panel.isVisible(owner)
        TellurionIconButton(icon: .code,
                          help: open ? "Close the code editor (⌃⌘E)" : "Open the code editor: watch the agent live (⌃⌘E)",
                          active: open, quiet: true) {
            panel.toggle(from: owner)
        }
        .disabled(HermesSessions.shared.isHermes(owner))
    }
}

// MARK: - Icon with status

/// A pane's icon: the agent's pixel sprite in a small framed tile (a chip for a model on
/// this Mac), with a status badge over the bottom-right corner.
struct VerticalTabAvatar: View {
    let agent: VerticalTabAgentKind?
    var mood: AgentMood = .idle
    let badge: VerticalTabBadge
    let palette: VerticalTabsPalette
    var size: CGFloat = 22
    /// Running on a model on this Mac: a chip instead of the agent's critter.
    var local = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if local {
                    LocalModelSprite(pixel: size >= 22 ? 2 : 1.5)
                } else {
                    MoodSprite(kind: agent, mood: mood, pixel: size >= 22 ? 2 : 1.5)
                }
            }
                .frame(width: size, height: size)
                .background(Tellurion.ink.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
            switch badge {
            case .none:
                EmptyView()
            case .working:
                PixelSpinner(color: Tellurion.gold, pixel: size >= 22 ? 3 : 2.5)
                    .padding(2)
                    .background(Circle().fill(Tellurion.ink))
                    .offset(x: 5, y: 5)
            default:
                // Waiting on you blinks fast; finished or failed stays lit.
                let urgent = badge == .permission || badge == .input || badge == .bell
                PixelDot(color: badge.color(palette), blinking: urgent, size: size >= 22 ? 7 : 5,
                         interval: urgent ? 0.3 : 0.5)
                    .padding(2)
                    .background(Tellurion.ink)
                    .offset(x: 3, y: 3)
            }
        }
        .frame(width: size, height: size)
        .help(badge.helpText)
    }
}

/// An agent's logo in its brand color, or the terminal glyph, for the label line.
private struct VerticalTabKindLabel: View {
    let agent: VerticalTabAgentInfo?
    let palette: VerticalTabsPalette
    /// A folder or branch to say after the name.
    var place: String?
    /// False when the line above already says what the agent waits on or last did.
    var detailShown = true

    var body: some View {
        HStack(spacing: 5) {
            if let agent {
                // Shortened in the middle when long (a local model's "publisher/model:tag"),
                // so the row never grows wider than the sidebar.
                Text(agent.name)
                    .foregroundColor(Tellurion.text.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                if agent.activity != .ready {
                    Text("·").fixedSize()
                    Text(agent.activity.label)
                        .foregroundColor(agent.activity == .needsPermission || agent.activity == .needsInput
                            ? Tellurion.gold : Tellurion.muted)
                        .fixedSize()
                }
                if detailShown, place == nil, let detail = agent.detail ?? (agent.activity == .working ? agent.lastAction : nil), !detail.isEmpty {
                    Text("·").fixedSize()
                    Text(detail)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(-1)
                }
                if let place {
                    Text("·").fixedSize()
                    Text(place).lineLimit(1).truncationMode(.head).layoutPriority(-2)
                }
            } else {
                Text(place ?? "Terminal")
                    .truncationMode(.head)
            }
        }
        .font(Tellurion.font(.caption))
        .foregroundColor(Tellurion.muted)
        .lineLimit(1)
    }
}

// MARK: - Tab group

private struct VerticalTabGroup: View {
    let controller: TerminalController
    let owner: TerminalController
    let index: Int
    let tabColor: TerminalTabColor
    let condensed: Bool
    let collapsed: Bool
    let palette: VerticalTabsPalette
    /// Inside a project bracket, which already provides the side margin.
    var inProject = false
    /// The project's header already says the branch (every tab of the project is on it).
    var branchInProjectHeader = false
    let onToggleCollapse: () -> Void

    @State private var snapshot: VerticalTabSnapshot = .empty
    @ObservedObject private var pins = VerticalTabsPins.shared

    private var isSelected: Bool { controller === owner }

    /// The tab's only session, when it has just one.
    private var sole: VerticalTabPaneSnapshot? { snapshot.panes.count == 1 ? snapshot.panes.first : nil }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            if let pane = sole {
                // One session: the tab and its session are the same thing, so they are one row.
                VerticalTabPaneRow(
                    pane: pane,
                    controller: controller,
                    tabTitle: snapshot.title,
                    tabPwd: pane.pwd,
                    taskInHeader: namedForTask,
                    tabColor: tabColor,
                    isSelected: isSelected,
                    condensed: condensed,
                    palette: palette,
                    sole: .init(title: displayTitle, badge: snapshot.badge, unseen: snapshot.hasUnseen,
                                pinned: pins.isPinned(controller), index: index, showsBranch: !inProject || !branchInProjectHeader))
                    .contextMenu { contextMenu }
            } else {
                header
                if !collapsed {
                    VStack(spacing: 1) {
                        ForEach(snapshot.panes) { pane in
                            VerticalTabPaneRow(
                                pane: pane,
                                controller: controller,
                                tabTitle: snapshot.title,
                                tabPwd: named?.pwd,
                                taskInHeader: namedForTask && pane.id == named?.id,
                                tabColor: tabColor,
                                isSelected: isSelected && pane.isFocused,
                                condensed: condensed,
                                palette: palette)
                        }
                    }
                }
            }
        }
        .padding(sole == nil ? 4 : 2)
        // The selected task has one thin outline; the rest sit flat on the sidebar.
        .background(shape.fill(isSelected ? Tellurion.raised.opacity(0.7) : Color.clear))
        .overlay(shape.strokeBorder(isSelected ? Tellurion.lineStrong : Color.clear, lineWidth: 1))
        .overlay(alignment: .leading) { colorCard }
        .padding(.horizontal, 8)
        .animation(Motion.quick, value: isSelected)
        .onAppear(perform: update)
        .onReceive(VerticalTabsTicker.shared.publisher) {
            // Every tab window carries a sidebar, but only the one on screen needs
            // to stay current; the others refresh when their tab is selected.
            guard TestHooks.drawsHidden || owner.window?.occlusionState.contains(.visible) == true else { return }
            update()
        }
    }

    /// The task: its state, its name and its branch.
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                TaskStateMark(badge: snapshot.badge, palette: palette)
                if pins.isPinned(controller) {
                    PixelIconView(icon: .pin, color: Tellurion.muted, pixel: 1)
                }
                Text(displayTitle)
                    .font(Tellurion.font(.body, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(snapshot.title)
                if snapshot.hasUnseen {
                    PixelDot(color: Tellurion.live, blinking: true, size: 6)
                        .help("Agent finished while you were away")
                }
                Spacer(minLength: 4)
                if index <= 9 {
                    Text("⌘\(index)")
                        .font(Tellurion.font(.micro))
                        .foregroundColor(Tellurion.dim)
                        .fixedSize()
                }
                Button(action: onToggleCollapse) {
                    PixelIconView(icon: collapsed ? .chevronRight : .chevronDown, color: Tellurion.dim, pixel: 1.25)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(collapsed ? "Show this tab's sessions" : "Fold this tab's sessions")
            }
            if let pane = named, !inProject || !branchInProjectHeader {
                TaskBranchLine(pwd: pane.pwd, controller: controller)
                    .padding(.leading, 21)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, collapsed ? 4 : 2)
        .contentShape(Rectangle())
        .onTapGesture { select() }
        .contextMenu { contextMenu }
    }

    /// The tab's agent says what the task is; the header names it, so its row says what it
    /// is doing instead.
    private var namedForTask: Bool {
        inProject && (controller.titleOverride ?? "").isEmpty && named?.agent?.task != nil
    }

    /// The pane the header speaks for: under a project, the tab's lead; else the focused one.
    private var named: VerticalTabPaneSnapshot? {
        inProject ? snapshot.lead : snapshot.representative
    }

    /// A custom tab title; under a project, what the tab is for; or else its folder.
    private var displayTitle: String {
        if let override = controller.titleOverride, !override.isEmpty { return override }
        if inProject {
            if let task = named?.agent?.task { return task }
            if let agent = named?.agent { return agent.name }
            let title = Self.cleanTitle(snapshot.title)
            // A shell titles its tab with its folder, which the project header already says.
            return title.hasPrefix("/") || title.hasPrefix("~") || title.hasPrefix("…") ? "Terminal" : title
        }
        if let pwd = snapshot.representative?.pwd {
            return pwd == NSHomeDirectory() ? "Home" : ProjectPath.displayName(LocalhostProject(folder: pwd).root)
        }
        return Self.cleanTitle(snapshot.title)
    }

    /// A colored tab carries its color as a bar down its left edge.
    @ViewBuilder
    private var colorCard: some View {
        if let ns = tabColor.displayColor {
            Capsule().fill(Color(nsColor: ns)).frame(width: 2).padding(.vertical, 6)
        }
    }

    /// Samples the tab and redraws only if something visible changed.
    private func update() {
        let next = VerticalTabSnapshot(controller: controller)
        if next != snapshot { snapshot = next }
    }

    private func select() {
        SidebarPages.shared.close()
        guard let window = controller.window else { return }
        window.showAsSelectedTab()
    }

    /// Agents prefix titles with activity glyphs (e.g. "✳ "); drop them for the header.
    static func cleanTitle(_ title: String) -> String {
        let trimmed = title.drop { !$0.isLetter && !$0.isNumber && $0 != "~" && $0 != "/" }
        let result = String(trimmed).trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "Terminal" : result
    }

    @ViewBuilder
    private var contextMenu: some View {
        if let project = VerticalTabsProjects.tab(controller)?.place,
           UserDefaults.standard.verticalTabsUngroupedProjects.contains(project.id) {
            Button("Group \(ProjectPath.title(project.root)) Tabs Again") {
                VerticalTabsProjects.shared.regroup(project.id)
            }
            Divider()
        }
        Button("Rename Tab…") {
            select()
            controller.promptTabTitle()
        }
        if let window = controller.window as? TerminalWindow {
            Menu("Tab Color") {
                ForEach(TerminalTabColor.allCases, id: \.self) { color in
                    Button {
                        window.tabColor = color
                    } label: {
                        if tabColor == color {
                            Label(color.localizedName, systemImage: "checkmark")
                        } else {
                            Text(color.localizedName)
                        }
                    }
                }
            }
        }
        Divider()
        Button("Close Tab") { controller.closeTab(nil) }
    }
}

/// Lets a session row be dragged to a pane's edge, the way a pane's own handle is.
private struct SessionDrag: ViewModifier {
    let surface: Ghostty.SurfaceView?
    let title: String

    func body(content: Content) -> some View {
        if let surface {
            content.draggable(surface) {
                Text(title.isEmpty ? "Session" : title)
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.raised))
                    .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.lineStrong, lineWidth: 1))
            }
        } else {
            content
        }
    }
}

// MARK: - Task state and branch

/// What a task needs from you, at a glance: an arc while it works, a gold mark when it waits
/// on you, a tick when it's done. Each state has its own shape, and only what waits on you (or
/// failed) has a color: a list of tasks reads as grey with the few that need you standing out.
struct TaskStateMark: View {
    let badge: VerticalTabBadge
    let palette: VerticalTabsPalette

    var body: some View {
        Group {
            switch badge {
            case .working:
                PixelSpinner(color: Tellurion.text.opacity(0.7), pixel: 3.4)
            case .permission, .input:
                Image(systemName: badge == .permission ? "hand.raised.circle.fill" : "questionmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Tellurion.gold)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Tellurion.muted)
            case .error:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Tellurion.danger)
            case .bell:
                Image(systemName: "bell.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Tellurion.gold)
            case .none:
                Circle().strokeBorder(Tellurion.dim, lineWidth: 1.2).frame(width: 8, height: 8)
            }
        }
        .frame(width: 14, height: 14)
        .help(badge == .none ? "Idle" : badge.helpText)
        .accessibilityLabel(badge == .none ? "Idle" : badge.helpText)
    }
}

/// The task's branch, how far it is from its remote, and its pull request. Opens the Git panel.
struct TaskBranchLine: View {
    let pwd: String?
    let controller: TerminalController

    @ObservedObject private var git = VerticalTabsGit.shared
    @ObservedObject private var pulls = GitHubPulls.shared
    @ObservedObject private var settings = TellurionSettings.shared
    @State private var trackedPwd: String?
    @State private var frame: CGRect = .zero
    @EnvironmentObject private var overlay: VerticalTabsOverlayState

    var body: some View {
        Group {
            if let info = git.info(for: pwd) {
                if settings.isOn(.git), let pwd = pwd, let root = git.root(for: pwd) {
                    Button {
                        overlay.dismissAll()
                        overlay.git = .init(controller: controller, pwd: pwd, root: root,
                                            anchor: CGRect(x: frame.minX, y: frame.minY, width: 0, height: 18))
                    } label: {
                        HStack(spacing: 5) {
                            branch(info)
                            AheadBehindLabel(info: info)
                            if let pull = pulls.pull(root: root, branch: info.branch) {
                                PullRequestBadge(pull: pull, quiet: true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Branches, stashes, commits and pull request")
                    .onAppear { pulls.fetch(root: root, branch: info.branch) }
                    .onChange(of: info.branch) { pulls.fetch(root: root, branch: $0) }
                } else {
                    branch(info)
                }
            }
        }
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { frame = geometry.frame(in: .named(verticalTabsSpace)) }
                    .onChange(of: geometry.frame(in: .named(verticalTabsSpace))) { frame = $0 }
            })
        // Tracked here as well as by the rows, so a folded task still knows its branch.
        .onAppear {
            trackedPwd = pwd
            git.track(pwd)
        }
        .onDisappear {
            git.untrack(trackedPwd)
            trackedPwd = nil
        }
        .onChange(of: pwd) { newValue in
            git.untrack(trackedPwd)
            trackedPwd = newValue
            git.track(newValue)
        }
    }

    private func branch(_ info: VerticalTabsGitInfo) -> some View {
        Text(info.branch)
            .font(Tellurion.font(.caption))
            .foregroundColor(Tellurion.muted)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

// MARK: - Pane row

private struct VerticalTabPaneRow: View {
    let pane: VerticalTabPaneSnapshot
    let controller: TerminalController
    let tabTitle: String
    /// The folder of the pane the tab is named for; a session elsewhere says where it is.
    let tabPwd: String?
    /// The tab is named for this session's task, so the row says what it's doing now.
    var taskInHeader = false
    let tabColor: TerminalTabColor
    let isSelected: Bool
    let condensed: Bool
    let palette: VerticalTabsPalette
    /// Set when this session is its tab's only one: the row then speaks for the tab as well.
    var sole: Sole?

    /// What a tab's header would have said, for a row that stands in for it.
    struct Sole: Equatable {
        let title: String
        let badge: VerticalTabBadge
        let unseen: Bool
        let pinned: Bool
        let index: Int
        /// False when the project's header already names the branch.
        let showsBranch: Bool
    }

    @ObservedObject private var git = VerticalTabsGit.shared
    @State private var trackedPwd: String?
    @State private var hovering = false
    @State private var frame: CGRect = .zero
    @EnvironmentObject private var overlay: VerticalTabsOverlayState

    private var gitInfo: VerticalTabsGitInfo? { git.info(for: pane.pwd) }

    var body: some View {
        Group {
            if let sole { soleBody(sole) } else if condensed { condensedBody } else { expandedBody }
        }
        .padding(.leading, sole == nil ? 21 : 6)
        .padding(.trailing, 6)
        .padding(.vertical, condensed ? 4 : 5)
        .background(
            RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                .fill(rowFill))
        .animation(Motion.quick, value: hovering)
        .animation(Motion.quick, value: isSelected)
        .overlay(alignment: .topTrailing) {
            if hovering || overlay.menu?.pane.id == pane.id { hoverChip.padding(.top, 4).padding(.trailing, 4) }
        }
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { frame = geometry.frame(in: .named(verticalTabsSpace)) }
                    .onChange(of: geometry.frame(in: .named(verticalTabsSpace))) { frame = $0 }
            })
        .contentShape(Rectangle())
        // Drag a session onto a pane's edge to put the two side by side.
        .modifier(SessionDrag(surface: pane.surface, title: pane.agent?.task ?? pane.title))
        .onHover { inside in
            hovering = inside
            if inside {
                overlay.hoverBegan(.init(pane: pane, tabTitle: tabTitle, frame: frame))
            } else {
                overlay.hoverEnded(pane.id)
            }
        }
        .onTapGesture(perform: focus)
#if TELLURION_TEST_HOOKS
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsTestSupport.showOverlay)) { _ in
            guard isSelected else { return }
            if VerticalTabsTestSupport.overlayMode == "git", let pwd = pane.pwd, let root = git.root(for: pwd) {
                overlay.git = .init(controller: controller, pwd: pwd, root: root,
                                    anchor: CGRect(x: frame.minX + 30, y: frame.minY + 4, width: 0, height: 18))
            } else if VerticalTabsTestSupport.overlayMode == "menu" {
                overlay.menu = .init(
                    controller: controller, pane: pane, tabColor: tabColor,
                    anchor: CGRect(x: frame.maxX - 56, y: frame.minY + 4, width: 26, height: 26))
            } else {
                hovering = true
                overlay.hoverBegan(.init(pane: pane, tabTitle: tabTitle, frame: frame))
            }
        }
#endif
        .onAppear {
            trackedPwd = pane.pwd
            git.track(pane.pwd)
        }
        .onDisappear {
            git.untrack(trackedPwd)
            trackedPwd = nil
        }
        .onChange(of: pane.pwd) { newValue in
            git.untrack(trackedPwd)
            trackedPwd = newValue
            git.track(newValue)
        }
    }

    /// A sole row's tab is already outlined when selected; a session among several is marked
    /// by a light fill, never by a second box.
    private var rowFill: Color {
        if sole != nil { return hovering && !isSelected ? Tellurion.text.opacity(0.05) : .clear }
        return isSelected ? Tellurion.text.opacity(0.09) : hovering ? Tellurion.text.opacity(0.05) : .clear
    }

    /// The tab and its one session as a single row: what it is, then what it is doing.
    private func soleBody(_ sole: Sole) -> some View {
        HStack(alignment: .top, spacing: 7) {
            TaskStateMark(badge: sole.badge, palette: palette).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if sole.pinned { PixelIconView(icon: .pin, color: Tellurion.muted, pixel: 1) }
                    Text(sole.title)
                        .font(Tellurion.font(.body, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(Tellurion.text.opacity(isSelected ? 1 : 0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(sole.index <= 9 ? "\(tabTitle) · ⌘\(sole.index)" : tabTitle)
                    if sole.unseen {
                        PixelDot(color: Tellurion.live, size: 5).help("Agent finished while you were away")
                    }
                    Spacer(minLength: 4)
                    if let agent = pane.agent, agent.activity != .ready {
                        ElapsedText(since: agent.since)
                            .font(Tellurion.font(.caption)).monospacedDigit()
                            .foregroundColor(Tellurion.muted)
                            .fixedSize()
                    }
                }
                if !condensed {
                    let subtitle = soleSubtitle(sole)
                    if subtitle != nil || pane.agent != nil {
                        HStack(spacing: 6) {
                            if let agent = pane.agent {
                                AgentSprite(kind: agent.kind, pixel: 1).frame(width: 14, height: 12).opacity(0.85)
                                    .help(agent.name)
                            }
                            if let subtitle {
                                Text(subtitle)
                                    .font(Tellurion.font(.caption))
                                    .foregroundColor(needsYou ? Tellurion.gold : Tellurion.muted)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            ProjectCheckMark(surface: pane.surface, activity: pane.agent?.activity, compact: true)
                            OrchestratorWireMark(surface: pane.surface)
                            Spacer(minLength: 4)
                            ReviewOrDiffChip(surface: pane.surface) { diffChip }
                        }
                    }
                    if sole.showsBranch { TaskBranchLine(pwd: pane.pwd, controller: controller) }
                    if let surface = pane.surface { AgentMessagesLine(surface: surface, compact: true) }
                    if let surface = pane.surface { AgentConflictLine(surface: surface, compact: true) }
                    if let surface = pane.surface { AgentBudgetLine(surface: surface, compact: true) }
                }
            }
        }
    }

    private var needsYou: Bool {
        pane.agent?.activity == .needsPermission || pane.agent?.activity == .needsInput
    }

    /// The line under a sole row's title: what the agent is at, or its task when the title is
    /// only a folder. Never the title again, and nothing for a terminal at its prompt.
    private func soleSubtitle(_ sole: Sole) -> String? {
        guard let agent = pane.agent else {
            if folderIsTheTitle { return nil }
            let title = VerticalTabGroup.cleanTitle(pane.title)
            return title == sole.title ? nil : title
        }
        let now = Self.now(agent)
        let elsewhere = agent.veniceModel != nil || agent.localCodex != nil || agent.localModel != nil || agent.isCloudChat
        if taskInHeader || (agent.task == nil && !elsewhere) { return now }
        let doing = Self.doing(agent, title: pane.title)
        return doing == sole.title ? now : doing
    }

    /// The floating ⋮ / × controls shown on the hovered row.
    private var hoverChip: some View {
        HStack(spacing: 0) {
            chipButton(.code, help: "Open this folder in the code editor") {
                overlay.dismissAll()
                EditorPanel.shared.show(from: controller, folder: pane.pwd)
            }
            chipButton(.more, help: "More") {
                overlay.dismissAll()
                overlay.menu = .init(
                    controller: controller,
                    pane: pane,
                    tabColor: tabColor,
                    anchor: CGRect(x: frame.maxX - 56, y: frame.minY + 4, width: 26, height: 26))
            }
            chipButton(.close, help: controller.surfaceTree.count > 1 ? "Close Pane" : "Close Tab") {
                overlay.dismissAll()
                if controller.surfaceTree.count > 1, let surface = pane.surface {
                    controller.closeSurface(surface)
                } else {
                    controller.closeTab(nil)
                }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.ink))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.lineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topTrailing)))
    }

    private func chipButton(_ icon: PixelIcon, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ChipIcon(icon: icon)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var avatar: some View {
        VerticalTabAvatar(
            agent: pane.agent?.kind,
            mood: AgentMood(pane.agent),
            badge: pane.badge,
            palette: palette,
            size: 18,
            local: pane.agent?.localModel != nil)
    }

    /// Two lines: what the session is doing, then who is doing it and for how long.
    private var expandedBody: some View {
        HStack(alignment: .top, spacing: 8) {
            avatar.padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                primaryLine
                HStack(spacing: 6) {
                    if !folderIsTheTitle {
                        VerticalTabKindLabel(agent: pane.agent, palette: palette, place: place, detailShown: !taskInHeader)
                    }
                    ProjectCheckMark(surface: pane.surface, activity: pane.agent?.activity, compact: true)
                    OrchestratorWireMark(surface: pane.surface)
                    Spacer(minLength: 4)
                    // A pending review already counts the changes.
                    ReviewOrDiffChip(surface: pane.surface) { diffChip }
                    if let agent = pane.agent, agent.activity != .ready {
                        ElapsedText(since: agent.since)
                            .font(Tellurion.font(.micro)).monospacedDigit()
                            .foregroundColor(Tellurion.muted)
                            .fixedSize()
                    }
                }
                // A review loop it's in, and messages waiting to be typed into it.
                if let surface = pane.surface { AgentMessagesLine(surface: surface, compact: true) }
                // Files another agent is changing too.
                if let surface = pane.surface { AgentConflictLine(surface: surface, compact: true) }
                // Its budget, when one applies: the meter, and what to do at the cap.
                if let surface = pane.surface { AgentBudgetLine(surface: surface, compact: true) }
            }
        }
    }

    private var condensedBody: some View {
        HStack(spacing: 8) {
            avatar
            primaryLine
            Spacer(minLength: 4)
            diffChip
        }
    }

    /// A plain terminal at its prompt is titled with its folder: saying the folder again on a
    /// second line adds nothing, so the row is the folder's name alone.
    private var folderIsTheTitle: Bool {
        pane.agent == nil && Self.isFolder(title: pane.title)
    }

    static func isFolder(title: String) -> Bool {
        let title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty || title.hasPrefix("/") || title.hasPrefix("~") || title.hasPrefix("…")
    }

    /// The folder's own name, for a row that is only its folder.
    static func folderName(_ pwd: String?) -> String {
        guard let pwd, !pwd.isEmpty else { return "Terminal" }
        if pwd == FileManager.default.homeDirectoryForCurrentUser.path { return "~" }
        let name = (pwd as NSString).lastPathComponent
        return name.isEmpty ? "/" : name
    }

    /// Where the session is, when that isn't where its tab is: a plain terminal's folder, or
    /// another branch than the tab's.
    private var place: String? {
        if pane.agent == nil { return pane.pwd.map(Self.abbreviate) ?? "~" }
        guard pane.pwd != tabPwd, let branch = gitInfo?.branch, branch != git.info(for: tabPwd)?.branch else { return nil }
        return branch
    }

    /// The agent's task, or where it runs: a model chat's pane is titled by Claude Code, so it
    /// says where the model is instead.
    private static func doing(_ agent: VerticalTabAgentInfo, title: String) -> String {
        let prefix = agent.veniceModel != nil ? "Venice · " : agent.localCodex != nil ? "Local · " : ""
        if let task = agent.task { return prefix + task }
        if agent.isCloudChat { return prefix + "Running on Venice" }
        if agent.localModel != nil { return prefix + "Running on this Mac" }
        return prefix + VerticalTabGroup.cleanTitle(title)
    }

    /// What the agent is at this moment: what it waits on, the last thing it did, or its state.
    private static func now(_ agent: VerticalTabAgentInfo) -> String {
        if let detail = agent.detail, !detail.isEmpty { return detail }
        if agent.activity == .working, let action = agent.lastAction, !action.isEmpty { return action }
        switch agent.activity {
        case .ready: return "Waiting for a prompt"
        case .working: return "Thinking"
        case .needsPermission: return "Asking for permission"
        case .needsInput: return "Asking a question"
        case .done: return "Finished"
        case .failed: return "Stopped on an error"
        }
    }

    /// What the pane is doing: the agent's task, or the terminal's title/command.
    @ViewBuilder
    private var primaryLine: some View {
        if let agent = pane.agent {
            Text(taskInHeader ? Self.now(agent) : Self.doing(agent, title: pane.title))
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.text.opacity(isSelected ? 1 : 0.88))
                .lineLimit(1)
                .truncationMode(.tail)
        } else {
            Text(folderIsTheTitle ? Self.folderName(pane.pwd) : pane.title)
                .help(pane.pwd.map(Self.abbreviate) ?? pane.title)
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.text.opacity(isSelected ? 1 : 0.88))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    @ViewBuilder
    private var diffChip: some View {
        if let gitInfo, gitInfo.added > 0 || gitInfo.removed > 0 {
            HStack(spacing: 3) {
                if gitInfo.added > 0 { Text("+\(gitInfo.added)") }
                if gitInfo.removed > 0 { Text("−\(gitInfo.removed)") }
            }
            .font(Tellurion.font(.micro)).monospacedDigit()
            .foregroundColor(Tellurion.muted)
            .help("Lines added and removed, not yet committed")
            .fixedSize()
        }
    }

    private func focus() {
        SidebarPages.shared.close()
        guard let window = controller.window else { return }
        window.showAsSelectedTab()
        if let surface = pane.surface { Ghostty.moveFocus(to: surface) }
    }

    static func abbreviate(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
#endif
