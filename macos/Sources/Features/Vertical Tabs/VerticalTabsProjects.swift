#if os(macOS)
import AppKit
import Combine
import os
import SwiftUI

/// Gathers tabs by the project they work in, so the sidebar can list each project's tabs
/// under its name.
///
/// A tab belongs to the project of its agent's folder (the repository root, or the folder
/// itself outside git), or else of its focused pane. A tab whose agent an orchestrator manages
/// belongs with that orchestrator's project, wherever the agent works, so a team is in one place.
/// The home folder and the folders above it aren't projects: tabs there are listed on their
/// own, but two or more with agents are gathered under the folder's name.
final class VerticalTabsProjects: ObservableObject {
    static let shared = VerticalTabsProjects()
    static let ungroupedKey = "VerticalTabsUngroupedProjects"

    struct Group: Equatable, Identifiable {
        /// The project's folder, compared ignoring case and symlinks.
        let id: String
        /// The project's folder as it is on disk.
        let root: String
        let name: String
        /// Its tabs, in no particular order (the sidebar orders them).
        let members: Set<ObjectIdentifier>
        /// Agent sessions working in the project (a tab can hold several, in splits).
        let agents: Int
        /// False for the home folder and the folders above it.
        var isProject = true
    }

    /// Where a folder belongs in the list.
    struct Place: Equatable {
        /// Compared ignoring case and symlinks.
        let id: String
        let root: String
        let isProject: Bool
    }

    /// A tab as grouping sees it.
    struct Tab {
        let id: ObjectIdentifier
        let place: Place
        /// How many of its agents belong in `place`.
        let agents: Int
        /// An orchestrator manages one of its panes.
        var managed = false
    }

