#if os(macOS)
import AppKit

/// The terminal windows (not the quick terminal), for the tools that work with any of them.
enum TerminalWindows {
    /// A terminal window's controller (not the quick terminal's).
    static func controller(of window: NSWindow?) -> BaseTerminalController? {
        guard let controller = window?.windowController as? BaseTerminalController,
              controller is TerminalController else { return nil }
        return controller
    }

    /// Every terminal window.
    static var all: [BaseTerminalController] {
        NSApp.windows.compactMap { controller(of: $0) }
    }

    /// The window the user is in: the key one, the main one, or the last classic window used.
    static var front: BaseTerminalController? {
        controller(of: NSApp.keyWindow) ?? controller(of: NSApp.mainWindow)
            ?? TerminalController.preferredParent
    }

    /// The controller holding a terminal.
    static func controller(for surface: Ghostty.SurfaceView) -> BaseTerminalController? {
        all.first { $0.surfaceTree.contains(surface) }
    }

    /// Every terminal in every window, with its controller.
    static var surfaces: [(controller: BaseTerminalController, surface: Ghostty.SurfaceView)] {
        all.flatMap { controller in controller.surfaceTree.map { (controller, $0) } }
    }

    /// A new tab beside `owner`, or with no owner in the front window. `title` names the tab.
    @discardableResult
    static func newTerminal(_ ghostty: Ghostty.App, from owner: BaseTerminalController?,
                            config: Ghostty.SurfaceConfiguration? = nil, title: String? = nil,
                            behind: Bool = false) -> Ghostty.SurfaceView? {
        let owner = owner ?? front
        // `behind`: the tab you're on stays the one shown.
        guard let controller = (behind ? TerminalController.newBackgroundTab(ghostty, from: owner?.window, withBaseConfig: config) : nil)
                ?? TerminalController.newTab(ghostty, from: owner?.window, withBaseConfig: config) else { return nil }
        if let title { controller.titleOverride = title }
        return controller.surfaceTree.root?.leftmostLeaf()
    }

    /// The name shown for a terminal: its tab's name when it has one.
    static func title(of surface: Ghostty.SurfaceView, in controller: BaseTerminalController?) -> String? {
        guard let override = controller?.titleOverride, !override.isEmpty else { return nil }
        return override
    }

    /// Names a terminal's tab.
    static func setTitle(_ title: String?, of surface: Ghostty.SurfaceView) {
        controller(for: surface)?.titleOverride = title
    }

    /// Closes a terminal without asking: its tab, or its split.
    static func close(_ surface: Ghostty.SurfaceView) {
        guard let controller = controller(for: surface) else { return }
        if let tab = controller as? TerminalController, tab.surfaceTree.count <= 1 {
            tab.closeTabImmediately()
        } else {
            controller.closeSurface(surface, withConfirmation: false)
        }
    }

    /// Runs `action` once, when `window` closes. Holds nothing of the window until then or after:
    /// a Combine subscription to one window's notifications keeps that window for as long as the
    /// subscription lasts.
    static func whenClosed(_ window: NSWindow?, _ action: @escaping () -> Void) {
        guard let window else { return }
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            action()
        }
    }

    /// Shows a terminal: selects its tab and gives it the cursor.
    static func show(_ surface: Ghostty.SurfaceView) {
        NotificationCenter.default.post(name: Ghostty.Notification.ghosttyPresentTerminal, object: surface)
    }
}
#endif
