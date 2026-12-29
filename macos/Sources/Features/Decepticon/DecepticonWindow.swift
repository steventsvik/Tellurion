#if os(macOS)
import AppKit
import SwiftUI

enum DecepticonWindow {
    static let windowID = "decepticon"

    /// The workspace's terminal needs the app's own Ghostty instance, and a tool window is
    /// opened from menus and palettes with no SwiftUI environment to inherit it from, so it
    /// is handed over here.
    static func show() {
        guard TellurionSettings.isOn(.decepticon) else { return }
        guard let ghostty = (NSApp.delegate as? AppDelegate)?.ghostty else { return }
        AgentToolWindows.show(id: windowID, title: "Decepticon", size: NSSize(width: 1280, height: 860)) {
            DecepticonWorkspaceView().environmentObject(ghostty)
        }
    }
}
#endif
