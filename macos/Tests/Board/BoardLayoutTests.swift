import Foundation
import Testing
@testable import Ghostty

/// Where Auto Layout puts a board's terminals.
struct BoardLayoutTests {
    private let window = CGSize(width: 1600, height: 900)
    private let gap: CGFloat = 28

    /// `count` tiles of the board's usual size, scattered, the first at 1000, 2000.
    private func tiles(_ count: Int) -> [BoardLayout.Tile] {
        (0..<count).map { index in
            BoardLayout.Tile(id: UUID(), frame: CGRect(x: 1000 + CGFloat(index % 3) * 2200 + CGFloat(index % 3) * 13, y: 2000 + CGFloat(index / 3) * 700,
                                                       width: 720 + CGFloat(index) * 40, height: 440 - CGFloat(index) * 10))
        }
    }

    private func overlaps(_ frames: [CGRect]) -> Bool {
        frames.indices.contains { a in frames.indices.contains { b in a < b && frames[a].insetBy(dx: 1, dy: 1).intersects(frames[b]) } }
    }

    @Test(arguments: BoardLayout.allCases, [1, 2, 3, 4, 5, 7, 12, 30])
    func everyTileHasAPlaceOfItsOwn(_ layout: BoardLayout, _ count: Int) {
        let tiles = tiles(count)
        let frames = layout.frames(tiles, window: window, gap: gap)
        #expect(Set(frames.keys) == Set(tiles.map(\.id)))
        #expect(!overlaps(Array(frames.values)))
        #expect(frames.values.allSatisfy { $0.width >= BoardLayout.smallest.width - 1 && $0.height >= BoardLayout.smallest.height - 1 })
        // It starts where the tiles were.
        let all = frames.values.reduce(CGRect.null) { $0.union($1) }
        #expect(abs(all.minX - 1000) < 1 && abs(all.minY - 2000) < 1)
    }

    @Test func aGridOfFourFillsTheWindowWithEqualTiles() {
        let tiles = tiles(4)
        let frames = BoardLayout.grid.frames(tiles, window: window, gap: gap)
        let sizes = Set(frames.values.map { "\(Int($0.width))x\(Int($0.height))" })
        #expect(sizes == ["786x436"])
        let all = frames.values.reduce(CGRect.null) { $0.union($1) }
        #expect(abs(all.width - window.width) <= 1 && abs(all.height - window.height) <= 1)
    }

    /// Seven in three columns left one terminal as wide as the window and a few lines high.
    @Test func aLastRowWithFewerTilesKeepsThemTheSameSize() {
        let cells = BoardLayout.grid(7, in: window, columns: 3, gap: gap)
        #expect(Set(cells.map(\.size.width)).count == 1 && Set(cells.map(\.size.height)).count == 1)
        #expect(cells[6].minX == 0 && cells[6].minY > cells[3].maxY)
    }

    @Test func columnsAndRowsUseTheWholeWindow() {
        let tiles = tiles(3)
        let columns = BoardLayout.columns.frames(tiles, window: window, gap: gap)
        #expect(columns.values.allSatisfy { $0.height == window.height && $0.minY == 2000 })
        #expect(tiles.map { columns[$0.id]?.minX ?? 0 } == tiles.map { columns[$0.id]?.minX ?? 0 }.sorted())
        let rows = BoardLayout.rows.frames(tiles, window: window, gap: gap)
        #expect(rows.values.allSatisfy { $0.width == window.width && $0.minX == 1000 })
    }

    @Test func theMainTileIsTheFirstAndTheLargest() throws {
        let tiles = tiles(4)
        let frames = BoardLayout.main.frames(tiles, window: window, gap: gap)
        let main = try #require(frames[tiles[0].id])
        #expect(main.height == window.height && main.minX == 1000)
        #expect(main.width > window.width / 2)
        for tile in tiles.dropFirst() {
            let frame = try #require(frames[tile.id])
            #expect(frame.minX >= main.maxX + gap - 1 && frame.width * frame.height < main.width * main.height)
        }
    }

