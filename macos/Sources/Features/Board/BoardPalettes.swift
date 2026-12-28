#if os(macOS)
import AppKit
import SwiftUI
import WebKit

/// What a click on the board does: select and move (the usual), or place something, or draw.
enum BoardTool: String, CaseIterable, Identifiable {
    case select, agent, group, terminal, text, pen, eraser, web, image, fit

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .agent: return "sparkle"
        case .group: return "square.grid.2x2"
        case .terminal: return "terminal"
        case .text: return "textformat"
        case .pen: return "pencil.tip"
        case .eraser: return "eraser"
        case .web: return "globe"
        case .image: return "photo"
        case .fit: return BoardLayout.showEverythingSymbol
        }
    }

    var title: String {
        switch self {
        case .select: return "Select (V)"
        case .agent: return "Agent: click where to start one, and pick which if you have several (A)"
        case .group: return "Group… (G)"
        case .terminal: return "Terminal: click to place (T)"
        case .text: return "Text: click to place a label (X)"
        case .pen: return "Pen (P)"
        case .eraser: return "Eraser (E)"
        case .web: return "Web: drag a box (W)"
        case .image: return "Image… (I)"
        case .fit: return "Show everything (F)"
        }
    }

    var key: String {
        switch self {
        case .select: return "v"
        case .agent: return "a"
        case .group: return "g"
        case .terminal: return "t"
        case .text: return "x"
        case .pen: return "p"
        case .eraser: return "e"
        case .web: return "w"
        case .image: return "i"
        case .fit: return "f"
        }
    }

    /// Off when its feature is turned off in Settings.
    var available: Bool {
        switch self {
        case .pen, .eraser, .text: return TellurionSettings.isOn(.ink)
        case .web: return TellurionSettings.isOn(.webTiles)
        default: return true
        }
    }

    /// The tools in the palette: those that wait for a click on the board. Group and Show
    /// Everything act at once, so they live in the toolbar (their keys, G and F, still work).
    static var palette: [BoardTool] { allCases.filter { $0.available && $0 != .group && $0 != .fit } }

    /// Stays on after use (drawing); the others go back to Select.
    var sticky: Bool { self == .pen || self == .eraser }
}

extension BoardController {
    /// Picks a tool. Actions (group, image, fit) run at once; placing tools wait for a click.
    func choose(_ tool: BoardTool) {
        guard tool.available else { return }
        switch tool {
        case .group:
            model.groupComposerPreset = nil
            model.showGroupComposer = true
            model.tool = .select
        case .image:
            model.tool = .select
            chooseImage(at: nil)
        case .fit:
            model.tool = .select
            fitAll()
        default:
            model.tool = model.tool == tool && tool != .select ? .select : tool
        }
    }

    /// A click on empty board with a placing tool. Returns whether it was used.
    func place(at point: CGPoint) -> Bool {
        switch model.tool {
        case .agent:
            model.tool = .select
            startAgent(at: point)
            return true
        case .terminal:
            model.tool = .select
            addTile(frame: freeSpot(size: Self.tileSize, near: nil, around: point))
            return true
        case .text:
            model.tool = .select
            addLabel(at: point)
            return true
        default:
            return false
        }
    }

    /// Picks a picture and puts it on the board (as a sketch holding it).
    func chooseImage(at point: CGPoint?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            let images = panel.urls.compactMap { NSImage(contentsOf: $0) }
            let at = point ?? self.canvas.map { CGPoint(x: $0.documentVisibleRect.midX, y: $0.documentVisibleRect.midY) } ?? .zero
            _ = self.drop([], images: images, at: at)
        }
    }

    /// V, A, G, T, X, P, E, W, I, F pick tools and Escape goes back to Select, when the
    /// keyboard is on the board itself (not a terminal, a field, a sketch or a web page).
    func installToolKeys() {
        guard toolKeyMonitor == nil else { return }
        toolCursor = model.$tool.removeDuplicates().sink { [weak self] _ in
            // After the change lands, so the views see the new tool.
            DispatchQueue.main.async {
                guard let document = self?.canvas?.documentView else { return }
                document.window?.invalidateCursorRects(for: document)
            }
        }
        toolKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            // Under a page the board is out of sight: its keys are the page's.
            if SidebarPages.shared.isShown(over: self.window) { return event }
            // ⌥⌘ and a key: the layouts and the Agent Map, wherever the keyboard is. The digits
            // by where the key is, so they work on keyboards that need Shift for a digit.
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .option],
               let key = BoardLayout.digit(keyCode: event.keyCode) ?? event.charactersIgnoringModifiers?.lowercased(),
               self.boardShortcut(key) { return nil }
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return event }
            if let view = self.window?.firstResponder as? NSView {
                if view is Ghostty.SurfaceView || view is NSTextView || view is NSTextField || view is SketchCanvasView { return event }
                // Keys typed into a web page are the page's.
                if sequence(first: view, next: \.superview).contains(where: { $0 is WKWebView }) { return event }
            }
            if event.keyCode == 53, self.model.tool != .select {
                self.model.tool = .select
                return nil
            }
            guard let key = event.charactersIgnoringModifiers?.lowercased(),
                  let tool = BoardTool.allCases.first(where: { $0.key == key }) else { return event }
            self.choose(tool)
            return nil
        }
    }
}

