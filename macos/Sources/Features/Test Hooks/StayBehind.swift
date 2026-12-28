#if os(macOS)
import AppKit

/// Keeps a test copy behind the user's own work (`TELLURION_DEMO_BACKGROUND=1`): it never becomes
/// the front app, never takes the keyboard, and nothing of it is seen or in the way of the pointer.
///
/// Being at the back isn't enough for that: macOS puts the windows of an app that can't become
/// active over another app's full-screen window. So they are clear as well. The app draws itself
/// for a script's `shot`, `snap` and `snapshot`, which show its windows as ever; a picture taken of
/// the screen doesn't.
///
/// The app comes forward in some sixty places (every new window and tab does), and AppKit and
/// SwiftUI do it in more. One check at each would miss the next one written, so the switch replaces
/// the few AppKit methods they all go through, once, before the app starts. All of that exists only
/// in builds with the test switches; in a released app `install` is empty.
enum StayBehind {
#if TELLURION_TEST_HOOKS
    /// Called before the app starts. Does nothing unless the switch is set.
    @MainActor static func install() {
        guard TestHooks.staysBehind else { return }
        let missing = holdBack(app: NSApplication.self, running: NSRunningApplication.self) + keepBack(NSWindow.self)
        guard missing.isEmpty else {
            // Better no test than one that takes the screen.
            FileHandle.standardError.write(Data("Tellurion can't stay behind: this macOS has no \(missing.joined(separator: ", ")).\n".utf8))
            exit(1)
        }
        // The system doesn't let such an app become active, whoever asks. AppKit makes it a
        // regular one as it starts, so this comes right after.
        NotificationCenter.default.addObserver(forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { _ = setPolicy?(NSApp, .prohibited) }
        }
    }

    /// Where a window goes when it's asked to be `mode` relative to window `number` (0 for all of
    /// them): over a window of this app it stays with that one, and otherwise it's at the back.
    static func place(_ mode: NSWindow.OrderingMode, relativeTo number: Int, isOurs: (Int) -> Bool) -> (mode: NSWindow.OrderingMode, number: Int) {
        guard mode == .above, number == 0 || !isOurs(number) else { return (mode, number) }
        return (.below, 0)
    }

    /// AppKit's own way to set the policy, which the app's calls no longer reach.
    @MainActor private static var setPolicy: ((NSApplication, NSApplication.ActivationPolicy) -> Bool)?

