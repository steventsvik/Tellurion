import AppKit
import Testing
@testable import Ghostty

/// A test copy that stays behind (`TELLURION_DEMO_BACKGROUND=1`). The replacements are made on
/// classes of these tests' own, so the app hosting them is as it was; no window here is shown.
@MainActor
struct StayBehindTests {
    @Test func aWindowIsNeverPlacedOverAnotherApps() {
        let ours: (Int) -> Bool = { $0 == 7 }
        #expect(StayBehind.place(.above, relativeTo: 0, isOurs: ours) == (.below, 0))
        #expect(StayBehind.place(.above, relativeTo: 9, isOurs: ours) == (.below, 0))
        // A popover stays on its window, and hiding or lowering one works as ever.
        #expect(StayBehind.place(.above, relativeTo: 7, isOurs: ours) == (.above, 7))
        #expect(StayBehind.place(.below, relativeTo: 9, isOurs: ours) == (.below, 9))
        #expect(StayBehind.place(.out, relativeTo: 0, isOurs: ours) == (.out, 0))
    }

    /// Notes where it would have gone and doesn't go there.
    private final class Back: NSWindow {
        var sentBack = 0
        override func orderBack(_ sender: Any?) { sentBack += 1 }
        override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
    }

    @Test func aWindowAskedForwardGoesToTheBack() {
        #expect(StayBehind.keepBack(Back.self).isEmpty)
        let window = Back(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.makeKeyAndOrderFront(nil)
        window.orderFront(nil)
        window.orderFrontRegardless()
        #expect(window.sentBack == 3)
        #expect(window.level == .normal)
        // Nothing of it can be seen or clicked, whatever the app sets.
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        #expect(window.alphaValue == 0 && window.ignoresMouseEvents)
        window.makeKey()
        window.toggleFullScreen(nil)
        #expect(!window.isKeyWindow && !window.isVisible && !window.styleMask.contains(.fullScreen))
    }

    private final class App: NSApplication {}
    private final class Running: NSRunningApplication {}

    @Test func everyWayForwardIsOneThisMacOSHas() {
        #expect(StayBehind.holdBack(app: App.self, running: Running.self).isEmpty)
    }

    /// Without it, `install` leaves the app alone. (Tests can be run with it set, to stay behind too.)
    @Test(.disabled(if: TestHooks.staysBehind)) func itTakesTheSwitch() {
        let name = #selector(NSWindow.makeKeyAndOrderFront(_:))
        let before = class_getMethodImplementation(NSWindow.self, name)
        StayBehind.install()
        #expect(class_getMethodImplementation(NSWindow.self, name) == before)
    }
}
