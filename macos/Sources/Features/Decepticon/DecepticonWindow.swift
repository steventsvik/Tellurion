#if os(macOS)
import AppKit
import SwiftUI

enum DecepticonWindow {
    static let windowID = "decepticon"

    @MainActor
    static func show() {
        guard TellurionSettings.isOn(.decepticon) else { return }
        guard let ghostty = DecepticonWorkspace.host() else { return }
        AgentToolWindows.show(id: windowID, title: "Decepticon", size: NSSize(width: 1280, height: 860)) {
            DecepticonWorkspaceView().environmentObject(ghostty)
        }
    }
}
#endif
