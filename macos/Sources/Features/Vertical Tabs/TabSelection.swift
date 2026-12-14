#if os(macOS)
import AppKit

extension NSWindow {
    /// Shows this window, as the selected tab when it's one of several.
    func showAsSelectedTab() {
        rejoinFullScreenTabs()
        if let group = tabGroup, group.selectedWindow !== self { group.selectedWindow = self }
        makeKeyAndOrderFront(nil)
    }

    /// A tab that missed its window's move into full screen is put back among the tabs first.
    ///
    /// A tab made while nothing could be drawn (the screen locked, the display asleep) can
    /// stay at its windowed size though the tab shown is in full screen, or end up a hidden
    /// window of its own. Selecting it then shows a black screen while macOS tries to take
    /// one window of the group into full screen by itself. Leaving the group and joining it
    /// again is how a new tab gets the group's full screen frame, so that's done here, at
    /// the tab's own place among the others. Tabs that are in step are left alone.
    func rejoinFullScreenTabs() {
        guard !NSApp.isHidden, !isMiniaturized, !styleMask.contains(.fullScreen) else { return }
        if let group = tabGroup, group.windows.count > 1 {
            guard let shown = group.selectedWindow, shown !== self, shown.styleMask.contains(.fullScreen),
                  let index = group.windows.firstIndex(of: self) else { return }
            let others = group.windows.filter { $0 !== self }
            group.removeWindow(self)
            if index > 0 {
                others[index - 1].addTabbedWindowSafely(self, ordered: .above)
            } else {
                others[0].addTabbedWindowSafely(self, ordered: .below)
            }
        } else if !isVisible, tabbingMode != .disallowed, windowController is TerminalController,
                  let front = TerminalController.preferredParent?.window, front !== self,
                  front.styleMask.contains(.fullScreen) {
            (front.tabGroup?.windows.last ?? front).addTabbedWindowSafely(self, ordered: .above)
        }
    }
}
#endif
