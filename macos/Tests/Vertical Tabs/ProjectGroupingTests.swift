import Foundation
import Testing

@testable import Ghostty

/// Which tabs the sidebar gathers under one name.
struct ProjectGroupingTests {
    private let windows = (0..<4).map { _ in NSObject() }

    private func tab(_ index: Int, in folder: String, agents: Int = 1) -> VerticalTabsProjects.Tab {
        .init(id: ObjectIdentifier(windows[index]), place: VerticalTabsProjects.place(of: folder), agents: agents)
    }

    @Test func agentsInTheHomeFolderAreGatheredUnderHome() throws {
        let home = NSHomeDirectory()
        // A plain shell there stays on its own; one an orchestrator manages is with the agents.
        var managed = tab(3, in: home, agents: 0)
        managed.managed = true
        let groups = VerticalTabsProjects.gather([tab(0, in: home), tab(1, in: home + "/"), tab(2, in: home, agents: 0), managed], ungrouped: [])
        let group = try #require(groups.values.first)
        #expect(groups.count == 1 && group.members == Set([0, 1, 3].map { ObjectIdentifier(windows[$0]) }))
        #expect(group.name == "Home" && group.agents == 2 && !group.isProject)
    }

    @Test func oneTabInTheHomeFolderIsListedOnItsOwn() {
        #expect(VerticalTabsProjects.gather([tab(0, in: NSHomeDirectory())], ungrouped: []).isEmpty)
        #expect(VerticalTabsProjects.gather([tab(0, in: "/")], ungrouped: []).isEmpty)
        // Plain shells don't make a group, however many.
        let shells = (0..<4).map { tab($0, in: NSHomeDirectory(), agents: 0) }
        #expect(VerticalTabsProjects.gather(shells, ungrouped: []).isEmpty)
    }

    @Test func aPlainFolderIsAGroupFromItsFirstTab() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("grouping-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = VerticalTabsProjects.gather([tab(0, in: folder.path)], ungrouped: [])
        #expect(one.count == 1 && one.values.first?.isProject == true)
        // The home folder's tabs are a group of their own.
        let home = NSHomeDirectory()
        let both = VerticalTabsProjects.gather([tab(0, in: folder.path), tab(1, in: folder.path), tab(2, in: home), tab(3, in: home)], ungrouped: [])
        #expect(both.count == 2 && both.values.allSatisfy { $0.members.count == 2 })
    }

    @Test func aGroupYouTurnedOffStaysOff() {
        let home = NSHomeDirectory()
        #expect(VerticalTabsProjects.gather([tab(0, in: home), tab(1, in: home)], ungrouped: [ProjectPath.home]).isEmpty)
    }

    @Test func onlyTheHomeFolderAndWhatIsAboveItArentProjects() {
        #expect(!VerticalTabsProjects.isProject("/users/ada", home: "/users/ada"))
        #expect(!VerticalTabsProjects.isProject("/users", home: "/users/ada"))
        #expect(!VerticalTabsProjects.isProject("/", home: "/users/ada"))
        #expect(VerticalTabsProjects.isProject("/users/ada/notes", home: "/users/ada"))
        #expect(VerticalTabsProjects.isProject("/users/ad", home: "/users/ada"))
    }
}
