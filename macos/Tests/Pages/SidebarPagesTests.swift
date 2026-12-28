import Foundation
import Testing
@testable import Ghostty

@MainActor struct SidebarPagesTests {
    /// Every page is in one of the rail's groups, except History (at its foot) and an agent's chat.
    @Test func everyPageIsOnTheRailOnce() {
        let rail = SidebarPage.groups.flatMap { $0 }
        #expect(Set(rail).count == rail.count)
        #expect(Set(rail) == Set(SidebarPage.allCases).subtracting([.chat, .history]))
    }

    /// Each page has a switch, an icon of its own and a line that says what it is.
    @Test func everyPageCanBeSwitchedOffAndToldApart() {
        for page in SidebarPage.allCases {
            #expect(!page.features.isEmpty && !page.detail.isEmpty)
            for section in page.sections { #expect(page.features.contains(section.feature)) }
        }
        #expect(Set(SidebarPage.allCases.map(\.symbol)).count == SidebarPage.allCases.count)
    }

    /// Every tab has its own page: Esc goes to the one in the window it was pressed in.
    @Test func escGoesToThePageInItsOwnWindow() {
        let pages = SidebarPages.shared, front = NSObject(), behind = NSObject()
        var used: [String] = []
        pages.takesEscape(over: front) { used.append("front"); return true }
        pages.takesEscape(over: behind) { used.append("behind"); return true }
        pages.escapePressed(over: front)
        pages.leavesEscape(over: behind)
        pages.escapePressed(over: front)
        #expect(used == ["front", "front"])
        pages.leavesEscape(over: front)
        pages.escapePressed(over: front)
        #expect(used.count == 2)
    }

    @Test func proofsIsOffUntilItIsSwitchedOn() {
        #expect(TellurionSettings.optIn.contains(.proofs))
        #expect(SidebarPage.proofs.features == [.proofs])
    }

    /// The editor and the panes are under a page: opening one shows it, and one that was open
    /// already isn't closed where nobody can see it.
    @Test func whatIsBesideTheTerminalComesOutFromUnderAPage() throws {
        let page = try #require(SidebarPage.allCases.first(where: SidebarPages.isOffered))
        defer { SidebarPages.shared.close() }
        var toggled = 0
        for (covered, isOpen, expected) in [(true, false, 1), (true, true, 0), (false, true, 1), (false, false, 1)] {
            if covered { SidebarPages.shared.open(page, over: nil) } else { SidebarPages.shared.close() }
            toggled = 0
            SidebarPages.besideTerminal(isOpen: isOpen) { toggled += 1 }
            #expect(toggled == expected && SidebarPages.shared.page == nil, "covered \(covered), open \(isOpen)")
        }
    }
}
