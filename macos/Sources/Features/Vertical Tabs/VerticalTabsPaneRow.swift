#if os(macOS)
import AppKit
import Combine
import SwiftUI

// MARK: - Pane row

struct VerticalTabPaneRow: View {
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
#endif
