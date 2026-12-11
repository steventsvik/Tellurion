#if os(macOS)
import SwiftUI

/// Review as a pane beside the terminal: what the tab's agent changed in its last turn, or
/// since it started, without leaving the session. The full Review window is one click away.
final class ReviewPane: ObservableObject {
    static let shared = ReviewPane()
    static let widthKey = "ReviewPaneWidth"
    static let defaultWidth: Double = 420
    /// The most lines of one file the pane draws; the Review window has the rest.
    static let lineLimit = 400

    @Published private(set) var visibleTabs: Set<ObjectIdentifier> = []

    func isVisible(_ controller: BaseTerminalController) -> Bool {
        visibleTabs.contains(ObjectIdentifier(controller))
    }

    func toggle(_ controller: BaseTerminalController) {
        guard TellurionSettings.isOn(.review) || isVisible(controller) else { return }
        let id = ObjectIdentifier(controller)
        withAnimation(Motion.settle) {
            if visibleTabs.contains(id) { visibleTabs.remove(id) } else { visibleTabs.insert(id) }
        }
    }

    func closeAll() { visibleTabs = [] }

    /// What the pane shows.
    enum Mode: String, CaseIterable, Identifiable {
        /// Since the agent's last turn began.
        case turn
        /// Since the agent started on this work.
        case all

        var id: String { rawValue }
        var title: String { self == .turn ? "This turn" : "All changes" }
    }

    /// "3 files, +41 −7".
    static func summary(_ files: [ReviewFile]) -> String {
        guard !files.isEmpty else { return "No changes" }
        let added = files.reduce(0) { $0 + $1.added }, removed = files.reduce(0) { $0 + $1.removed }
        return "\(files.count) file\(files.count == 1 ? "" : "s"), +\(added) −\(removed)"
    }

    /// The lines of `file` the pane draws, and how many it leaves out.
    static func lines(of file: ReviewFile, limit: Int = lineLimit) -> (shown: [ReviewLine], hidden: Int) {
        let all = file.hunks.flatMap(\.lines)
        return (Array(all.prefix(limit)), max(0, all.count - limit))
    }
}

/// The pane as placed in the window: a resize handle and the pane.
struct ReviewPaneColumn: View {
    let controller: BaseTerminalController
    @AppStorage(ReviewPane.widthKey) private var width: Double = ReviewPane.defaultWidth
    @ObservedObject private var layout = WindowLayout.shared

    var body: some View {
        let left = layout.isLeftOfTerminal(.review)
        let handle = ColumnResizeHandle(color: Tellurion.line, width: $width, range: 300...760, onTrailingEdge: left)
        HStack(spacing: 0) {
            if !left { handle }
            ReviewPaneView(controller: controller).frame(width: CGFloat(width))
            if left { handle }
        }
        .transition(.move(edge: left ? .leading : .trailing).combined(with: .opacity))
    }
}

private struct ReviewPaneView: View {
    let controller: BaseTerminalController
    @ObservedObject private var inbox = ReviewInbox.shared
    @ObservedObject private var checkpoints = TurnCheckpoints.shared
    @State private var mode: ReviewPane.Mode = .turn
    @State private var turnFiles: [ReviewFile] = []
    @State private var turnTitle = ""
    @State private var loading = false
    @State private var open: Set<String> = []

