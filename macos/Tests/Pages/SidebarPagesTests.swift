import Testing
@testable import Ghostty

struct SidebarPagesTests {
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

    @Test func proofsIsOffUntilItIsSwitchedOn() {
        #expect(TellurionSettings.optIn.contains(.proofs))
        #expect(SidebarPage.proofs.features == [.proofs])
    }
}
