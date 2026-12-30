#if os(macOS)
import AppKit
import Combine
import SwiftUI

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

// MARK: - Tab group

struct VerticalTabGroup: View {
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

#endif