    private var surface: Ghostty.SurfaceView? { controller.focusedSurface }
    private var item: ReviewItem? { surface.flatMap { inbox.item(for: $0) } }
    private var files: [ReviewFile] { mode == .turn ? turnFiles : item?.files ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $mode) {
                    ForEach(ReviewPane.Mode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer(minLength: 4)
                if let item {
                    Button("Open in Review") { ReviewInbox.show(selecting: item) }.buttonStyle(TellurionButtonStyle())
                        .help("Comment, accept, undo and commit in the Review window")
                }
                TellurionIconButtonLite(symbol: "xmark", help: "Close the Review pane") { ReviewPane.shared.toggle(controller) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(2)
                Text(loading ? "Reading the changes…" : ReviewPane.summary(files))
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if files.isEmpty, !loading {
                        Text(empty).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.top, 6)
                    }
                    ForEach(files) { file in
                        ReviewPaneFile(file: file, isOpen: open.contains(file.path)) {
                            if open.contains(file.path) { open.remove(file.path) } else { open.insert(file.path) }
                        }
                    }
                }
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Tellurion.ink)
        .onAppear(perform: load)
        // A new turn began, or the agent finished one: what changed is different now.
        .onChange(of: surface.map { checkpoints.list(for: $0).count } ?? 0) { _ in load() }
        .onChange(of: item?.files) { _ in load() }
        .onChange(of: surface.map(ObjectIdentifier.init)) { _ in load() }
    }

    private var headline: String {
        switch mode {
        case .turn: return turnTitle.isEmpty ? "The agent's last turn" : turnTitle
        case .all: return item.map { _ in "Since the agent started" } ?? "Nothing to review yet"
        }
    }

    private var empty: String {
        switch mode {
        case .turn:
            return surface.flatMap { checkpoints.lastTurn(for: $0) } == nil
                ? "When an agent in this session starts a turn, what it changes shows up here."
                : "This turn hasn't changed any files."
        case .all:
            return "When an agent in this session finishes a turn with changes, they are listed here."
        }
    }

    /// Reads what the last turn changed: two git commands, off the main thread, one at a time.
    private func load() {
        guard let surface, let checkpoint = checkpoints.lastTurn(for: surface) else {
            turnFiles = []
            turnTitle = ""
            return
        }
        turnTitle = checkpoint.title
        guard !loading else { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let current = ReviewInbox.snapshot(checkpoint.repoRoot, gitDir: checkpoint.gitDir)
            let files = current.map { ReviewInbox.diff(from: checkpoint.tree, to: $0, in: checkpoint.repoRoot, gitDir: checkpoint.gitDir) } ?? []
            DispatchQueue.main.async {
                loading = false
                turnFiles = files
                // The first file starts open, so there is something to read at once.
                if open.isEmpty, let first = files.first { open.insert(first.path) }
            }
        }
    }
}

private struct ReviewPaneFile: View {
    let file: ReviewFile
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .bold)).foregroundColor(Tellurion.muted).frame(width: 10)
                    Text(file.status.rawValue).font(Tellurion.mono(.caption)).foregroundColor(ReviewColors.status(file.status))
                    Text(file.name).font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text).lineLimit(1)
                    Text(file.folder).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 4)
                    Text("+\(file.added)").font(Tellurion.mono(.caption)).foregroundColor(ReviewColors.added)
                    Text("−\(file.removed)").font(Tellurion.mono(.caption)).foregroundColor(ReviewColors.removed)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(file.path), \(file.added) added, \(file.removed) removed")
            if isOpen {
                if file.isBinary {
                    Text("A binary file.").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .padding(.horizontal, 28).padding(.bottom, 6)
                } else {
                    let lines = ReviewPane.lines(of: file)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(lines.shown) { line in
                            let color: Color? = line.kind == .added ? ReviewColors.added : line.kind == .removed ? ReviewColors.removed : nil
                            Text((line.kind == .added ? "+ " : line.kind == .removed ? "− " : "  ") + line.text)
                                .font(Tellurion.mono(.caption))
                                .foregroundColor(color ?? Tellurion.text.opacity(0.7))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background((color ?? .clear).opacity(color == nil ? 0 : 0.09))
                        }
                        if lines.hidden > 0 {
                            Text("\(lines.hidden) more lines in the Review window.")
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).padding(.horizontal, 12).padding(.top, 4)
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
        }
    }
}

/// A small plain icon button for a pane's header.
private struct TellurionIconButtonLite: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundColor(Tellurion.muted)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
#endif
