import AppKit
import Testing
@testable import Ghostty

/// A tab that has closed is let go of, whatever was opened in it, and what ran in it ends. The
/// windows here are never put on screen.
@MainActor @Suite(.ownThreads) struct ClosedTabTests {
    /// Closes a window with one terminal running `cat`, once `use` has done something with it.
    /// Returns what's left of it after a while. Not its window: AppKit may keep a closed one a while.
    private func close(after use: (TerminalController) -> Void) async throws -> [String] {
        let ghostty = try #require((NSApp.delegate as? AppDelegate)?.ghostty)
        var config = Ghostty.SurfaceConfiguration()
        config.command = "/bin/cat"
        weak var controller: TerminalController?
        weak var window: NSWindow?
        weak var surface: Ghostty.SurfaceView?
        try autoreleasepool {
            let made = TerminalController(ghostty, withBaseConfig: config)
            controller = made
            window = try #require(made.window)
            surface = try #require(made.surfaceTree.root?.leftmostLeaf())
        }
        #expect(await holds { surface?.surfaceModel?.foregroundPID != nil })
        let pid = try #require(surface?.surfaceModel?.foregroundPID.flatMap(Int32.init(exactly:)))
        autoreleasepool {
            if let controller { use(controller) }
            window?.close()
        }
        _ = await holds { controller == nil && surface == nil && kill(pid, 0) != 0 }
        return [controller.map { _ in "controller" }, surface.map { _ in "terminal" },
                kill(pid, 0) == 0 ? "program" : nil].compactMap(\.self)
    }

    private func holds(_ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(60)
        while !condition() {
            if Date() > end { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    @Test func aPlainTab() async throws {
        let left = try await close { _ in }
        #expect(left == [])
    }

    @Test func aTabWithAnAgent() async throws {
        let left = try await close { controller in
            guard let surface = controller.surfaceTree.root?.leftmostLeaf() else { return }
            VerticalTabsAgents.shared.setStaticAgent(.claude, task: "Test", on: surface)
            NotificationCenter.default.post(name: VerticalTabsAgents.didChange, object: surface)
            VerticalTabs.setNeedsRefresh()
        }
        #expect(left == [])
    }

    @Test func aTabWhoseEditorWasAskedFor() async throws {
        let left = try await close { _ = EditorPanel.shared.session(for: $0) }
        #expect(left == [])
    }

    @Test func aTabWithVisualFix() async throws {
        let left = try await close { _ = VisualFixPanel.shared.session(for: $0) }
        #expect(left == [])
    }

    @Test func aHermesTab() async throws {
        let left = try await close { controller in
            guard let surface = controller.surfaceTree.root?.leftmostLeaf() else { return }
            HermesSessions.shared.follow(surface, in: controller)
        }
        #expect(left == [])
    }

    @Test func aWindowsCloseIsHeardOnce() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var heard = 0
        TerminalWindows.whenClosed(window) { heard += 1 }
        window.close()
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        #expect(heard == 1)
    }

    @Test func aTabWithAPaneOpenIsNotClosedByItself() async throws {
        _ = try await close { controller in
            #expect(!ScheduledTasks.hasPanes(controller))
            ReviewPane.shared.toggle(controller)
            #expect(ScheduledTasks.hasPanes(controller) == ReviewPane.shared.isVisible(controller))
        }
    }

    /// A saved team opened again right after closing has its members' names, though the windows of
    /// the closed tabs are still there.
    @Test func aClosedTabsNameIsFreeAtOnce() throws {
        let ghostty = try #require((NSApp.delegate as? AppDelegate)?.ghostty)
        var config = Ghostty.SurfaceConfiguration()
        config.command = "/bin/cat"
        let closed = TerminalController(ghostty, withBaseConfig: config), fresh = TerminalController(ghostty, withBaseConfig: config)
        defer { fresh.window?.close() }
        closed.titleOverride = "Ada"
        closed.window?.close()
        #expect(TerminalController.all.contains { $0 === closed })
        let pane = try #require(fresh.surfaceTree.root?.leftmostLeaf()).id
        // An open tab keeps its name to itself.
        SavedTeamActions.name(pane, "Ada", open: [closed, fresh])
        #expect(fresh.titleOverride == nil)
        SavedTeamActions.name(pane, "Ada")
        #expect(fresh.titleOverride == "Ada")
    }
}
