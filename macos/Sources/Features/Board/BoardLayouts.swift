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
        case .columns: return "Side by side, the window's full height; many wrap into a second row of columns"
        case .rows: return "One above the other, the window's full width; many wrap into a second column of rows"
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

    /// Whether a board can keep it as terminals open and close. Equalize Sizes and Fit to
    /// Window start from where the tiles are, so they're applied once.
    var keeps: Bool { self != .equalize && self != .fit }

    static let keepTitle = "Keep Arranged"
    static let keepDetail = "Arranges the terminals again when one opens or closes, or the window changes size. Moving or resizing a terminal or a group by hand turns it off."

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
    /// tiles' own top left corner was, or at `from`.
    func frames(_ tiles: [Tile], window: CGSize, gap: CGFloat, from: CGPoint? = nil) -> [UUID: CGRect] {
        guard let first = tiles.first else { return [:] }
        var bounds = tiles.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        if let from, self != .fit { bounds.origin = from }
        let room = CGSize(width: max(window.width, Self.smallest.width), height: max(window.height, Self.smallest.height))
        let cells: [CGRect]
        switch self {
        case .grid:
            cells = Self.grown(tiles.count, room: room, gap: gap) { Self.grid($0, in: $1, columns: Self.columns(for: $0, in: $1, gap: gap), gap: gap) }
        case .columns:
            let bands = Self.bands(for: tiles.count, in: room, gap: gap, sideBySide: true)
            cells = Self.grown(tiles.count, room: room, gap: gap) { Self.banded($0, in: $1, bands: bands, sideBySide: true, gap: gap) }
        case .rows:
            let bands = Self.bands(for: tiles.count, in: room, gap: gap, sideBySide: false)
            cells = Self.grown(tiles.count, room: room, gap: gap) { Self.banded($0, in: $1, bands: bands, sideBySide: false, gap: gap) }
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

    /// `layout` in `room`, or in as little more as it takes, in the same proportions, for
    /// every cell to be the smallest size at least.
    private static func grown(_ count: Int, room: CGSize, gap: CGFloat, _ layout: (Int, CGSize) -> [CGRect]) -> [CGRect] {
        func cells(_ scale: CGFloat) -> [CGRect] { layout(count, CGSize(width: room.width * scale, height: room.height * scale)) }
        /// How many times larger the cells would have to be.
        func short(_ cells: [CGRect]) -> CGFloat {
            max(1, smallest.width / max(cells.map(\.width).min() ?? smallest.width, 1), smallest.height / max(cells.map(\.height).min() ?? smallest.height, 1))
        }
        let first = cells(1)
        guard short(first) > 1 else { return first }
        // The gaps don't grow with the room, so that much is more than enough (a little less,
        // where cells are rounded down): the least that does is found between the two.
        var low: CGFloat = 1, high = short(first)
        high *= short(cells(high))
        for _ in 0..<14 {
            let middle = (low + high) / 2
            if short(cells(middle)) > 1 { low = middle } else { high = middle }
        }
        return cells(high)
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

    /// Equal rows of equal cells. A last row with fewer tiles is short: stretched over the
    /// whole width, one tile left over would be as wide as the window and a few lines high.
    static func grid(_ count: Int, in room: CGSize, columns: Int, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let columns = min(max(columns, 1), count)
        let rows = Int(ceil(Double(count) / Double(columns)))
        let height = (room.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
        return (0..<count).map { index in
            let row = index / columns
            let width = (room.width - CGFloat(columns - 1) * gap) / CGFloat(columns)
            return CGRect(x: (CGFloat(index % columns) * (width + gap)).rounded(), y: (CGFloat(row) * (height + gap)).rounded(),
                          width: width.rounded(.down), height: height.rounded(.down))
        }
    }

    /// Columns and Rows stay in one band until showing it would take the board zoomed out past
    /// this many times the window (to about two thirds); then they wrap.
    static let wrapPast: CGFloat = 1.5

    /// How many bands Columns (`sideBySide`) or Rows are in: one row of columns, or one column
    /// of rows, while that stays readable; else the fewest that do, or, with too many for
    /// any to, the number that needs the board zoomed out least.
    static func bands(for count: Int, in room: CGSize, gap: CGFloat, sideBySide: Bool) -> Int {
        guard count > 1 else { return 1 }
        // Along the band, and across the bands.
        let along = sideBySide ? (room.width, smallest.width) : (room.height, smallest.height)
        let across = sideBySide ? (room.height, smallest.height) : (room.width, smallest.width)
        func scale(_ bands: Int) -> CGFloat {
            let each = CGFloat(Int(ceil(Double(count) / Double(bands)))), bands = CGFloat(bands)
            return max(1, (each * along.1 + (each - 1) * gap) / along.0, (bands * across.1 + (bands - 1) * gap) / across.0)
        }
        if let fits = (1...count).first(where: { scale($0) <= wrapPast }) { return fits }
        var best = 1
        for candidate in 1...count where scale(candidate) < scale(best) - 0.01 { best = candidate }
        return best
    }

    /// Columns (`sideBySide`) in `bands` rows, or rows in `bands` columns: equal cells, filled
    /// left to right and then down, the order tiles are read in, so arranging them again
    /// moves nothing. A last line with fewer tiles keeps their size and stays short, so the
    /// columns still line up as columns and the rows as rows.
    static func banded(_ count: Int, in room: CGSize, bands: Int, sideBySide: Bool, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let each = Int(ceil(Double(count) / Double(min(max(bands, 1), count))))
        let bands = Int(ceil(Double(count) / Double(each)))
        let columns = sideBySide ? each : bands, rows = sideBySide ? bands : each
        let width = ((room.width - CGFloat(columns - 1) * gap) / CGFloat(columns)).rounded(.down)
        let height = ((room.height - CGFloat(rows - 1) * gap) / CGFloat(rows)).rounded(.down)
        return (0..<count).map { index in
            let column = index % columns, row = index / columns
            return CGRect(x: CGFloat(column) * (width + gap), y: CGFloat(row) * (height + gap), width: width, height: height)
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
        // Equal cells, a short last row included: stretched over the stack's whole width its
        // tile would be wider than the main one.
        let width = ((side - CGFloat(columns - 1) * gap) / CGFloat(columns)).rounded(.down)
        let height = ((stackHeight - (rows - 1) * gap) / rows).rounded(.down)
        let stack = (0..<others).map { index in
            CGRect(x: CGFloat(index % columns) * (width + gap), y: CGFloat(index / columns) * (height + gap), width: width, height: height)
        }
        return [CGRect(x: 0, y: 0, width: mainWidth, height: mainHeight)] + stack.map { $0.offsetBy(dx: mainWidth + gap, dy: 0) }
    }

    /// Whether a view at `camera` still shows the whole arrangement: a fit is on its way, or
    /// the view hasn't left where the last one put it (`fitted`).
    static func stillFitted(_ camera: (zoom: CGFloat, origin: CGPoint)?, fitted: (zoom: CGFloat, origin: CGPoint)?, pending: Int) -> Bool {
        if pending > 0 { return true }
        guard let fitted, let camera else { return false }
        return abs(fitted.zoom - camera.zoom) < 0.005 && abs(fitted.origin.x - camera.origin.x) < 2 && abs(fitted.origin.y - camera.origin.y) < 2
    }

    /// An orchestrator's card and where its agents are going.
    struct Lead {
        let id: UUID
        let size: CGSize
        let over: CGRect
    }

    /// Whether a card stands over those tiles: above them, and over their width or within a
    /// card's width of it (where a second orchestrator's card had to make room for the first).
    static func stands(_ card: CGRect, over tiles: CGRect) -> Bool {
        card.maxY <= tiles.minY + 1 && card.minX < tiles.maxX + card.width && card.maxX > tiles.minX - card.width
    }

    /// Where orchestrators' cards go for an arrangement in `all`: in a line above it, each over
    /// its own agents as nearly as the others and the arrangement's width allow.
    static func leads(_ leads: [Lead], above all: CGRect, gap: CGFloat) -> [UUID: CGRect] {
        var placed: [UUID: CGRect] = [:]
        var next = -CGFloat.greatestFiniteMagnitude
        for lead in leads.sorted(by: { ($0.over.midX, $0.id.uuidString) < ($1.over.midX, $1.id.uuidString) }) {
            let most = max(all.minX, all.maxX - lead.size.width)
            let x = max(min(max(lead.over.midX - lead.size.width / 2, all.minX), most), next).rounded()
            placed[lead.id] = CGRect(x: x, y: all.minY - gap * 4 - lead.size.height, width: lead.size.width, height: lead.size.height)
            next = x + lead.size.width + gap
        }
        return placed
    }

    /// How far to move `rect` down for it to cover none of `obstacles`.
    static func clearance(of rect: CGRect, from obstacles: [CGRect], gap: CGFloat) -> CGFloat {
        clearance(of: [rect], from: obstacles, gap: gap)
    }

    /// How far to move `rects` down, together, for none of them to cover any of `obstacles`.
    /// Only where one of them is counts: the room between and beside them is free.
    static func clearance(of rects: [CGRect], from obstacles: [CGRect], gap: CGFloat) -> CGFloat {
        var down: CGFloat = 0
        for _ in 0..<obstacles.count * max(rects.count, 1) {
            let moved = rects.map { $0.offsetBy(dx: 0, dy: down) }
            // The most any one of them has to move to be below what it covers.
            let more = moved.compactMap { rect in
                obstacles.filter { $0.intersects(rect) }.map(\.maxY).max().map { $0 + gap - rect.minY }
            }.max()
            guard let more, more > 0 else { break }
            down += more
        }
        return down
    }
}

extension BoardController {
    /// Arranges the board's terminals and shows them. Sketches, notes and labels stay where
    /// they are, and the arrangement goes below any it would cover. Undo puts the tiles back.
    func autoLayout(_ layout: BoardLayout) {
        arrange(layout, mainIsFocused: true, undoable: true, kept: layout.keeps && model.keptLayout != nil)
        if layout.keeps { setLastLayout(layout) }
        // A board that keeps a layout keeps the one picked last; one that can't be kept ends it.
        if model.keptLayout != nil { keepLayout(layout.keeps ? layout : nil, undoable: true) }
    }

    /// Keep Arranged, on or off. On arranges the terminals now, in the layout picked last (a
    /// grid when none was).
    func toggleKeptLayout() {
        if model.keptLayout != nil { return keepLayout(nil, undoable: false) }
        let layout = model.lastLayout ?? .grid
        arrange(layout, mainIsFocused: true, undoable: true, kept: true)
        keepLayout(layout, undoable: true)
    }

    /// Changes the layout the board keeps. `undoable` makes it part of the undo step it comes
    /// with, so undoing a layout doesn't leave the board keeping it.
    func keepLayout(_ layout: BoardLayout?, undoable: Bool) {
        let old = model.keptLayout
        guard old != layout else { return }
        if undoable, let undoManager {
            undoManager.registerUndo(withTarget: self) { $0.keepLayout(old, undoable: true) }
        }
        setKeptLayout(layout)
    }

    /// The kept layout again, after terminals opened (`added`, which go last) or closed, or
    /// the window changed size. Nothing while a change is being undone: undo puts the tiles
    /// back where they were by itself.
    /// `placing`: an orchestrator's card that goes above the arrangement wherever it is now
    /// (a new one, whose agents the layout has just taken), and is shown with it.
    func keepArranged(added: Set<UUID>, removed: Set<UUID> = [], undoable: Bool = true, placing: Set<UUID> = []) {
        guard let layout = model.keptLayout, !closed, undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return }
        arrange(layout, last: added, gone: removed, mainIsFocused: false, undoable: undoable, unasked: true, kept: true, placing: placing)
    }

    /// A terminal moved or resized by hand ends the kept layout: the board is the user's to
    /// arrange again. (A note or a sketch isn't part of it.)
    func movedByHand(_ id: UUID) { movedByHand([id]) }

    /// The same for several at once: a group dragged by its header.
    func movedByHand(_ ids: [UUID]) {
        guard model.keptLayout != nil, model.surfaces.contains(where: { ids.contains($0.id) }) else { return }
        keepLayout(nil, undoable: false)
    }

    /// `last`: tiles that go after the others, in the order they were put down. `gone`: tiles
    /// that just closed, whose place still counts for where the arrangement starts.
    /// `mainIsFocused` makes the terminal you're in the main one; without it the one that is stays.
    /// `unasked`: nobody picked a layout just now, so the view only follows if it was still
    /// showing the whole arrangement (zoomed in on one terminal, you stay there).
    /// `kept`: the board keeps this layout, so a collapsed group's terminals have their places
    /// in it too. Hidden, they hold them: the main terminal is still the main one when its
    /// group opens again, and nothing has to move then. (A layout applied once leaves them be.)
    private func arrange(_ layout: BoardLayout, last: Set<UUID> = [], gone: Set<UUID> = [], mainIsFocused: Bool, undoable: Bool,
                         unasked: Bool = false, kept: Bool = false, placing: Set<UUID> = []) {
        guard let canvas else { return }
        let collapsed = kept ? [] : collapsedTiles
        let open = model.surfaces.filter { !collapsed.contains($0.id) }.compactMap { view in
            model.frames[view.id].map { BoardLayout.Tile(id: view.id, frame: $0) }
        }
        var tiles = BoardLayout.reading(open.filter { !last.contains($0.id) }) + BoardLayout.reading(open.filter { last.contains($0.id) })
        guard !tiles.isEmpty else { return }
        // The terminal you're in is the main one.
        if mainIsFocused, layout == .main, let focused = focusedSurface?.id, let index = tiles.firstIndex(where: { $0.id == focused }) {
            tiles.insert(tiles.remove(at: index), at: 0)
        }
        // Clear of the tool palettes at the sides and the toolbar on top.
        let view = canvas.contentView.frame.size, chrome = Self.chrome
        let window = CGSize(width: view.width - chrome.side * 2, height: view.height - assistantBarHeight - chrome.top - chrome.bottom)
        // New tiles were put wherever there was room, and a closed one may have been the
        // first: the arrangement stays where it was.
        let was = tiles.filter { !last.contains($0.id) }.map(\.frame) + gone.compactMap { model.frames[$0] }
        var frames = layout.frames(tiles, window: window, gap: Self.gap, from: last.isEmpty && gone.isEmpty ? nil : was.boundingRect?.origin)
        guard var all = frames.values.boundingRect else { return }
        // An orchestrator's card that stood over its agents goes with them.
        let teams = model.teams.compactMap { team -> BoardLayout.Lead? in
            guard let card = model.frames[team.id] else { return nil }
            let agents = team.members.map(\.tile).filter { frames[$0] != nil }
            guard let were = agents.compactMap({ model.frames[$0] }).boundingRect, let now = agents.compactMap({ frames[$0] }).boundingRect,
                  placing.contains(team.id) || BoardLayout.stands(card, over: were) else { return nil }
            return BoardLayout.Lead(id: team.id, size: card.size, over: now)
        }
        let cards = BoardLayout.leads(teams, above: all, gap: Self.gap)
        let moving = Set(tiles.map(\.id)).union(cards.keys), nodes = Set(model.nodeIDs)
        let others = model.frames.filter { nodes.contains($0.key) && !moving.contains($0.key) }.values.map { $0.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2) }
        // The arrangement and each card by itself: a note beside a card is in nobody's way.
        let down = BoardLayout.clearance(of: [all] + cards.values, from: Array(others), gap: Self.gap)
        frames.merge(cards) { tile, _ in tile }
        if down > 0 {
            frames = frames.mapValues { $0.offsetBy(dx: 0, dy: down) }
            all = all.offsetBy(dx: 0, dy: down)
        }
        // A card just put there is shown with the terminals; one that was there already is
        // a scroll away, and the terminals keep the window.
        let shown = cards.filter { placing.contains($0.key) }.values.reduce(all) { $0.union($1.offsetBy(dx: 0, dy: down)) }
        let before = viewRect
        let follows = !unasked || showsEverything
        let focused = focusedSurface, focusedWas = focused.flatMap { model.frames[$0.id] }
        setFrames(frames, animated: true, undoAction: undoable ? layout.title : nil)
        guard follows else {
            // The terminal you're in stays in view, at the zoom you had, if it moved.
            if let focused, !last.contains(focused.id), model.frames[focused.id] != focusedWas {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
                    // Unless a terminal opened since has the keyboard: the view went to that one.
                    if let self, self.focusedSurface === focused { self.reveal(focused) }
                }
            }
            return
        }
        // Undo puts the view back with the tiles: they'd otherwise return off screen.
        if undoable, let before { registerCameraUndo(before, action: layout.title) }
        let placed = model.frames.filter { frames[$0.key] != nil }
        model.fitsPending += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
            guard let self else { return }
            // Undone already (or moved since): the view has gone back with the tiles.
            guard self.model.frames.filter({ placed[$0.key] != nil }) == placed else { return self.model.fitsPending -= 1 }
            self.zoom(toShow: shown, animated: true)
            self.fitDidStart(settling: 0.4)
            self.model.fitsPending -= 1
        }
    }

    /// The view is on its way to showing everything: once it has settled, that's where it
    /// shows everything from, until the user moves it.
    func fitDidStart(settling: TimeInterval) {
        model.fitsPending += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + settling) { [weak self] in
            guard let self else { return }
            self.model.fitsPending -= 1
            if self.model.fitsPending == 0 { self.model.fittedCamera = self.camera }
        }
    }

    /// A board opened again with every terminal in view counts as showing everything, so a
    /// kept layout's next arrangement is followed (the window made smaller, a terminal opened).
    func viewDidRestore() {
        guard model.keptLayout != nil, let visible = viewRect,
              let tiles = model.surfaces.compactMap({ model.frames[$0.id] }).boundingRect, visible.contains(tiles) else { return }
        model.fittedCamera = camera
    }

    /// Whether the view is where a fit to the arrangement left it, or one is on its way: the
    /// user hasn't zoomed, panned or gone to a terminal since. A window that changed size
    /// still counts (the view's corner and zoom don't move with it).
    var showsEverything: Bool {
        BoardLayout.stillFitted(camera, fitted: model.fittedCamera, pending: model.fitsPending)
    }

    /// Where new terminals are to be shown: `area`, the place picked for them, or where a kept
    /// layout has put them since.
    func placed(_ views: [Ghostty.SurfaceView], in area: CGRect) -> CGRect {
        guard model.keptLayout != nil else { return area }
        return views.compactMap { model.frames[$0.id] }.boundingRect ?? area
    }

    /// Where the view is: its zoom and its top left corner on the board.
    var camera: (zoom: CGFloat, origin: CGPoint)? {
        canvas.map { ($0.magnification, $0.contentView.bounds.origin) }
    }

    /// The part of the board the view shows.
    var viewRect: CGRect? { canvas?.contentView.bounds }

    /// Part of the same undo step as the change it follows: undoing goes back to showing
    /// `view`, and redoing to what the view showed when it was undone. It is the part of the
    /// board that comes back, not the zoom: in a window made smaller since, the same zoom
    /// would leave tiles that were in view outside it.
    private func registerCameraUndo(_ view: CGRect, action: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            let now = target.viewRect
            target.show(view)
            if let now { target.registerCameraUndo(now, action: action) }
        }
        undoManager.setActionName(action)
    }

    private func show(_ target: CGRect) {
        guard let canvas, target.width > 0, target.height > 0 else { return }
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

    /// How many terminals a layout would move: the open ones (a collapsed tile stays put,
    /// unless the board keeps the layout).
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
            item.state = model.keptLayout == layout ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let keep = ClosureMenuItem(BoardLayout.keepTitle, image: NSImage(systemSymbolName: "pin", accessibilityDescription: nil)) { [weak self] in
            self?.toggleKeptLayout()
        }
        keep.toolTip = BoardLayout.keepDetail
        keep.state = model.keptLayout != nil ? .on : .off
        keep.isEnabled = count > 0 || model.keptLayout != nil
        menu.addItem(keep)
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