    /// Coming forward does nothing. Returns the methods this macOS doesn't have.
    @MainActor static func holdBack(app: AnyClass, running: AnyClass) -> [String] {
        var missing: [String] = []
        let policy = #selector(NSApplication.setActivationPolicy(_:))
        if let method = class_getInstanceMethod(app, policy) {
            typealias Set = @convention(c) (NSApplication, Selector, Int) -> Bool
            let original = unsafeBitCast(method_getImplementation(method), to: Set.self)
            setPolicy = { original($0, policy, $1.rawValue) }
        }
        let keepPolicy: @convention(block) (NSApplication, Int) -> Bool = { _, _ in true }
        replace(app, policy, keepPolicy, &missing)

        let activate: @convention(block) (NSApplication, Bool) -> Void = { _, _ in }
        replace(app, NSSelectorFromString("activateIgnoringOtherApps:"), activate, &missing)
        if #available(macOS 14, *) {
            let cooperate: @convention(block) (NSApplication) -> Void = { _ in }
            replace(app, #selector(NSApplication.activate as (NSApplication) -> () -> Void), cooperate, &missing)
        }
        let arrange: @convention(block) (NSApplication, Any?) -> Void = { _, _ in }
        replace(app, #selector(NSApplication.arrangeInFront(_:)), arrange, &missing)
        let unhide: @convention(block) (NSApplication, Any?) -> Void = { app, _ in app.unhideWithoutActivation() }
        replace(app, #selector(NSApplication.unhide(_:)), unhide, &missing)
        let attention: @convention(block) (NSApplication, UInt) -> Int = { _, _ in 0 }
        replace(app, #selector(NSApplication.requestUserAttention(_:)), attention, &missing)
        // A question over everything waits for someone to answer it: it's cancelled instead.
        let modal: @convention(block) (NSApplication, NSWindow) -> Int = { _, window in
            TestHooks.note("[behind] cancelled a modal window: \(window.title)", to: TestHooks.log)
            return NSApplication.ModalResponse.abort.rawValue
        }
        replace(app, #selector(NSApplication.runModal(for:)), modal, &missing)

        // Another app isn't brought forward either.
        let other: @convention(block) (NSRunningApplication, UInt) -> Bool = { _, _ in false }
        replace(running, #selector(NSRunningApplication.activate(options:)), other, &missing)
        return missing
    }

    /// Windows of `type` open at the back, clear, and don't take the keyboard or the pointer.
    /// Returns the methods this macOS doesn't have.
    @MainActor static func keepBack(_ type: AnyClass) -> [String] {
        var missing: [String] = []
        // Whatever the app sets, a window stays clear and lets the pointer through.
        let alpha = #selector(setter: NSWindow.alphaValue), pointer = #selector(setter: NSWindow.ignoresMouseEvents)
        guard let setAlpha = class_getInstanceMethod(type, alpha), let setPointer = class_getInstanceMethod(type, pointer) else {
            return ["setAlphaValue:", "setIgnoresMouseEvents:"]
        }
        typealias SetAlpha = @convention(c) (NSWindow, Selector, CGFloat) -> Void
        typealias SetPointer = @convention(c) (NSWindow, Selector, Bool) -> Void
        let realAlpha = unsafeBitCast(method_getImplementation(setAlpha), to: SetAlpha.self)
        let realPointer = unsafeBitCast(method_getImplementation(setPointer), to: SetPointer.self)
        let clear: @convention(block) (NSWindow, CGFloat) -> Void = { window, _ in realAlpha(window, alpha, 0) }
        replace(type, alpha, clear, &missing)
        let through: @convention(block) (NSWindow, Bool) -> Void = { window, _ in realPointer(window, pointer, true) }
        replace(type, pointer, through, &missing)

        let back = #selector(NSWindow.orderBack(_:))
        if let method = class_getInstanceMethod(type, back) {
            typealias OrderBack = @convention(c) (NSWindow, Selector, Any?) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: OrderBack.self)
            let hidden: @convention(block) (NSWindow, Any?) -> Void = { window, sender in
                MainActor.assumeIsolated { hide(window) }
                original(window, back, sender)
            }
            replace(type, back, hidden, &missing)
        }
        let front: @convention(block) (NSWindow, Any?) -> Void = { window, _ in MainActor.assumeIsolated { toBack(window) } }
        replace(type, #selector(NSWindow.makeKeyAndOrderFront(_:)), front, &missing)
        replace(type, #selector(NSWindow.orderFront(_:)), front, &missing)
        let regardless: @convention(block) (NSWindow) -> Void = { window in MainActor.assumeIsolated { toBack(window) } }
        replace(type, #selector(NSWindow.orderFrontRegardless), regardless, &missing)
        let key: @convention(block) (NSWindow) -> Void = { _ in }
        replace(type, #selector(NSWindow.makeKey), key, &missing)
        // Full screen has a space of its own, and going there takes the user along.
        let fullScreen: @convention(block) (NSWindow, Any?) -> Void = { _, _ in }
        replace(type, #selector(NSWindow.toggleFullScreen(_:)), fullScreen, &missing)

        let order = #selector(NSWindow.order(_:relativeTo:))
        if let method = class_getInstanceMethod(type, order) {
            typealias Order = @convention(c) (NSWindow, Selector, Int, Int) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Order.self)
            let ordered: @convention(block) (NSWindow, Int, Int) -> Void = { window, mode, number in
                MainActor.assumeIsolated {
                    hide(window)
                    let place = place(NSWindow.OrderingMode(rawValue: mode) ?? .below, relativeTo: number) { NSApp?.window(withWindowNumber: $0) != nil }
                    original(window, order, place.mode.rawValue, place.number)
                }
            }
            replace(type, order, ordered, &missing)
        }
        return missing
    }

    /// What it's set to doesn't matter here: `keepBack` made both of these one-way.
    @MainActor private static func hide(_ window: NSWindow) {
        window.alphaValue = 0
        window.ignoresMouseEvents = true
    }

    /// At the back of the ordinary windows: a panel's own level is over every app's.
    @MainActor private static func toBack(_ window: NSWindow) {
        if window.level.rawValue > NSWindow.Level.normal.rawValue { window.level = .normal }
        // Coming forward is also how a tab is selected.
        if let group = window.tabGroup, group.windows.count > 1, group.selectedWindow !== window {
            group.windows.forEach(hide)
            group.selectedWindow = window
        }
        window.orderBack(nil)
    }

    private static func replace(_ type: AnyClass, _ name: Selector, _ block: Any, _ missing: inout [String]) {
        guard let method = class_getInstanceMethod(type, name) else { return missing.append(NSStringFromSelector(name)) }
        class_replaceMethod(type, name, imp_implementationWithBlock(block), method_getTypeEncoding(method))
    }
#else
    @MainActor static func install() {}
#endif
}
#endif