    /// Eight terminals in an ordinary window: the main one used to grow to several times the
    /// window with the other seven in one column, and the board zoomed out to a quarter.
    @Test func mainAndStackWrapsTheStackAndCapsTheMainTile() throws {
        let window = CGSize(width: 1100, height: 650)
        let tiles = tiles(8)
        let frames = BoardLayout.main.frames(tiles, window: window, gap: gap)
        let main = try #require(frames[tiles[0].id])
        #expect(main.width <= window.width * BoardLayout.mainShare * BoardLayout.mainCap + 1)
        #expect(main.height <= window.height * BoardLayout.mainCap + 1)
        let stack = tiles.dropFirst().compactMap { frames[$0.id] }
        #expect(Set(stack.map(\.minX)).count > 1, "the stack is more than one column")
        #expect(stack.allSatisfy { $0.minX >= main.maxX + gap - 1 })
        #expect(stack.allSatisfy { $0.width >= BoardLayout.smallest.width - 1 && $0.height >= BoardLayout.smallest.height - 1 })
        // Readable: all of it shows at more than half size.
        let all = frames.values.reduce(CGRect.null) { $0.union($1) }
        #expect(all.width <= window.width * 2 && all.height <= window.height * 2)
        // Still the largest tile.
        #expect(stack.allSatisfy { $0.width * $0.height < main.width * main.height })
    }

    /// Little room (a small window with the list open, or a side pane): the main tile was
    /// capped by the window alone and came out narrower than the stack's.
    @Test(arguments: [300, 420, 500, 560, 700, 852], [2, 3, 8, 14])
    func mainAndStackKeepsTheMainTileWidestInANarrowWindow(width: Int, count: Int) throws {
        let tiles = tiles(count)
        let frames = BoardLayout.main.frames(tiles, window: CGSize(width: CGFloat(width), height: 520), gap: gap)
        let main = try #require(frames[tiles[0].id])
        #expect(main.width >= BoardLayout.smallest.width)
        for tile in tiles.dropFirst() {
            let frame = try #require(frames[tile.id])
            #expect(frame.width <= main.width + 1 && frame.height <= main.height + 1)
            #expect(frame.width >= BoardLayout.smallest.width - 1 && frame.height >= BoardLayout.smallest.height - 1)
            #expect(frame.minX >= main.maxX + gap - 1)
        }
    }

