import Foundation
import Testing
@testable import Ghostty

struct ReviewPaneTests {
    private func file(_ path: String, added: Int, removed: Int) -> ReviewFile {
        var lines: [ReviewLine] = []
        for index in 0..<added { lines.append(ReviewLine(id: index, kind: .added, oldNumber: nil, newNumber: index + 1, text: "a")) }
        for index in 0..<removed { lines.append(ReviewLine(id: added + index, kind: .removed, oldNumber: index + 1, newNumber: nil, text: "r")) }
        return ReviewFile(path: path, oldPath: nil, status: .modified, hunks: [ReviewHunk(id: 0, header: "@@", lines: lines)], isBinary: false)
    }

    @Test func theSummaryCountsFilesAndLines() {
        #expect(ReviewPane.summary([]) == "No changes")
        #expect(ReviewPane.summary([file("a.ts", added: 3, removed: 1)]) == "1 file, +3 −1")
        #expect(ReviewPane.summary([file("a.ts", added: 3, removed: 1), file("b/c.ts", added: 38, removed: 6)]) == "2 files, +41 −7")
    }

    @Test func aLongFileIsCutAndSaysSo() {
        let long = file("big.ts", added: 500, removed: 20)
        let cut = ReviewPane.lines(of: long)
        #expect(cut.shown.count == ReviewPane.lineLimit)
        #expect(cut.hidden == 520 - ReviewPane.lineLimit)
        let short = ReviewPane.lines(of: file("a.ts", added: 2, removed: 1))
        #expect(short.shown.count == 3)
        #expect(short.hidden == 0)
    }

    @Test func theLayoutHasAPlaceForThePane() {
        #expect(WindowLayout.standard.contains(.review))
        #expect(WindowLayout.templates.allSatisfy { Set($0.order) == Set(LayoutBox.allCases) })
        // An order saved before the pane existed gets it at the end, and loses nothing.
        let saved: [LayoutBox] = [.terminal, .tabs, .editor, .visualFix, .history]
        let complete = WindowLayout.complete(saved)
        #expect(complete.prefix(5).elementsEqual(saved))
        #expect(complete.last == .review)
        #expect(LayoutBox.review.feature == .review)
    }

    @Test func theSendButtonCountsTheComments() {
        #expect(ReviewPane.sendTitle(count: 1, agent: "Codex") == "Send 1 comment to Codex")
        #expect(ReviewPane.sendTitle(count: 3, agent: "Claude Code") == "Send 3 comments to Claude Code")
    }
}
