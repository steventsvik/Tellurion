#if os(macOS)
import AppKit
import SwiftUI

/// Boards grouped by project: a board's project is its folder's (the top of its git checkout).
/// The top bar of a board shows Home, its project, the project's other boards as tabs, how
/// many agents are live and when your usage resets; Home lists every project and its boards.
final class BoardProjectsIndex: ObservableObject {
    static let shared = BoardProjectsIndex()

    struct Project: Identifiable {
        let id: String
        let name: String
        let folder: String?
        var boards: [BoardWorkspace]
    }

    @Published private(set) var projects: [Project] = []
    private var observer: NSObjectProtocol?

    private init() {
        reload()
        observer = NotificationCenter.default.addObserver(forName: BoardController.boardsDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    static func key(of workspace: BoardWorkspace) -> String {
        workspace.folder.flatMap(BoardProjects.project(of:)) ?? workspace.folder ?? ""
    }

    func reload() {
        var byKey: [String: Project] = [:]
        for workspace in BoardStore.all() {
            let key = Self.key(of: workspace)
            let name = key.isEmpty ? "No project" : BoardProjects.name(key)
            byKey[key, default: Project(id: key, name: name, folder: key.isEmpty ? nil : key, boards: [])].boards.append(workspace)
        }
        projects = byKey.values.sorted { ($0.boards.first?.updated ?? .distantPast) > ($1.boards.first?.updated ?? .distantPast) }
    }

    func project(_ key: String) -> Project? { projects.first { $0.id == key } }
}

enum BoardHome {
    static func show() {
        AgentToolWindows.show(id: "board-home", title: "Tellurion", size: NSSize(width: 1000, height: 660)) {
            BoardHomeView()
        }
    }

    static var ghostty: Ghostty.App? { (NSApp.delegate as? AppDelegate)?.ghostty }

    /// Agents on an open board that need you.
    static func waiting(_ id: UUID) -> Int {
        guard let board = BoardController.all.first(where: { $0.workspace.id == id }) else { return 0 }
        return board.model.surfaces.filter { surface in
            VerticalTabsAgents.shared.info(for: surface).map { AgentAlerts.isWaiting($0.activity) } ?? false
        }.count
    }

    /// A new board in a project's folder.
    static func newBoard(in folder: String?) {
        guard let ghostty else { return }
        Board.newBoard(ghostty, folder: folder)
    }

    /// Asks for a project folder, then opens a board there.
    static func chooseProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open Project"
        panel.begin { response in
            if response == .OK, let url = panel.url {
                AgentTrust.chose(url.path)
                newBoard(in: url.path)
            }
        }
    }
}

// MARK: - Top bar

/// ← Home · project ⌄ · its boards as tabs · + · Close, then live agents and usage.
struct BoardTopBar: View {
    let controller: BoardController
    /// Not observed: the bar would redraw on every pan and zoom. It follows agents and tiles.
    let model: BoardModel
    @State private var liveCount = 0
    @State private var name = ""
    @State private var waiting: [UUID: Int] = [:]
    @ObservedObject private var index = BoardProjectsIndex.shared
    @ObservedObject private var usage = UsageMonitor.shared
    @ObservedObject private var settings = TellurionSettings.shared