    @Published private(set) var groups: [String: Group] = [:]
    private var tabGroup: [ObjectIdentifier: String] = [:]
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        let center = NotificationCenter.default
        Publishers.Merge5(
            center.publisher(for: VerticalTabsAgents.didChange).map { _ in () },
            // An agent taken on by an orchestrator, or let go, moves right away.
            ClassicOrchestrators.shared.$wired.map { _ in () },
            center.publisher(for: .verticalTabsNeedRefresh).map { _ in () },
            // A closed tab should leave its group right away, not on the next tick.
            center.publisher(for: NSWindow.willCloseNotification).map { _ in () },
            VerticalTabsTicker.shared.publisher)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] in self?.recompute() }
            .store(in: &cancellables)
        UserDefaults.standard.publisher(for: \.verticalTabsUngroupedProjects)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.recompute() }
            .store(in: &cancellables)
        DispatchQueue.main.async { [weak self] in self?.recompute() }
    }

    func group(for controller: TerminalController) -> Group? {
        tabGroup[ObjectIdentifier(controller)].flatMap { groups[$0] }
    }

    /// Stop grouping this project (it can be grouped again from the tab's menu).
    func ungroup(_ group: Group) {
        var list = UserDefaults.standard.verticalTabsUngroupedProjects
        list.append(group.id)
        UserDefaults.standard.verticalTabsUngroupedProjects = list
    }

    func regroup(_ id: String) {
        UserDefaults.standard.verticalTabsUngroupedProjects.removeAll { $0 == id }
    }

    /// Where a tab belongs: with its orchestrator's project when its agent is managed, else
    /// where its agent is, or else its focused pane. nil for a tab with no folder yet, and for
    /// the ones listed elsewhere.
    static func tab(_ controller: TerminalController) -> Tab? {
        guard !HermesSessions.shared.isHermes(controller),
              LocalhostSessions.shared.session(for: controller) == nil else { return nil }
        let surfaces = Array(controller.surfaceTree)
        let agentSurfaces = surfaces.filter { surface in
            guard let kind = VerticalTabsAgents.shared.info(for: surface)?.kind else { return false }
            return kind != .hermes
        }
        let managed = TellurionSettings.isOn(.orchestrator)
            ? surfaces.lazy.compactMap { ClassicOrchestrators.shared.orchestrator(wiring: $0.id)?.root }.first : nil
        guard let folder = managed ?? (agentSurfaces.first ?? controller.focusedSurface ?? surfaces.first)?.pwd else { return nil }
        let place = place(of: folder)
        let agents = managed != nil ? agentSurfaces.count
            : agentSurfaces.filter { $0.pwd.map { Self.place(of: $0).id } == place.id }.count
        return Tab(id: ObjectIdentifier(controller), place: place, agents: agents, managed: managed != nil)
    }

    /// Recent answers by root, for as long as the root itself stands: asked for every pane on
    /// every tick, and each answer is a look at the disk. Locked: unit tests ask from many threads at once.
    private static let canonicalRoots = OSAllocatedUnfairLock(uncheckedState: BoundedCache<String, (id: String, found: Date)>(limit: 256))

    /// Where a folder belongs: its repository, or the folder itself outside git.
    static func place(of folder: String) -> Place {
        let root = LocalhostProject(folder: folder).root
        let now = Date()
        let id: String
        if let known = canonicalRoots.withLockUnchecked({ $0.peek(root) }), now.timeIntervalSince(known.found) < LocalhostProject.knownFor {
            id = known.id
        } else {
            let found = ProjectPath.canonical(root)
            canonicalRoots.withLockUnchecked { $0[root] = (found, now) }
            id = found
        }
        return Place(id: id, root: root, isProject: isProject(id, home: ProjectPath.home))
    }

    /// Whether a folder, as they're compared, can be a project: not the home folder, nor one above it.
    static func isProject(_ id: String, home: String) -> Bool {
        id != home && id != "/" && !home.hasPrefix(id + "/")
    }

    /// The groups the tabs make. A project has one from its first tab; a folder that isn't a
    /// project (the home folder) only gathers its agents, when there's more than one: a plain
    /// shell often starts there on its way elsewhere, and would join and leave with each `cd`.
    static func gather(_ tabs: [Tab], ungrouped: Set<String>) -> [String: Group] {
        let gathered = tabs.filter { $0.place.isProject || $0.agents > 0 || $0.managed }
        return Dictionary(grouping: gathered, by: \.place.id).compactMapValues { tabs in
            guard let first = tabs.first, !ungrouped.contains(first.place.id), first.place.isProject || tabs.count > 1 else { return nil }
            let root = (tabs.last { $0.agents > 0 } ?? first).place.root
            return Group(id: first.place.id, root: root, name: ProjectPath.title(root), members: Set(tabs.map(\.id)),
                         agents: tabs.reduce(0) { $0 + $1.agents }, isProject: first.place.isProject)
        }
    }

    /// Tabs that are open. A closed tab's window can linger in the app's window list for a
    /// while after it closes.
    static var openControllers: [TerminalController] {
        // Each tab group's windows when one of them is on screen, none otherwise. Read once per
        // group: this is asked on every tick, and reading a group's windows again for each of
        // its tabs made the cost grow with the square of the number of tabs.
        var groups: [ObjectIdentifier: Set<ObjectIdentifier>] = [:]
        return TerminalController.all.filter { controller in
            guard let window = controller.window else { return false }
            if window.isVisible || window.isMiniaturized { return true }
            // A background tab isn't "visible", but it's still in its tab group.
            guard let group = window.tabGroup else { return false }
            let id = ObjectIdentifier(group)
            if groups[id] == nil {
                let windows = group.windows
                let shown = windows.contains { $0.isVisible || $0.isMiniaturized }
                let members: Set<ObjectIdentifier> = shown ? Set(windows.map { ObjectIdentifier($0) }) : []
                groups[id] = members
            }
            return groups[id]?.contains(ObjectIdentifier(window)) == true
        }
    }

    private func recompute() {
        // Grouping is across tabs (a tab's splits are already together).
        let next = Self.gather(Self.openControllers.compactMap(Self.tab),
                               ungrouped: Set(UserDefaults.standard.verticalTabsUngroupedProjects))
        guard next != groups else { return }
        tabGroup = [:]
        for group in next.values { for tab in group.members { tabGroup[tab] = group.id } }
        groups = next
    }
}

extension UserDefaults {
    @objc dynamic var verticalTabsUngroupedProjects: [String] {
        get { stringArray(forKey: VerticalTabsProjects.ungroupedKey) ?? [] }
        set { set(newValue, forKey: VerticalTabsProjects.ungroupedKey) }
    }
}

/// Comparing and naming project folders.
enum ProjectPath {
    /// A folder's path as the file system knows it, for comparing: symlinks resolved
    /// (/tmp is /private/tmp) and case ignored (macOS folders are case-insensitive, and a
    /// shell remembers the path the way it was typed).
    static func canonical(_ path: String) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let resolved = realpath(path, &buffer) != nil ? String(cString: buffer) : (path as NSString).standardizingPath
        return resolved.lowercased()
    }

    /// The folder's name as it's spelled on disk.
    static func displayName(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        return (try? url.resourceValues(forKeys: [.nameKey]).name) ?? url.lastPathComponent
    }

    /// What a list calls the folder: its name, and "Home" for the home folder, as a tab there is called.
    static func title(_ path: String) -> String {
        canonical(path) == home ? "Home" : displayName(path)
    }

    /// The home folder as project folders are compared. Asked for every pane on every tick.
    static let home = canonical(NSHomeDirectory())
}

