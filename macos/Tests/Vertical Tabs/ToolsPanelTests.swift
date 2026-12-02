import Foundation
import Testing
@testable import Ghostty

/// The tools panel fits the screen it's on, however many tools there are.
struct ToolsPanelTests {
    @Test func aShortListIsAsTallAsItsRows() {
        let height = ToolsPanelSize.height(rows: 4, sections: 2, screen: 1000)
        #expect(height == 4 * ToolsPanelSize.row + 2 * ToolsPanelSize.heading + 14)
    }

    @Test func aLongListStopsShortOfTheScreenAndScrolls() {
        // Every tool on, on a laptop's screen: it would be taller than the display.
        let height = ToolsPanelSize.height(rows: 26, sections: 5, screen: 900)
        #expect(height == 648 && height < 900)
        // A very small screen still shows a usable panel; with no screen known, a safe guess.
        #expect(ToolsPanelSize.height(rows: 26, sections: 5, screen: 200) == 260)
        #expect(ToolsPanelSize.height(rows: 26, sections: 5, screen: nil) == 576)
    }
}
