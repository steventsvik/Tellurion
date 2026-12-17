import Foundation
import Testing
@testable import Ghostty

/// The tools panel lays its groups out in two even columns, fits the screen it's on, and
/// finds a tool by what's typed.
struct ToolsPanelTests {
    @Test func aShortListIsAsTallAsItsTallerColumn() {
        let height = ToolsPanelSize.height(columns: [[3, 2], [4]], screen: 1000)
        #expect(height == 5 * ToolsPanelSize.row + 2 * ToolsPanelSize.heading + 14 + ToolsPanelSize.search)
    }

    @Test func aLongListStopsShortOfTheScreenAndScrolls() {
        // Every tool in one column on a laptop's screen: it would be taller than the display.
        let height = ToolsPanelSize.height(columns: [[26, 4, 4]], screen: 900)
        #expect(height == 738 && height < 900)
        // A very small screen still shows a usable panel; with no screen known, a safe guess.
        #expect(ToolsPanelSize.height(columns: [[26, 4, 4]], screen: 200) == 260)
        #expect(ToolsPanelSize.height(columns: [[26, 4, 4]], screen: nil) == 656)
        // Nothing found still leaves room to say so.
        #expect(ToolsPanelSize.height(columns: [[], []], screen: 900) == 60 + ToolsPanelSize.search)
    }

    @Test func theGroupsSplitIntoTwoEvenColumns() {
        // Every tool on: 5, 6, 3, 3 on the left and 3, 4, 4, 4 on the right.
        #expect(ToolsPanelSize.split([5, 6, 3, 3, 3, 4, 4, 4]) == 4)
        // The first column is the taller when they can't be equal.
        #expect(ToolsPanelSize.split([4, 4, 4]) == 2)
        #expect(ToolsPanelSize.split([2, 9]) == 2)
        // A short list, as a search leaves, stays in one column.
        #expect(ToolsPanelSize.split([2, 1, 3]) == 3)
        #expect(ToolsPanelSize.split([12]) == 1)
        #expect(ToolsPanelSize.split([]) == 0)
    }

    @Test func aToolIsFoundByItsNameWhatItDoesOrItsGroup() {
        func found(_ query: String) -> Bool {
            ToolsPanelSize.matches(ToolsPanelSize.words(query), title: "Night shift",
                                   detail: "A list of tasks, worked through while you're away", group: "Run agents")
        }
        #expect(found("night"))
        #expect(found("SHIFT night"))
        #expect(found("tasks away"))
        #expect(found("run agents"))
        #expect(!found("night budget"))
        #expect(ToolsPanelSize.words("  ").isEmpty)
    }
}
