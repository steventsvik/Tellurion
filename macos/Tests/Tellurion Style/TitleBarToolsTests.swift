import AppKit
import SwiftUI
import Testing
@testable import Ghostty

/// The title bar's tools keep their own width, so they must ask for less in a small window:
/// drawn at full width there, they covered the title and the window's buttons.
@MainActor
struct TitleBarToolsTests {
    /// What the window's buttons and the start of its title need, left of the tools.
    private let reserved: CGFloat = 200

    private func width(_ room: TitleBarTools.Room) -> CGFloat {
        NSHostingView(rootView: TitleBarTools(controller: nil, fixedRoom: room)).fittingSize.width
    }

    @Test func theRoomFollowsTheWindowsWidth() {
        #expect(TitleBarTools.Room.fitting(windowWidth: 1132) == .full)
        #expect(TitleBarTools.Room.fitting(windowWidth: 780) == .full)
        #expect(TitleBarTools.Room.fitting(windowWidth: 779) == .short)
        #expect(TitleBarTools.Room.fitting(windowWidth: 660) == .short)
        #expect(TitleBarTools.Room.fitting(windowWidth: 640) == .icon)
        #expect(TitleBarTools.Room.fitting(windowWidth: 520) == .icon)
        #expect(TitleBarTools.Room.fitting(windowWidth: 480) == .least)
        #expect(TitleBarTools.Room.fitting(windowWidth: 100) == .least)
    }

    /// At the narrowest window of each form, the tools leave the reserved room free. The Tools
    /// button isn't drawn without a window, so its width is added (about 80 points).
    @Test func eachFormFitsTheNarrowestWindowItIsUsedIn() {
        let tools: CGFloat = 80
        #expect(width(.full) + tools <= 780 - reserved)
        #expect(width(.short) + tools <= 660 - reserved)
        #expect(width(.icon) + tools <= 520 - reserved)
        #expect(width(.least) + tools <= 320 - reserved)
    }

    @Test func aSmallerFormIsNarrower() {
        #expect(width(.full) > width(.short))
        #expect(width(.short) > width(.icon))
        #expect(width(.icon) >= width(.least))
    }
}