// MARK: - Left palette

/// The tools, in a floating column at the board's left edge.
struct BoardToolPalette: View {
    let controller: BoardController
    @ObservedObject var model: BoardModel
    @ObservedObject private var settings = TellurionSettings.shared

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 2) {
                ForEach(BoardTool.palette) { tool in
                    if tool == .text || tool == .web {
                        Rectangle().fill(Tellurion.line).frame(width: 18, height: 1).padding(.vertical, 3)
                    }
                    Button { controller.choose(tool) } label: {
                        Image(systemName: tool.symbol).font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(model.tool == tool ? Tellurion.ink : Tellurion.text.opacity(0.85))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(model.tool == tool ? Tellurion.core : .clear))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tool.title)
                    .accessibilityLabel(tool.title)
                }
            }
            .padding(5)
            .background(Capsule(style: .continuous).fill(Tellurion.panel.opacity(0.96)))
            .overlay(Capsule(style: .continuous).strokeBorder(Tellurion.lineStrong))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            if model.tool == .pen { inkFlyout }
        }
    }

    /// The pen's color and width.
    private var inkFlyout: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("COLOR").font(Tellurion.font(.micro, weight: .bold)).foregroundColor(Tellurion.dim).tracking(0.6)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 6), count: 4), spacing: 6) {
                ForEach(BoardInk.colors.indices, id: \.self) { index in
                    Button { model.inkColor = index } label: {
                        Circle().fill(Color(nsColor: BoardInk.color(index))).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(model.inkColor == index ? Tellurion.text : .clear, lineWidth: 2).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(BoardLabelView.colorNames[index])
                }
            }
            Text("WIDTH").font(Tellurion.font(.micro, weight: .bold)).foregroundColor(Tellurion.dim).tracking(0.6)
            HStack(spacing: 6) {
                ForEach(BoardInk.widths.indices, id: \.self) { index in
                    let width = BoardInk.widths[index]
                    Button { model.inkWidth = width } label: {
                        Circle().fill(Tellurion.text).frame(width: 3 + width, height: 3 + width)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control).strokeBorder(model.inkWidth == width ? Tellurion.core : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Width \(index + 1)")
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.lineStrong))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .transition(.opacity)
    }
}

// MARK: - Right palette

/// Board-wide tools, in a floating column at the board's right edge.
struct BoardSidePalette: View {
    let controller: BoardController
    @ObservedObject var model: BoardModel
    @ObservedObject private var settings = TellurionSettings.shared
    @State private var showLayers = false
    @State private var showDiagrams = false

    var body: some View {
        VStack(spacing: 2) {
            button("square.3.layers.3d", "Layers") { showLayers.toggle() }
                .popover(isPresented: $showLayers, arrowEdge: .leading) { BoardLayersList(controller: controller, model: model) }
            button("checklist", "Tasks") { showTasks() }
            if TellurionSettings.isOn(.missionMap) {
                button("point.3.filled.connected.trianglepath.dotted", "Mission Map") {
                    withAnimation(Motion.quick) { model.showMissionMap = true }
                }
            }
            if TellurionSettings.isOn(.documents) {
                button("doc.richtext", "Documents") { controller.showDocuments() }
            }
            if TellurionSettings.isOn(.diagrams) {
                button("flowchart", "Diagrams") { showDiagrams.toggle() }
                    .popover(isPresented: $showDiagrams, arrowEdge: .leading) {
                        StudioDiagramsPanel(diagrams: controller.diagrams) { showDiagrams = false }
                    }
            }
            button("folder", "Files and changes") { showFiles() }
            if TellurionSettings.isOn(.accounts) {
                button("person.2.circle", "Accounts") { model.showAccounts = true }
            }
            button("arrow.triangle.2.circlepath", "Review loop for the focused agent") { showLoops() }
        }
        .padding(5)
        .background(Capsule(style: .continuous).fill(Tellurion.panel.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(Tellurion.lineStrong))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12.5, weight: .medium))
                .foregroundColor(Tellurion.text.opacity(0.85))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func showTasks() {
        let menu = NSMenu()
        for card in model.cards where card.kind == .kanban || card.kind == .checklist {
            menu.addItem(ClosureMenuItem(card.title, image: NSImage(systemSymbolName: card.kind.symbol, accessibilityDescription: nil)) {
                controller.raise(id: card.id)
                controller.zoom(toNode: card.id)
            })
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ClosureMenuItem("New Kanban", image: nil) { controller.addCard(.kanban) })
        menu.addItem(ClosureMenuItem("New Checklist", image: nil) { controller.addCard(.checklist) })
        popUp(menu)
    }

