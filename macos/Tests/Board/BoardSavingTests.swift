import Combine
import Foundation
import Testing
@testable import Ghostty

/// Saving a board (see BoardStore.save): off the main thread, in order, and listed at once. These
/// write board files, so they only run with a test home (`TELLURION_TEST_HOME`), as CI sets.
@Suite(.serialized) struct BoardSavingTests {
    private static var hasTestHome: Bool { TestHooks.home != nil }

    private func board(_ name: String, tiles: Int = 0) -> BoardWorkspace {
        var board = BoardWorkspace(name: name, folder: "/tmp")
        board.tiles = (0..<tiles).map { BoardTile(id: UUID(), frame: CGRect(x: $0 * 10, y: 0, width: 480, height: 300)) }
        return board
    }

    private func url(_ board: BoardWorkspace) -> URL { BoardStore.folder.appendingPathComponent(board.id.uuidString + ".json") }

    private func onDisk(_ board: BoardWorkspace) throws -> BoardWorkspace {
        try BoardStore.decode(Data(contentsOf: url(board))).workspace
    }

    @Test(.enabled(if: hasTestHome)) func aWaitedSaveIsOnDisk() throws {
        let board = board("Waited", tiles: 3)
        defer { BoardStore.delete(board.id) }
        BoardStore.save(board, wait: true)
        let saved = try onDisk(board)
        #expect(saved.name == "Waited")
        #expect(saved.tiles == board.tiles)
        #expect(BoardStore.isSaved(board.id))
    }

    @Test(.enabled(if: hasTestHome)) func theLastOfManySavesWins() throws {
        var board = board("Many", tiles: 40)
        defer { BoardStore.delete(board.id) }
        for step in 1...50 {
            board.name = "Many \(step)"
            BoardStore.save(board)
        }
        // Listed as it is now, whether or not it has been written yet.
        #expect(BoardStore.all().filter { $0.id == board.id }.map(\.name) == ["Many 50"])
        BoardStore.save(board, wait: true)
        #expect(try onDisk(board).name == "Many 50")
        #expect(BoardStore.all().filter { $0.id == board.id }.map(\.name) == ["Many 50"])
    }

    @Test(.enabled(if: hasTestHome)) func quittingFinishesSaves() throws {
        let board = board("Renamed just now", tiles: 40)
        defer { BoardStore.delete(board.id) }
        BoardStore.save(board)
        BoardStore.finishSaving()
        #expect(try onDisk(board).name == "Renamed just now")
    }

    @Test(.enabled(if: hasTestHome)) func aDeletedBoardStaysDeleted() {
        let board = board("Gone", tiles: 40)
        for _ in 0..<20 { BoardStore.save(board) }
        BoardStore.delete(board.id)
        #expect(!BoardStore.isSaved(board.id))
        #expect(!BoardStore.all().contains { $0.id == board.id })
        // Nothing still queued brings it back.
        let other = self.board("Other")
        BoardStore.save(other, wait: true)
        defer { BoardStore.delete(other.id) }
        #expect(!BoardStore.isSaved(board.id))
    }

    @Test(.enabled(if: hasTestHome)) func aFileChangedByAnotherProgramIsReadAgain() throws {
        var board = board("Mine")
        defer { BoardStore.delete(board.id) }
        BoardStore.save(board, wait: true)
        #expect(BoardStore.all().first { $0.id == board.id }?.name == "Mine")
        board.name = "Changed elsewhere"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(board).write(to: url(board), options: .atomic)
        #expect(BoardStore.all().first { $0.id == board.id }?.name == "Changed elsewhere")
    }

    @Test(.enabled(if: hasTestHome)) func aSaveThatFailsSaysSo() async throws {
        let board = board("Unwritable")
        // A folder where the file should go.
        try FileManager.default.createDirectory(at: url(board).appendingPathComponent("x"), withIntermediateDirectories: true)
        defer { BoardStore.delete(board.id) }
        await withCheckedContinuation { done in
            BoardStore.save(board) { done.resume() }
        }
    }

    @Test func savingWaitsForAQuietMoment() {
        var delay = BoardSaveDelay()
        #expect(delay.delay(at: 100) == BoardSaveDelay.quiet)
        #expect(delay.delay(at: 101) == BoardSaveDelay.quiet)
        delay.saved()
        #expect(delay.delay(at: 200) == BoardSaveDelay.quiet)
    }

    @Test func steadyChangesDontPutSavingOffForGood() {
        var delay = BoardSaveDelay()
        var now = 100.0, due = now + delay.delay(at: now)
        // A change every half second, each restarting the wait, until one is due first.
        while now + 0.5 < due, now < 200 {
            now += 0.5
            due = now + delay.delay(at: now)
        }
        #expect(due <= 100 + BoardSaveDelay.longest)
        #expect(delay.delay(at: 150) == 0)
    }

    @Test func launchOpensTheBoardThatWasInFront() {
        var boards = (1...4).map { board("B\($0)") }
        for index in boards.indices {
            boards[index].updated = Date(timeIntervalSince1970: Double(index))
            boards[index].open = index != 3
        }
        func names(front: UUID?) -> [String] { Board.launchOrder(boards, front: front).map(\.name) }
        // Saved last isn't the same as in front.
        #expect(names(front: boards[0].id) == ["B1", "B3", "B2"])
        // Without one, one that's gone, or one that was closed: the most recently saved.
        #expect(names(front: nil) == ["B3", "B2", "B1"])
        #expect(names(front: UUID()) == ["B3", "B2", "B1"])
        #expect(names(front: boards[3].id) == ["B3", "B2", "B1"])
    }

    /// Dragging a tile must not redraw the window's SwiftUI chrome.
    @Test func movingATileOnlyTellsTheTiles() {
        let model = BoardModel()
        var chrome = 0, tiles = 0
        let watches = [model.objectWillChange.sink { chrome += 1 }, model.framesDidChange.sink { tiles += 1 }]
        model.frames[UUID()] = CGRect(x: 0, y: 0, width: 10, height: 10)
        #expect(chrome == 0)
        #expect(tiles == 1)
        model.zoom = 0.5
        #expect(chrome == 1)
        watches.forEach { $0.cancel() }
    }
}
