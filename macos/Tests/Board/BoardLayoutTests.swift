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

    @Test func aLastRowWithFewerTilesSharesTheWidth() {
        let cells = BoardLayout.grid(5, in: window, columns: 3, gap: gap)
        #expect(cells[3].minX == 0 && abs(cells[4].maxX - window.width) <= 1 && cells[3].width == cells[4].width)
        #expect(cells[3].width > cells[0].width)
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