    private func showFiles() {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Agent Map", image: nil) { controller.showAgentMap() })
        if let folder = (controller.focusedSurface ?? controller.model.focused?.value)?.pwd ?? controller.workspace.folder {
            menu.addItem(ClosureMenuItem("Show in Finder", image: nil) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
            })
        }
        if TellurionSettings.isOn(.review) {
            menu.addItem(ClosureMenuItem("Review Changes", image: nil) { ReviewInbox.toggle() })
        }
        popUp(menu)
    }

    private func showLoops() {
        guard let surface = controller.focusedSurface ?? controller.model.focused?.value else {
            NSSound.beep()
            return
        }
        PipelineSetup.show(writer: surface, in: controller)
    }

    private func popUp(_ menu: NSMenu) {
        guard let window = controller.window, let view = window.contentView else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        menu.popUp(positioning: nil, at: point, in: view)
    }
}

/// Everything on the board, to jump to.
private struct BoardLayersList: View {
    let controller: BoardController
    @ObservedObject var model: BoardModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("LAYERS").font(Tellurion.font(.micro, weight: .bold)).foregroundColor(Tellurion.dim).tracking(0.6)
                    .padding(.horizontal, 8).padding(.top, 4)
                ForEach(rows, id: \.id) { row in
                    Button {
                        controller.raise(id: row.id)
                        controller.zoom(toNode: row.id)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: row.symbol).font(.system(size: 10.5)).foregroundColor(Tellurion.muted).frame(width: 16)
                            Text(row.title).font(Tellurion.font(.label)).foregroundColor(Tellurion.text).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 8).frame(height: 26)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
        .frame(width: 240, height: min(CGFloat(rows.count) * 28 + 40, 420))
        .background(Tellurion.panel)
    }

    /// Front to back.
    private var rows: [(id: UUID, title: String, symbol: String)] {
        model.order.reversed().compactMap { id in
            if let surface = model.surfaces.first(where: { $0.id == id }) {
                return (id, controller.tileLabel(surface), "terminal")
            }
            if let card = model.cards.first(where: { $0.id == id }) { return (id, card.title, card.kind.symbol) }
            if let sketch = model.sketches.first(where: { $0.id == id }) { return (id, sketch.title, "scribble") }
            if let label = model.labels.first(where: { $0.id == id }) { return (id, label.text, "textformat") }
            return nil
        }
    }
}

// MARK: - Radial menu

/// ⌥-right-click on empty board: a ring of quick actions around the pointer.
struct BoardRadialMenu: View {
    let controller: BoardController
    @ObservedObject var model: BoardModel
    @ObservedObject private var settings = TellurionSettings.shared

    private struct Item {
        let symbol: String
        let title: String
        let run: (BoardController, CGPoint) -> Void
    }

    private static var items: [Item] { allItems.filter { $0.title != "Web" || TellurionSettings.isOn(.webTiles) } }

    private static let allItems: [Item] = [
        Item(symbol: "square.grid.2x2", title: "Group…") { board, _ in board.choose(.group) },
        Item(symbol: "sparkle", title: "Agent") { board, point in board.startAgent(at: point) },
        Item(symbol: "globe", title: "Web") { board, point in board.addWebTile(at: point) },
        Item(symbol: "photo", title: "Image…") { board, point in board.chooseImage(at: point) },
        Item(symbol: "plus.square.on.square", title: "Duplicate") { board, _ in
            if let surface = board.focusedSurface ?? board.model.focused?.value { board.duplicateTile(surface) }
        },
        Item(symbol: "ellipsis", title: "More") { board, point in board.showCanvasMenu(at: point) },
    ]

    var body: some View {
        if let radial = model.radial {
            ZStack {
                // A click anywhere else closes it.
                Color.black.opacity(0.001)
                    .onTapGesture { model.radial = nil }
                ForEach(Self.items.indices, id: \.self) { index in
                    let item = Self.items[index]
                    let angle = -Double.pi / 2 + Double(index) * 2 * Double.pi / Double(Self.items.count)
                    Button {
                        model.radial = nil
                        item.run(controller, radial.board)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.symbol).font(.system(size: 14, weight: .medium)).foregroundColor(Tellurion.text)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Tellurion.panel.opacity(0.97)))
                                .overlay(Circle().strokeBorder(Tellurion.lineStrong))
                                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                            Text(item.title).font(Tellurion.font(.caption, weight: .medium)).foregroundColor(Tellurion.muted)
                        }
                    }
                    .buttonStyle(.plain)
                    .position(x: radial.window.x + CGFloat(cos(angle)) * 70, y: radial.window.y + CGFloat(sin(angle)) * 70)
                    .accessibilityLabel(item.title)
                }
            }
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .onExitCommand { model.radial = nil }
        }
    }
}
#endif
