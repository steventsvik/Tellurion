import Testing
@testable import Ghostty

/// The status line's notices say what they are about when there is room, and less when not.
struct SidebarStatusLineTests {
    @Test func theStaleNoticeSaysWhatIsStale() {
        #expect(SidebarStatusLine.Words.full.stale(9) == "9 stale processes")
        #expect(SidebarStatusLine.Words.full.stale(1) == "1 stale process")
        #expect(SidebarStatusLine.Words.short.stale(9) == "9 stale")
        // With room for the words of only one notice, the count has them.
        #expect(SidebarStatusLine.Words.staleFull.stale(9) == "9 stale processes")
        #expect(SidebarStatusLine.Words.staleFull.setup == "Setup")
        #expect(SidebarStatusLine.Words.allCases == [.full, .staleFull, .short, .none])
        #expect(SidebarStatusLine.Words.none.stale(9) == nil)
    }

    @Test func theSetupNoticeSaysWhoseSetup() {
        #expect(SidebarStatusLine.Words.full.setup == "Agent setup")
        #expect(SidebarStatusLine.Words.short.setup == "Setup")
        #expect(SidebarStatusLine.Words.none.setup == nil)
    }

    @Test func theHelpSaysWhatAndWhereToLook() {
        let many = SidebarStatusLine.staleHelp(count: 9, reclaimable: "1.2 GB")
        #expect(many.hasPrefix("9 processes left running in the background look stale"))
        #expect(many.contains("1.2 GB"))
        #expect(many.hasSuffix("Open Background (⌃⌘K)"))
        #expect(SidebarStatusLine.staleHelp(count: 1, reclaimable: nil).hasPrefix("1 process left running in the background looks stale"))
    }
}
