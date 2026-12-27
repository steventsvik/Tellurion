#if os(macOS)
import AppKit

/// One-click arrangements of a board's terminals, as a tiling window manager has them. Tiles
/// only move and change size: nothing is closed, restarted or typed into.
enum BoardLayout: String, CaseIterable, Identifiable {
    case grid, columns, rows, main, equalize, fit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grid: return "Grid"
        case .columns: return "Columns"
        case .rows: return "Rows"
        case .main: return "Main and Stack"
        case .equalize: return "Equalize Sizes"
        case .fit: return "Fit to Window"
        }
    }

    var detail: String {
        switch self {
        case .grid: return "Equal tiles that fill the window"
        case .columns: return "Side by side, the window's full height"
        case .rows: return "One above the other, the window's full width"
        case .main: return "The terminal you're in, large, with the others beside it"
        case .equalize: return "Every terminal the same size, in the order they're in"
        case .fit: return "As they're arranged now, scaled to fill the window"
        }
    }

    var symbol: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .columns: return "rectangle.split.3x1"
        case .rows: return "rectangle.split.1x2"
        case .main: return "rectangle.leadinghalf.inset.filled"
        case .equalize: return "equal.square"
        case .fit: return "rectangle.inset.filled"
        }
    }

    /// No tile is made smaller than this: with more tiles than the window holds at that size,
    /// the arrangement is larger than the window and the board zooms out to show it.
    static let smallest = CGSize(width: 420, height: 260)

    /// With ⌥⌘: the layouts are 1 to 6, in the order of the menu.
    var key: String { Self.allCases.firstIndex(of: self).map { String($0 + 1) } ?? "" }
    var keys: String { "⌥⌘" + key }

    /// The digit on a key of the top row, 1 to 6, whatever the keyboard layout types with it.
    static func digit(keyCode: UInt16) -> String? {
        [18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6"][keyCode]
    }

    /// Zooming out to see the whole board. Not a layout: nothing moves or changes size, which
    /// is why it has a symbol of its own and not Fit to Window's.
    static let showEverythingSymbol = "arrow.up.left.and.down.right.magnifyingglass"
    static let nothingToArrange = "No open terminals to arrange"
    /// How much of the width the large tile of `main` takes.
    static let mainShare: CGFloat = 0.6

    struct Tile: Equatable {
        let id: UUID
        var frame: CGRect
    }

    /// Tiles in the order they're read: by row, then left to right.
    static func reading(_ tiles: [Tile]) -> [Tile] {
        tiles.sorted { a, b in
            abs(a.frame.minY - b.frame.minY) > 60 ? a.frame.minY < b.frame.minY : a.frame.minX < b.frame.minX
        }
    }

    /// Where each tile goes. `tiles` come in the order they're laid out, the main one first;
    /// `window` is the room the board's view has, in points. The arrangement starts where the
    /// tiles' own top left corner was.
    func frames(_ tiles: [Tile], window: CGSize, gap: CGFloat) -> [UUID: CGRect] {
        guard let first = tiles.first else { return [:] }
        let bounds = tiles.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        let room = CGSize(width: max(window.width, Self.smallest.width), height: max(window.height, Self.smallest.height))
        let cells: [CGRect]
        switch self {
        case .grid:
            cells = Self.grown(tiles.count, room: room, gap: gap) { Self.grid($0, in: $1, columns: Self.columns(for: $0, in: $1, gap: gap), gap: gap) }
        case .columns:
            cells = Self.grown(tiles.count, room: room, gap: gap) { Self.grid($0, in: $1, columns: $0, gap: gap) }
        case .rows:
            cells = Self.grown(tiles.count, room: room, gap: gap) { Self.grid($0, in: $1, columns: 1, gap: gap) }
        case .main:
            cells = Self.mainAndStack(tiles.count, in: room, gap: gap)
        case .equalize:
            let width = max(tiles.map(\.frame.width).reduce(0, +) / CGFloat(tiles.count), Self.smallest.width).rounded()
            let height = max(tiles.map(\.frame.height).reduce(0, +) / CGFloat(tiles.count), Self.smallest.height).rounded()
            let columns = tiles.count <= 3 ? tiles.count : Int(ceil(Double(tiles.count).squareRoot()))
            cells = tiles.indices.map { index in
                CGRect(x: CGFloat(index % columns) * (width + gap), y: CGFloat(index / columns) * (height + gap), width: width, height: height)
            }
        case .fit:
            guard bounds.width > 0, bounds.height > 0 else { return [:] }
            // As large as the window allows, and no tile under the smallest.
            let least = max(Self.smallest.width / (tiles.map(\.frame.width).min() ?? 1), Self.smallest.height / (tiles.map(\.frame.height).min() ?? 1))
            let scale = max(min(room.width / bounds.width, room.height / bounds.height), least)
            cells = tiles.map { tile in
                CGRect(x: ((tile.frame.minX - bounds.minX) * scale).rounded(), y: ((tile.frame.minY - bounds.minY) * scale).rounded(),
                       width: (tile.frame.width * scale).rounded(), height: (tile.frame.height * scale).rounded())
            }
        }
        var frames: [UUID: CGRect] = [:]
        for (tile, cell) in zip(tiles, cells) { frames[tile.id] = cell.offsetBy(dx: bounds.minX, dy: bounds.minY) }
        return frames
    }

    /// `layout` in `room`, or in as much more as it takes, in the same proportions, for every
    /// cell to be the smallest size at least.
    private static func grown(_ count: Int, room: CGSize, gap: CGFloat, _ layout: (Int, CGSize) -> [CGRect]) -> [CGRect] {
        let cells = layout(count, room)
        let width = cells.map(\.width).min() ?? smallest.width, height = cells.map(\.height).min() ?? smallest.height
        let scale = max(1, smallest.width / max(width, 1), smallest.height / max(height, 1))
        guard scale > 1 else { return cells }
        // The gaps don't grow, so a little more than the scale is needed: once more settles it.
        let larger = layout(count, CGSize(width: room.width * scale, height: room.height * scale))
        let again = max(1, smallest.width / max(larger.map(\.width).min() ?? 1, 1), smallest.height / max(larger.map(\.height).min() ?? 1, 1))
        return again > 1.001 ? layout(count, CGSize(width: room.width * scale * again, height: room.height * scale * again)) : larger
    }

    /// The number of columns whose cells are nearest a terminal's usual shape.
    static func columns(for count: Int, in room: CGSize, gap: CGFloat) -> Int {
        guard count > 1 else { return 1 }
        let wanted: CGFloat = 1.6
        func off(_ columns: Int) -> CGFloat {
            let rows = Int(ceil(Double(count) / Double(columns)))
            let width = (room.width - CGFloat(columns - 1) * gap) / CGFloat(columns)
            let height = (room.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
            guard width > 0, height > 0 else { return .greatestFiniteMagnitude }
            return abs(log(width / height / wanted))
        }
        return (1...count).min { off($0) < off($1) } ?? 1
    }

    /// Equal rows of equal cells. A last row with fewer tiles shares the whole width.
    static func grid(_ count: Int, in room: CGSize, columns: Int, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let columns = min(max(columns, 1), count)
        let rows = Int(ceil(Double(count) / Double(columns)))
        let height = (room.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
        return (0..<count).map { index in
            let row = index / columns
            let inRow = row == rows - 1 ? count - row * columns : columns
            let width = (room.width - CGFloat(inRow - 1) * gap) / CGFloat(inRow)
            return CGRect(x: (CGFloat(index % columns) * (width + gap)).rounded(), y: (CGFloat(row) * (height + gap)).rounded(),
                          width: width.rounded(.down), height: height.rounded(.down))
        }
    }

    /// The main tile is never more than this many times the size it has when everything fits
    /// the window: past that it's the stack that needs the room, not the main terminal.
    static let mainCap: CGFloat = 1.5

    /// The first tile large on the left, the others stacked on the right. With more than fit
    /// in one column at a usable size, the stack wraps into two or more columns, whichever
    /// needs the board zoomed out least, and the main tile stops growing at `mainCap`.
    static func mainAndStack(_ count: Int, in room: CGSize, gap: CGFloat) -> [CGRect] {
        guard count > 1 else { return count == 1 ? [CGRect(origin: .zero, size: room)] : [] }
        let others = count - 1
        /// How much larger than the room the arrangement has to be with that many stack columns.
        func scale(_ columns: Int) -> CGFloat {
            let rows = CGFloat(Int(ceil(Double(others) / Double(columns))))
            let height = rows * smallest.height + (rows - 1) * gap
            let width = CGFloat(columns) * smallest.width + CGFloat(columns) * gap + smallest.width * 1.3
            return max(1, height / room.height, width / room.width)
        }
        var columns = 1
        for candidate in 1...min(others, 4) where scale(candidate) < scale(columns) - 0.01 { columns = candidate }
        let total = CGSize(width: room.width * scale(columns), height: room.height * scale(columns))
        let least = CGFloat(columns) * smallest.width + CGFloat(columns - 1) * gap
        var side = max(least, (total.width - gap) * (1 - mainShare))
        var mainWidth = total.width - gap - side
        // Never capped under what makes it the main one: wider than the smallest tile, as
        // `scale` allowed for, however little room the window has.
        let cap = CGSize(width: max((room.width - gap) * mainShare * mainCap, smallest.width * 1.3),
                         height: max(room.height * mainCap, smallest.height))
        if mainWidth > cap.width {
            side += mainWidth - cap.width
            mainWidth = cap.width
        }
        mainWidth = mainWidth.rounded(.down)
        // And no stack tile wider than it: a stack with room to spare stays narrower.
        side = min(side, CGFloat(columns) * mainWidth + CGFloat(columns - 1) * gap)
        // The stack is as tall as the main tile, or as tall as its rows need at their least.
        let rows = CGFloat(Int(ceil(Double(others) / Double(columns))))
        let mainHeight = min(total.height, cap.height).rounded(.down)
        let stackHeight = max(mainHeight, rows * smallest.height + (rows - 1) * gap)
        // Equal cells, a short last row included: stretched over the stack's whole width (as
        // the grid layout does) its tile would be wider than the main one.
        let width = ((side - CGFloat(columns - 1) * gap) / CGFloat(columns)).rounded(.down)
        let height = ((stackHeight - (rows - 1) * gap) / rows).rounded(.down)
        let stack = (0..<others).map { index in
            CGRect(x: CGFloat(index % columns) * (width + gap), y: CGFloat(index / columns) * (height + gap), width: width, height: height)
        }
        return [CGRect(x: 0, y: 0, width: mainWidth, height: mainHeight)] + stack.map { $0.offsetBy(dx: mainWidth + gap, dy: 0) }
    }

    /// How far to move `rect` down for it to cover none of `obstacles`.
    static func clearance(of rect: CGRect, from obstacles: [CGRect], gap: CGFloat) -> CGFloat {
        var moved = rect
        for _ in 0..<obstacles.count {
            guard let hit = obstacles.filter({ $0.intersects(moved) }).map(\.maxY).max() else { break }
            moved.origin.y = hit + gap
        }
        return moved.minY - rect.minY
    }
}

extension BoardController {
    /// Arranges the board's terminals and shows them. Sketches, notes and labels stay where
    /// they are, and the arrangement goes below any it would cover. Undo puts the tiles back.
    func autoLayout(_ layout: BoardLayout) {
        guard let canvas else { return }
        let collapsed = collapsedTiles
        var tiles = BoardLayout.reading(model.surfaces.filter { !collapsed.contains($0.id) }.compactMap { view in
            model.frames[view.id].map { BoardLayout.Tile(id: view.id, frame: $0) }
        })
        guard !tiles.isEmpty else { return }
        // The terminal you're in is the main one.
        if layout == .main, let focused = focusedSurface?.id, let index = tiles.firstIndex(where: { $0.id == focused }) {
            tiles.insert(tiles.remove(at: index), at: 0)
        }
        // Clear of the tool palettes at the sides and the toolbar on top.
        let view = canvas.contentView.frame.size, chrome = Self.chrome
        let window = CGSize(width: view.width - chrome.side * 2, height: view.height - assistantBarHeight - chrome.top - chrome.bottom)
        var frames = layout.frames(tiles, window: window, gap: Self.gap)
        guard var all = frames.values.boundingRect else { return }
        let moving = Set(tiles.map(\.id)), nodes = Set(model.nodeIDs)
        let others = model.frames.filter { nodes.contains($0.key) && !moving.contains($0.key) }.values.map { $0.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2) }
        let down = BoardLayout.clearance(of: all, from: Array(others), gap: Self.gap)
        if down > 0 {
            frames = frames.mapValues { $0.offsetBy(dx: 0, dy: down) }
            all = all.offsetBy(dx: 0, dy: down)
        }
        let before = camera
        setFrames(frames, animated: true, undoAction: layout.title)
        // Undo puts the view back with the tiles: they'd otherwise return off screen.
        if let before { registerCameraUndo(before, action: layout.title) }
        let placed = model.frames.filter { frames[$0.key] != nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
            // Undone already (or moved since): the view has gone back with the tiles.
            guard let self, self.model.frames.filter({ placed[$0.key] != nil }) == placed else { return }
            self.zoom(toShow: all, animated: true)
        }
    }

    /// Where the view is: its zoom and its top left corner on the board.
    var camera: (zoom: CGFloat, origin: CGPoint)? {
        canvas.map { ($0.magnification, $0.contentView.bounds.origin) }
    }

    /// Part of the same undo step as the change it follows: undoing goes back to `camera`,
    /// and redoing to where the view was when it was undone.
    private func registerCameraUndo(_ camera: (zoom: CGFloat, origin: CGPoint), action: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            let now = target.camera
            target.show(camera)
            if let now { target.registerCameraUndo(now, action: action) }
        }
        undoManager.setActionName(action)
    }

    private func show(_ camera: (zoom: CGFloat, origin: CGPoint)) {
        guard let canvas, camera.zoom > 0 else { return }
        let size = canvas.contentView.frame.size
        let target = CGRect(origin: camera.origin, size: CGSize(width: size.width / camera.zoom, height: size.height / camera.zoom))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.allowsImplicitAnimation = true
            canvas.animator().magnify(toFit: target)
        } completionHandler: { [weak self] in
            self?.zoomDidSettle()
        }
    }

    /// What the board's own controls cover, in points of the window: the tool palettes at the
    /// sides, the top bar and toolbar above. (The agent bar below is measured as it changes.)
    static let chrome = (side: CGFloat(64), top: CGFloat(56), bottom: CGFloat(16))

    /// Zooms to show `rect` (on the board) clear of those controls, where `zoom(toFit:)` fills
    /// the whole view with it.
    func zoom(toShow rect: CGRect, animated: Bool) {
        guard let canvas, rect.width > 0, rect.height > 0 else { return }
        let size = canvas.contentView.frame.size, chrome = Self.chrome
        let free = max(size.height - assistantBarHeight, size.height / 2)
        let width = max(size.width - chrome.side * 2, 120), height = max(free - chrome.top - chrome.bottom, 120)
        let scale = min(max(min(width / rect.width, height / rect.height), canvas.minMagnification), canvas.maxMagnification)
        // The same rect with the controls' room around it, in board points at that zoom.
        zoom(toFit: CGRect(x: rect.minX - chrome.side / scale, y: rect.minY - chrome.top / scale,
                           width: rect.width + chrome.side * 2 / scale, height: rect.height + (chrome.top + chrome.bottom) / scale),
             animated: animated)
    }

    /// How many terminals a layout would move: the open ones (a collapsed tile stays put).
    var layoutCount: Int {
        let collapsed = collapsedTiles
        return model.surfaces.filter { !collapsed.contains($0.id) }.count
    }

    /// The layouts as a menu, for the board's right-click menu. Greyed out, saying why, with
    /// nothing to arrange.
    func autoLayoutMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let count = layoutCount
        if count == 0 { menu.addItem(Self.menuHeader(BoardLayout.nothingToArrange)) }
        for layout in BoardLayout.allCases {
            let item = ClosureMenuItem(layout.title, image: NSImage(systemSymbolName: layout.symbol, accessibilityDescription: nil)) { [weak self] in
                self?.autoLayout(layout)
            }
            item.toolTip = layout.detail
            item.keyEquivalent = layout.key
            item.keyEquivalentModifierMask = [.command, .option]
            item.isEnabled = count > 0
            menu.addItem(item)
        }
        return menu
    }

    /// ⌥⌘1 to ⌥⌘6 are the layouts in the order of the menu, and ⌥⌘M the Agent Map. Returns
    /// whether the key was one of them. Not while a page covers the board.
    func boardShortcut(_ key: String) -> Bool {
        guard !SidebarPages.shared.isShown(over: window) else { return false }
        if let layout = BoardLayout.allCases.first(where: { $0.key == key }) {
            if layoutCount == 0 { NSSound.beep() } else { autoLayout(layout) }
            return true
        }
        if key == "m" {
            showAgentMap()
            return true
        }
        return false
    }
}
#endif