    /// How much of the bar is drawn. It gets shorter as the window does, and never goes away:
    /// Home and the way to another board are always there.
    private enum Level { case full, medium, compact }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(.full)
            row(.medium)
            row(.compact)
        }
        .onReceive(model.$name.removeDuplicates()) { name = $0 }
        .onReceive(model.$agentTick) { _ in DispatchQueue.main.async { refreshCounts() } }
        .onReceive(model.$surfaces) { _ in DispatchQueue.main.async { refreshCounts() } }
    }

    private func row(_ level: Level) -> some View {
        let key = BoardProjectsIndex.key(of: controller.workspace)
        let project = index.project(key)
        return HStack(spacing: 6) {
            pill { BoardHome.show() } label: {
                if level == .compact { Image(systemName: "house") } else { Label("Home", systemImage: "chevron.left") }
            }
            .help("Home: every project and board")
            .accessibilityLabel("Home")
            if level == .compact {
                // This project's boards, the other projects, and a new board, in one menu.
                Menu {
                    ForEach(project?.boards ?? [], id: \.id) { board in
                        Button { open(board) } label: {
                            if board.id == controller.workspace.id { Label(board.name, systemImage: "checkmark") } else { Text(board.name) }
                        }
                    }
                    Button("New Board") { BoardHome.newBoard(in: project?.folder ?? controller.workspace.folder) }
                    Divider()
                    // What a right-click on a board's tab offers when the tabs are showing.
                    // This board is in a window already, so the others are what can be opened.
                    let others = (project?.boards ?? []).filter { $0.id != controller.workspace.id }
                    if !others.isEmpty {
                        Menu("Open in New Window") {
                            ForEach(others, id: \.id) { board in Button(board.name) { open(board, newWindow: true) } }
                        }
                    }
                    Button("Delete This Board…") { Board.delete(controller.workspace, from: controller) }
                    Divider()
                    projects
                } label: {
                    Label(name, systemImage: "square.grid.3x3.square").font(Tellurion.font(.label, weight: .medium))
                        .lineLimit(1).frame(maxWidth: 150)
                }
                .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                .boardPill()
                .help("This project's boards, and your other projects")
            } else {
                Menu { projects } label: {
                    Label(project?.name ?? "No project", systemImage: "folder").font(Tellurion.font(.label, weight: .medium))
                }
                .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                .boardPill()
                ForEach(project?.boards ?? [], id: \.id) { board in tab(board) }
                pill { BoardHome.newBoard(in: project?.folder ?? controller.workspace.folder) } label: { Image(systemName: "plus") }
                    .help("New board in this project")
                    .accessibilityLabel("New board in this project")
            }
            if level == .full {
                pill { controller.window?.performClose(nil) } label: { Label("Close", systemImage: "xmark") }
                Rectangle().fill(Tellurion.line).frame(width: 1, height: 18).padding(.horizontal, 2)
            }
            if level != .compact { live }
            if level == .full, let reset = soonestReset {
                pill { if TellurionSettings.isOn(.accounts) { model.showAccounts = true } } label: {
                    Label("resets \(Self.time(reset))", systemImage: "clock").font(Tellurion.font(.label))
                }
                .help("When your usage limit resets next. Click for accounts.")
            }
            if BoardStore.isReadOnly(controller.workspace.id) {
                let why = "Saved by a newer Tellurion: changes here aren't kept."
                Group {
                    if level == .full { Label(why, systemImage: "lock") } else { Image(systemName: "lock") }
                }
                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                .boardPill()
                .help(why)
                .accessibilityLabel(why)
            }
        }
        .fixedSize()
    }

    /// Your other projects, and a new one.
    @ViewBuilder
    private var projects: some View {
        ForEach(index.projects) { other in
            Button(other.name) {
                if let first = other.boards.first { open(first) }
            }
        }
        Divider()
        Button("New Project…") { BoardHome.chooseProject() }
    }

    private func open(_ board: BoardWorkspace, newWindow: Bool = false) {
        guard newWindow || board.id != controller.workspace.id, let ghostty = BoardHome.ghostty else { return }
        Board.reopen(ghostty, board, newWindow: newWindow)
    }

    private func refreshCounts() {
        let count = model.surfaces.filter { VerticalTabsAgents.shared.info(for: $0) != nil }.count
        if count != liveCount { liveCount = count }
        let boards = index.project(BoardProjectsIndex.key(of: controller.workspace))?.boards ?? []
        let counts = Dictionary(uniqueKeysWithValues: boards.map { ($0.id, BoardHome.waiting($0.id)) })
        if counts != waiting { waiting = counts }
    }

    private func tab(_ board: BoardWorkspace) -> some View {
        let current = board.id == controller.workspace.id
        let waiting = self.waiting[board.id] ?? 0
        return Button { open(board) } label: {
            HStack(spacing: 5) {
                Text(board.name).font(Tellurion.font(.label, weight: current ? .semibold : .regular)).lineLimit(1)
                if waiting > 0 {
                    Text("\(waiting)").font(Tellurion.font(.micro, weight: .bold)).foregroundColor(.white)
                        .padding(.horizontal, 5).frame(height: 15).background(Capsule().fill(Color.red))
                }
            }
            .foregroundColor(current ? Tellurion.text : Tellurion.muted)
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(current ? Tellurion.raised : Tellurion.panel.opacity(0.95)))
            .overlay(Capsule().strokeBorder(current ? Tellurion.core.opacity(0.7) : Tellurion.lineStrong))
        }
        .buttonStyle(.plain)
        // What the sidebar's list of boards offered, on the board itself.
        .contextMenu {
            Button("Open in New Window") { open(board, newWindow: true) }
            Divider()
            Button("Delete Board…") { Board.delete(board, from: controller) }
        }
    }

    private var live: some View {
        let count = liveCount
        return HStack(spacing: 5) {
            Circle().fill(count > 0 ? Color.green : Tellurion.dim).frame(width: 6, height: 6)
            Text("\(count) live").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
        }
        .boardPill()
        .help("Agents running on this board")
    }

    /// The next time any usage window resets.
    private var soonestReset: Date? {
        usage.entries.flatMap(\.windows).compactMap(\.resetsAt).filter { $0 > Date() }.min()
    }

    static func time(_ date: Date) -> String {
        let formatter = Calendar.current.isDateInToday(date) ? today : later
        return formatter.string(from: date)
    }

    private static let today = formatter("h:mma")
    private static let later = formatter("EEE h:mma")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = format
        formatter.amSymbol = "am"
        formatter.pmSymbol = "pm"
        return formatter
    }

    private func pill<Content: View>(_ action: @escaping () -> Void, @ViewBuilder label: () -> Content) -> some View {
        Button(action: action) {
            label().font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                .boardPill()
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    /// The top bar's capsule: the panel's color with a line around it.
    func boardPill(height: CGFloat = 28) -> some View {
        padding(.horizontal, 10).frame(height: height)
            .background(Capsule().fill(Tellurion.panel.opacity(0.95)))
            .overlay(Capsule().strokeBorder(Tellurion.lineStrong))
    }
}

// MARK: - Git chip

/// The board folder's branch and how much it has changed; click for the Git panel.
struct BoardGitChip: View {
    let controller: BoardController
    @ObservedObject private var git = VerticalTabsGit.shared
    @State private var showPanel = false

    var body: some View {
        let folder = controller.documentsProject
        if let folder, let info = git.info(for: folder) {
            Button { showPanel.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10.5, weight: .semibold))
                    Text(info.branch).font(Tellurion.mono(.label)).lineLimit(1)
                    if info.added + info.removed > 0 {
                        Text("+\(info.added) −\(info.removed)").font(Tellurion.mono(.caption)).foregroundColor(Tellurion.core)
                    }
                }
                .foregroundColor(Tellurion.text)
                .boardPill(height: 26)
            }
            .buttonStyle(.plain)
            .help("Changes in \((folder as NSString).abbreviatingWithTildeInPath)")
            .popover(isPresented: $showPanel) {
                GitPanelView(controller: controller, pwd: folder, root: git.root(for: folder) ?? folder) { showPanel = false }
            }
        } else {
            Color.clear.frame(width: 0, height: 0)
                .onAppear { if let folder { git.track(folder) } }
        }
    }
}