// MARK: - Sidebar

/// A bracket around the tabs that work in one project, with the project's state at the top.
struct VerticalTabsProjectGroupView<Content: View>: View {
    let group: VerticalTabsProjects.Group
    let controllers: [TerminalController]
    let owner: TerminalController
    /// The project's tabs; told whether the header already names the branch they share.
    @ViewBuilder let content: (Bool) -> Content

    @AppStorage("VerticalTabsCollapsedProjects") private var collapsedList = ""
    @State private var summary = ProjectGroupSummary()
    @State private var hovering = false
    @ObservedObject private var localhost = LocalhostSessions.shared
    @ObservedObject private var looks = ProjectLooks.shared

    private var collapsed: Bool { collapsedList.split(separator: "\n").contains { $0 == group.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // A hairline sets each project apart from what is above it.
            Rectangle().fill(Tellurion.line).frame(height: 1).padding(.horizontal, 14).padding(.bottom, 6)
            header.padding(.horizontal, 14).padding(.bottom, 2)
            if !summary.overlaps.isEmpty { overlapWarning.padding(.horizontal, 14) }
            if !collapsed {
                content(summary.branch != nil)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 4)
        .onAppear(perform: update)
        .onReceive(VerticalTabsTicker.shared.publisher) {
            guard TestHooks.drawsHidden || owner.window?.occlusionState.contains(.visible) == true else { return }
            update()
        }
        .animation(Motion.settle, value: collapsed)
        .animation(Motion.quick, value: summary)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            headerRow
            statusLine.padding(.leading, 21)
            // Said once here when every tab of the project is on the same branch.
            if summary.branch != nil, let tab = controllers.first {
                TaskBranchLine(pwd: summary.branchPwd, controller: tab).padding(.leading, 21)
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(Motion.quick) { hovering = inside } }
        .onTapGesture(count: 2, perform: toggleCollapse)
        .contextMenu {
            if group.isProject {
                Button("Open \(group.name) in Code Editor") { EditorPanel.shared.show(from: owner, folder: group.root) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: group.root)]) }
            Divider()
            ProjectLookMenu(id: group.id)
            Divider()
            Button(collapsed ? "Show Tabs" : "Fold Tabs", action: toggleCollapse)
            Button("Don't Group \(group.name)") {
                withAnimation(Motion.settle) { VerticalTabsProjects.shared.ungroup(group) }
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 7) {
            ProjectIcon(look: looks.look(for: group.id))
            Text(group.name)
                .font(Tellurion.font(.body, weight: .semibold))
                .foregroundColor(Tellurion.text)
                .lineLimit(1)
                .truncationMode(.tail)
            if group.agents > 0 {
                Text("\(group.agents)")
                    .font(Tellurion.font(.caption)).monospacedDigit()
                    .foregroundColor(Tellurion.muted)
                    .help(group.agents == 1 ? "1 agent" : "\(group.agents) agents")
                    .fixedSize()
            }
            if let manager = ClassicOrchestrators.shared.orchestrator(root: group.root)?.name, TellurionSettings.isOn(.orchestrator) {
                Text(verbatim: manager).font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim).lineLimit(1)
                    .help("This folder's manager")
            }
            Spacer(minLength: 2)
            if let server = projectServer, let url = server.url {
                Button {
                    VisualFixPanel.shared.show(from: owner, url: url)
                } label: {
                    HStack(spacing: 3) {
                        PixelDot(color: Tellurion.live, size: 4)
                        Text(verbatim: ":\(url.port ?? 80)").font(Tellurion.font(.micro)).monospacedDigit().foregroundColor(Tellurion.muted)
                        PixelIconView(icon: .target, color: Tellurion.muted, pixel: 0.9)
                    }
                    .padding(.horizontal, 4).frame(height: 16)
                    .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("\(group.name) is live at \(LocalhostAddress.display(url)). Click to fix it visually")
                .fixedSize()
            }
            if hovering, group.isProject {
                headerButton(.code, help: "Open \(group.name) in the code editor") {
                    EditorPanel.shared.show(from: owner, folder: group.root)
                }
                .transition(.opacity)
            }
            Button(action: toggleCollapse) {
                PixelIconView(icon: collapsed ? .chevronRight : .chevronDown, color: Tellurion.muted, pixel: 1.25)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(collapsed ? "Show the project's tabs" : "Fold the project's tabs")
        }
    }

    /// "2 working · 1 waiting", with a live marker for each.
    private var statusLine: some View {
        HStack(spacing: 8) {
            if summary.working > 0 {
                HStack(spacing: 4) {
                    PixelSpinner(color: Tellurion.muted, pixel: 1.5)
                    Text("\(summary.working) working")
                }
            }
            if summary.waiting > 0 {
                HStack(spacing: 4) {
                    PixelDot(color: Tellurion.gold, blinking: true, size: 4, interval: 0.3)
                    Text("\(summary.waiting) waiting on you").foregroundColor(Tellurion.gold)
                }
            }
            if summary.done > 0 {
                HStack(spacing: 4) {
                    PixelDot(color: Tellurion.muted, size: 4)
                    Text("\(summary.done) done")
                }
            }
            if summary.working + summary.waiting + summary.done == 0 {
                Text((group.root as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
            }
        }
        .font(Tellurion.font(.caption))
        .foregroundColor(Tellurion.muted)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var overlapWarning: some View {
        HStack(alignment: .top, spacing: 6) {
            Text("!").font(Tellurion.font(.micro)).foregroundColor(Tellurion.ink)
                .frame(width: 13, height: 13).background(Tellurion.warn)
            Text("Both changed \(summary.overlaps.prefix(3).joined(separator: ", "))"
                 + (summary.overlaps.count > 3 ? " and \(summary.overlaps.count - 3) more" : "")
                 + ". Check they don't conflict.")
                .font(Tellurion.font(.micro))
                .foregroundColor(Tellurion.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.trailing, 10)
        .help("More than one agent in \(group.name) changed these files. Review before committing.")
        .onTapGesture { ReviewInbox.show() }
    }

    private func headerButton(_ icon: PixelIcon, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PixelIconView(icon: icon, color: Tellurion.text.opacity(0.85), pixel: 1.1)
                .frame(width: 20, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.lineStrong, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func toggleCollapse() {
        var ids = collapsedList.split(separator: "\n").map(String.init)
        if let index = ids.firstIndex(of: group.id) { ids.remove(at: index) } else { ids.append(group.id) }
        collapsedList = ids.joined(separator: "\n")
    }

    /// The project's running server, if one is live.
    private var projectServer: LocalhostSession? {
        localhost.sessions.last { $0.state == .live && ProjectPath.canonical($0.project.root) == group.id }
    }

    // MARK: State

    private func update() {
        var next = ProjectGroupSummary()
        var changedBy: [String: Set<ObjectIdentifier>] = [:]
        let open = VerticalTabsProjects.openControllers
        for controller in controllers where open.contains(where: { $0 === controller }) {
            for surface in controller.surfaceTree {
                guard let info = VerticalTabsAgents.shared.info(for: surface), info.kind != .hermes else { continue }
                switch info.activity {
                case .working: next.working += 1
                case .needsPermission, .needsInput: next.waiting += 1
                case .done: next.done += 1
                default: break
                }
                for file in ReviewInbox.shared.item(for: surface)?.files ?? [] {
                    changedBy[file.path, default: []].insert(ObjectIdentifier(surface))
                }
            }
        }
        next.overlaps = changedBy.filter { $0.value.count > 1 }.map(\.key).sorted()
        // The branch, when every tab of the project is on the same one.
        let folders = controllers.map { Array($0.surfaceTree).first?.pwd }
        let branches = folders.map { VerticalTabsGit.shared.info(for: $0)?.branch }
        if let first = branches.first ?? nil, branches.allSatisfy({ $0 == first }) {
            next.branch = first
            next.branchPwd = folders.first ?? nil
        }
        if next != summary { summary = next }
    }
}

/// What a project's agents are up to.
struct ProjectGroupSummary: Equatable {
    enum State: Equatable { case idle, working, waiting }
    var working = 0
    var waiting = 0
    var done = 0
    /// Files more than one of the project's agents changed.
    var overlaps: [String] = []
    /// The branch every tab of the project is on, and a folder on it; nil when they differ.
    var branch: String?
    var branchPwd: String?

    var state: State { waiting > 0 ? .waiting : working > 0 ? .working : .idle }
}
#endif