    @Test(arguments: [2, 3, 5, 8, 13, 20, 30])
    func mainAndStackNeverOverlapsOrShrinksBelowTheSmallest(count: Int) {
        let frames = Array(BoardLayout.main.frames(tiles(count), window: CGSize(width: 1100, height: 650), gap: gap).values)
        #expect(frames.count == count)
        for (index, frame) in frames.enumerated() {
            #expect(frame.width >= BoardLayout.smallest.width - 1 && frame.height >= BoardLayout.smallest.height - 1)
            for other in frames[(index + 1)...] { #expect(!frame.insetBy(dx: 1, dy: 1).intersects(other)) }
        }
    }

    @Test func moreTilesThanTheWindowHoldsMakeALargerArrangementNotSmallerTiles() {
        let frames = BoardLayout.columns.frames(tiles(12), window: window, gap: gap)
        let all = frames.values.reduce(CGRect.null) { $0.union($1) }
        #expect(all.width > window.width)
        #expect(frames.values.allSatisfy { $0.width >= BoardLayout.smallest.width - 1 })
        // In the window's proportions, so zooming out shows it whole.
        #expect(abs(all.width / all.height - window.width / window.height) < 0.05)
    }

    /// What the board has in a 1440 by 900 window with the list open.
    private let small = CGSize(width: 1000, height: 700)

    /// Six columns in one row needed the board at about a third, and twelve at an eighth.
    @Test(arguments: [BoardLayout.columns, .rows], [4, 6, 9, 12, 20])
    func manyColumnsOrRowsWrapAndStayReadable(_ layout: BoardLayout, _ count: Int) {
        let tiles = tiles(count)
        let frames = tiles.compactMap { layout.frames(tiles, window: small, gap: gap)[$0.id] }
        #expect(frames.count == count && !overlaps(frames))
        #expect(Set(frames.map(\.size.width)).count == 1 && Set(frames.map(\.size.height)).count == 1, "equal tiles, a short last band included")
        #expect(frames.allSatisfy { $0.width >= BoardLayout.smallest.width - 1 && $0.height >= BoardLayout.smallest.height - 1 })
        let all = frames.reduce(CGRect.null) { $0.union($1) }
        // Twelve and under show at 60% or more; twenty at about half.
        let most: CGFloat = count <= 12 ? 1 / 0.6 : 2.2
        #expect(all.width <= small.width * most + 1 && all.height <= small.height * most + 1)
        // More than one band, and in the order tiles are read: left to right, then down.
        #expect(Set(frames.map { layout == .columns ? $0.minY : $0.minX }).count > 1)
        let placed = zip(tiles, frames).map { BoardLayout.Tile(id: $0.id, frame: $1) }
        #expect(BoardLayout.reading(placed).map(\.id) == tiles.map(\.id))
    }

    /// A kept layout is applied each time a terminal opens or closes or the window changes
    /// size: applied to what it made, it moves nothing. (Rows in two columns used to fill a
    /// column at a time, and came out in another order on every pass.)
    @Test(arguments: [BoardLayout.grid, .columns, .rows, .main], [CGSize(width: 1000, height: 700), CGSize(width: 1600, height: 900), CGSize(width: 520, height: 400), CGSize(width: 2400, height: 1200)])
    func aKeptLayoutAppliedAgainMovesNothing(_ layout: BoardLayout, _ window: CGSize) {
        for count in 1...20 {
            let first = layout.frames(BoardLayout.reading(tiles(count)), window: window, gap: gap)
            let placed = BoardLayout.reading(first.map { BoardLayout.Tile(id: $0.key, frame: $0.value) })
            let again = layout.frames(placed, window: window, gap: gap)
            #expect(again == first, "\(layout.title) with \(count)")
        }
    }

    @Test func columnsAndRowsStayInOneBandWhileThatIsReadable() {
        // Three columns need the board at about three quarters: still one row of columns.
        #expect(BoardLayout.bands(for: 3, in: small, gap: gap, sideBySide: true) == 1)
        #expect(BoardLayout.bands(for: 4, in: small, gap: gap, sideBySide: true) == 2)
        #expect(BoardLayout.bands(for: 3, in: small, gap: gap, sideBySide: false) == 1)
        #expect(BoardLayout.bands(for: 1, in: small, gap: gap, sideBySide: true) == 1)
        // A wide window holds more side by side before it wraps.
        #expect(BoardLayout.bands(for: 6, in: CGSize(width: 2400, height: 1200), gap: gap, sideBySide: true) == 1)
    }

    @Test func aShortLastBandKeepsItsTilesTheSameSize() {
        let cells = BoardLayout.banded(5, in: small, bands: 2, sideBySide: true, gap: gap)
        #expect(cells[3].size == cells[0].size && cells[3].minX == cells[0].minX && cells[4].minX == cells[1].minX)
        #expect(cells[3].minY > cells[0].maxY)
        // Rows in two columns: across, then down, with one tile in the last row.
        let rows = BoardLayout.banded(5, in: small, bands: 2, sideBySide: false, gap: gap)
        #expect(rows[1].minY == rows[0].minY && rows[1].minX > rows[0].maxX && rows[2].minX == rows[0].minX)
        #expect(rows[4].size == rows[0].size && rows[4].minX == rows[0].minX && rows[4].minY > rows[2].maxY)
    }

    /// A kept layout arranged again starts where it was, wherever a new tile was put.
    @Test func anArrangementCanStartWhereItWasTold() {
        let tiles = tiles(5)
        let frames = BoardLayout.grid.frames(tiles, window: window, gap: gap, from: CGPoint(x: 40, y: 60))
        let all = frames.values.reduce(CGRect.null) { $0.union($1) }
        #expect(all.origin == CGPoint(x: 40, y: 60))
    }

    /// When a kept layout arranges again by itself, the view follows only while it still
    /// shows everything.
    @Test func theViewStillShowsEverythingUntilTheUserMovesIt() {
        let fitted = (zoom: CGFloat(0.77), origin: CGPoint(x: 11300, y: 8100))
        #expect(BoardLayout.stillFitted(fitted, fitted: fitted, pending: 0))
        // A smaller window leaves the corner and the zoom where they were.
        #expect(BoardLayout.stillFitted((zoom: 0.7701, origin: CGPoint(x: 11301, y: 8100)), fitted: fitted, pending: 0))
        // Zoomed in on a terminal, or panned away.
        #expect(!BoardLayout.stillFitted((zoom: 1, origin: fitted.origin), fitted: fitted, pending: 0))
        #expect(!BoardLayout.stillFitted((zoom: 0.77, origin: CGPoint(x: 11900, y: 8100)), fitted: fitted, pending: 0))
        // Never fitted: a board just opened.
        #expect(!BoardLayout.stillFitted(fitted, fitted: nil, pending: 0))
        // Several launches in a row: the first one's fit hasn't happened yet, wherever the view is.
        #expect(BoardLayout.stillFitted((zoom: 1, origin: .zero), fitted: nil, pending: 1))
    }

    @Test func onlyLayoutsThatDoNotStartFromTheTilesCanBeKept() {
        #expect(BoardLayout.allCases.filter(\.keeps) == [.grid, .columns, .rows, .main])
    }

    /// A board saved before layouts could be kept opens, and the kept one is saved.
    @Test func theKeptLayoutIsSavedWithTheBoard() throws {
        var board = BoardWorkspace(name: "Board", folder: nil)
        #expect(board.layout == nil)
        board.layout = BoardLayout.columns.rawValue
        let data = try JSONEncoder().encode(board)
        #expect(try JSONDecoder().decode(BoardWorkspace.self, from: data).layout == "columns")
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["layout"] = nil
        let old = try JSONDecoder().decode(BoardWorkspace.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.layout == nil && old.id == board.id)
    }

    @Test func theLayoutPickedLastIsSavedWithTheBoard() throws {
        var workspace = BoardWorkspace(name: "Board", folder: nil)
        workspace.lastLayout = BoardLayout.rows.rawValue
        let saved = try JSONDecoder().decode(BoardWorkspace.self, from: JSONEncoder().encode(workspace))
        #expect(saved.lastLayout == "rows")
        #expect(saved.layout == nil)
    }

    @Test func anOrchestratorCardGoesAboveTheArrangementOverItsAgents() throws {
        let all = CGRect(x: 100, y: 200, width: 1600, height: 900), card = CGSize(width: 380, height: 520)
        let first = UUID(), second = UUID()
        // One whose agents are on the right, one whose agents are at the left edge.
        let placed = BoardLayout.leads([BoardLayout.Lead(id: first, size: card, over: CGRect(x: 1300, y: 200, width: 400, height: 900)),
                                        BoardLayout.Lead(id: second, size: card, over: CGRect(x: 100, y: 650, width: 200, height: 450))],
                                       above: all, gap: gap)
        let right = try #require(placed[first]), left = try #require(placed[second])
        #expect(right.maxY == all.minY - gap * 4 && left.maxY == right.maxY)
        #expect(right.size == card && left.size == card)
        #expect(right.midX == 1500)
        // Never past the arrangement's edge.
        #expect(left.minX == all.minX)
        // And it still stands over its agents there, so applying the layout again keeps it.
        #expect(BoardLayout.stands(right, over: CGRect(x: 1300, y: 200, width: 400, height: 900)))
        #expect(BoardLayout.leads([BoardLayout.Lead(id: first, size: card, over: CGRect(x: 1300, y: 200, width: 400, height: 900))], above: all, gap: gap)[first] == right)
    }

    /// A note in the empty room beside an orchestrator's card, above the terminals, touches
    /// neither: the arrangement stays. Under the card or over the terminals, it goes below.
    @Test func aNoteBesideAnOrchestratorCardMovesNothing() {
        let all = CGRect(x: 11461, y: 8195, width: 1400, height: 800), card = CGRect(x: 12150, y: 7563, width: 380, height: 520)
        let beside = CGRect(x: 12722, y: 7867, width: 340, height: 300)
        #expect(BoardLayout.clearance(of: [all, card], from: [beside], gap: gap) == 0)
        // As one rectangle around both, it would have counted.
        #expect(BoardLayout.clearance(of: all.union(card), from: [beside], gap: gap) > 0)
        let underTheCard = CGRect(x: 12200, y: 7700, width: 340, height: 300)
        #expect(BoardLayout.clearance(of: [all, card], from: [underTheCard], gap: gap) == underTheCard.maxY + gap - card.minY)
        let onTheTerminals = CGRect(x: 11500, y: 8300, width: 340, height: 300)
        let down = BoardLayout.clearance(of: [all, card], from: [onTheTerminals, beside], gap: gap)
        #expect(down >= onTheTerminals.maxY + gap - all.minY)
        #expect(![all, card].contains { $0.offsetBy(dx: 0, dy: down).intersects(onTheTerminals) || $0.offsetBy(dx: 0, dy: down).intersects(beside) })
    }

    @Test func twoOrchestratorCardsOverTheSameAgentsStandSideBySide() throws {
        let all = CGRect(x: 0, y: 0, width: 1600, height: 900), card = CGSize(width: 380, height: 520)
        let over = CGRect(x: 600, y: 0, width: 400, height: 400)
        let leads = [UUID(), UUID()].map { BoardLayout.Lead(id: $0, size: card, over: over) }
        let placed = BoardLayout.leads(leads, above: all, gap: gap)
        let frames = Array(placed.values)
        #expect(frames.count == 2 && !frames[0].intersects(frames[1]))
        #expect(frames.allSatisfy { BoardLayout.stands($0, over: over) })
    }

    @Test func aCardBesideOrBelowItsAgentsIsNotOverThem() {
        let agents = CGRect(x: 1000, y: 600, width: 800, height: 500), card = CGSize(width: 380, height: 520)
        #expect(BoardLayout.stands(CGRect(origin: CGPoint(x: 1200, y: 40), size: card), over: agents))
        #expect(!BoardLayout.stands(CGRect(origin: CGPoint(x: 100, y: 600), size: card), over: agents))
        #expect(!BoardLayout.stands(CGRect(origin: CGPoint(x: 1200, y: 1200), size: card), over: agents))
        #expect(!BoardLayout.stands(CGRect(origin: CGPoint(x: 3000, y: 40), size: card), over: agents))
    }

    @Test func theListAndAPaneNeverSqueezeTheBoard() {
        let list = BoardWindowView.sidebarWidth + 1
        // The window's least width, the list and one pane at its narrowest.
        #expect(BoardWindowView.cramped(window: 640, list: true, panes: 225))
        #expect(!BoardWindowView.cramped(window: 640, list: false, panes: 225))
        #expect(!BoardWindowView.cramped(window: 640, list: true, panes: 0))
        #expect(!BoardWindowView.cramped(window: list + 225 + BoardWindowView.leastBoard, list: true, panes: 225))
        #expect(BoardWindowView.cramped(window: list + 225 + BoardWindowView.leastBoard - 1, list: true, panes: 225))
    }

    /// Seen at 900 points: the Review pane's close button was past the window's edge, with the
    /// list open and, for its wider toolbar, with the list closed.
    @Test func theListGivesWayAndThePaneFitsBesideTheToolbar() {
        let list = BoardWindowView.sidebarWidth + 1, least = BoardWindowView.leastPane
        #expect(BoardWindowView.cramped(window: 900, list: true, panes: least + 5))
        // From 806 on there's room for the toolbar and a pane, however wide the pane was made.
        for window in stride(from: CGFloat(806), through: 1600, by: 1) {
            for wanted in [CGFloat(300), 420, 760] {
                func pane(_ open: Bool) -> CGFloat {
                    max(least, min(wanted, BoardWindowView.paneRoom(window: window, list: open, history: false) - 5)) + 5
                }
                let open = !BoardWindowView.cramped(window: window, list: true, panes: pane(true))
                #expect((open ? list + 407 : 546) + pane(open) <= window, "\(wanted) points of pane are cut off at \(window)")
            }
        }
        // A pane sized to leave the board exactly its least doesn't close the list.
        let exact = BoardWindowView.paneRoom(window: 1100.3, list: true, history: false)
        #expect(!BoardWindowView.cramped(window: 1100.3, list: true, panes: exact))
    }

    @Test func equalizeGivesEveryTileTheAverageSizeInReadingOrder() {
        let tiles = BoardLayout.reading(tiles(5))
        let frames = BoardLayout.equalize.frames(tiles, window: window, gap: gap)
        #expect(Set(frames.values.map(\.size.width)).count == 1 && Set(frames.values.map(\.size.height)).count == 1)
        #expect(frames[tiles[0].id]?.origin == CGPoint(x: 1000, y: 2000))
        #expect((frames[tiles[1].id]?.minX ?? 0) > (frames[tiles[0].id]?.minX ?? 0))
    }

    @Test func fitKeepsTheArrangementAndFillsTheWindow() throws {
        let a = BoardLayout.Tile(id: UUID(), frame: CGRect(x: 100, y: 100, width: 400, height: 250))
        let b = BoardLayout.Tile(id: UUID(), frame: CGRect(x: 500, y: 100, width: 300, height: 250))
        let frames = BoardLayout.fit.frames([a, b], window: CGSize(width: 1400, height: 1000), gap: gap)
        let first = try #require(frames[a.id]), second = try #require(frames[b.id])
        // Twice as large: 700 wide becomes 1400.
        #expect(first == CGRect(x: 100, y: 100, width: 800, height: 500))
        #expect(second == CGRect(x: 900, y: 100, width: 600, height: 500))
    }

    @Test func fitNeverMakesATileTooSmallToUse() {
        let tiles = (0..<8).map { BoardLayout.Tile(id: UUID(), frame: CGRect(x: CGFloat($0) * 800, y: 0, width: 720, height: 440)) }
        let frames = BoardLayout.fit.frames(tiles, window: window, gap: gap)
        #expect(frames.values.allSatisfy { $0.width >= BoardLayout.smallest.width - 1 })
        #expect(!overlaps(Array(frames.values)))
    }

    @Test func anArrangementGoesBelowWhatItWouldCover() {
        let rect = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let note = CGRect(x: 500, y: 300, width: 300, height: 200), sketch = CGRect(x: 0, y: 520, width: 200, height: 400)
        let down = BoardLayout.clearance(of: rect, from: [note, sketch, CGRect(x: 5000, y: 0, width: 10, height: 10)], gap: gap)
        #expect(down == 920 + gap)
        #expect(BoardLayout.clearance(of: rect, from: [CGRect(x: 2000, y: 0, width: 10, height: 10)], gap: gap) == 0)
    }

    @Test func nothingToArrangeIsNothing() {
        #expect(BoardLayout.allCases.allSatisfy { $0.frames([], window: window, gap: gap).isEmpty })
    }
}