// MARK: - Home

/// Every project and its boards.
struct BoardHomeView: View {
    @ObservedObject private var index = BoardProjectsIndex.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Projects").font(Tellurion.font(.large, weight: .bold)).foregroundColor(Tellurion.text)
                    Text("Each project's boards. Open one to carry on where you left off.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
                Spacer()
                Button("New Project…") { BoardHome.chooseProject() }
                .buttonStyle(TellurionButtonStyle(prominent: true))
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14)], spacing: 14) {
                    ForEach(index.projects) { project in card(project) }
                }
            }
        }
        .padding(26)
        .frame(minWidth: 640, minHeight: 420)
        .background(Tellurion.ink)
        .onAppear { index.reload() }
    }

    private func card(_ project: BoardProjectsIndex.Project) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundColor(Tellurion.core)
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name).font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                    if let folder = project.folder {
                        Text((folder as NSString).abbreviatingWithTildeInPath).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.dim)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                Button { BoardHome.newBoard(in: project.folder) } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain).foregroundColor(Tellurion.muted).help("New board in this project")
            }
            ForEach(project.boards, id: \.id) { board in
                Button {
                    if let ghostty = BoardHome.ghostty { Board.reopen(ghostty, board) }
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(BoardController.all.contains { $0.workspace.id == board.id } ? Color.green : Tellurion.dim)
                            .frame(width: 6, height: 6)
                        Text(board.name).font(Tellurion.font(.body)).foregroundColor(Tellurion.text).lineLimit(1)
                        Spacer()
                        Text("\(board.tiles.count) tile\(board.tiles.count == 1 ? "" : "s")").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                        Text(board.updated, style: .relative).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.raised))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous).strokeBorder(Tellurion.line))
    }
}
#endif
