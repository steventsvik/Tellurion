import Foundation
import Testing
@testable import Ghostty

/// The Teams page's saved teams, over the ones that are really kept.
@MainActor struct TeamsConnectionTests {
    private func scratch() throws -> (page: TeamsConnection, all: ClassicOrchestrators, folder: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("teams-connection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let setups = SavedTeamList(store: SavedTeamStore(file: folder.appendingPathComponent("teams.json")))
        let all = ClassicOrchestrators(store: ClassicOrchestratorStore(file: folder.appendingPathComponent("orchestrators.json")))
        return (TeamsConnection(library: SavedTeamLibrary(setups: setups, all: all, installed: ["claude"]), setups: setups, all: all), all, folder.path)
    }

    @Test func theQuestionNamesTheTabsAndNothingClosesUntilItsClose() throws {
        let (page, all, folder) = try scratch()
        all.open(root: folder)
        #expect(try page.capture(root: folder, name: "Shop").isEmpty)
        let row = try #require(page.rows().first)
        #expect(row.name == "Shop" && row.isOpen && page.isReady)
        let question = try #require(page.closing(row.id))
        #expect(question.title.contains("Shop") && question.detail == question.message)
        #expect(page.rows().first?.isOpen == true)
        try question.close()
        #expect(page.rows().first?.isOpen == false && page.closing(row.id) == nil)
    }

    @Test func aRefusedOpenMakesNoManager() throws {
        let (page, all, folder) = try scratch()
        all.open(root: folder)
        _ = try page.capture(root: folder, name: "Shop")
        let row = try #require(page.rows().first)
        all.remove(root: folder)
        try FileManager.default.removeItem(atPath: folder)
        #expect(throws: (any Error).self) { try page.open(row.id, from: nil, keeping: false) }
        #expect(all.orchestrator(root: folder) == nil)
    }

    @Test func itsOwnMessageNamesEveryTab() {
        let items = ["Ada", "Claude Code", "Claude Code 2"].map { SavedTeamClosing.Item(pane: UUID(), label: $0, kind: "Claude Code", working: $0 == "Ada") }
        let asked = SavedTeamClosing(team: "Shop", items: items)
        let question = SavedTeamQuestion(title: asked.title, tabs: items.map(\.label), message: asked.message, button: asked.button, close: {})
        #expect(question.detail == asked.message)
    }

    @Test func whatOpeningReplacesIsKnownBefore() throws {
        TeamsConnection.connectNames()
        let (page, all, folder) = try scratch()
        let manager = all.make(root: folder, name: "Vega", from: nil, adopting: false)
        manager.setGoal("Ship", for: manager.id)
        _ = try page.capture(root: folder, name: "Shop")
        let id = try #require(page.rows().first?.id)
        #expect(page.replacing(id).isEmpty)
        try #require(page.closing(id)).close()
        manager.setGoal("Something new", for: manager.id)
        manager.setName("Nova")
        #expect(page.replacing(id) == ["goal", "manager's name"])
        manager.setName("")
        #expect(page.replacing(id) == ["goal"])
    }

    /// After a relaunch that didn't bring its tabs back, a team opened again has each member once.
    @Test func theTabsAMemberHadBeforeAreForgotten() throws {
        let (_, _, folder) = try scratch()
        let old = ClassicOrchestratorRecord.Member(pane: UUID().uuidString, role: nil, name: "Ada")
        let stranger = ClassicOrchestratorRecord.Member(pane: UUID().uuidString, role: nil, name: "Cy")
        let file = URL(fileURLWithPath: folder).appendingPathComponent("later.json")
        ClassicOrchestratorStore(file: file).save([folder: .init(goal: "Ship", members: [old, stranger])])
        let later = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        later.open(root: folder, adopting: false)
        #expect(Set(later.away(root: folder).map(\.pane)) == [old.pane, stranger.pane])
        let gone = TeamsConnection.replaced(later.away(root: folder), by: [SavedTeam.Member(program: "claude", name: "Ada")])
        later.forget(gone, root: folder)
        #expect(Set(later.away(root: folder).map(\.pane)) == [stranger.pane])
        #expect(ClassicOrchestratorStore(file: file).load()[folder]?.members?.map(\.pane) == [stranger.pane])
        // By the terminal it was last in, whatever it was called.
        var renamed = SavedTeam.Member(program: "claude", name: "Dax")
        renamed.tab = old.pane
        #expect(TeamsConnection.replaced([old, stranger], by: [renamed]).map(\.uuidString) == [old.pane])
    }

    /// Keeping what the manager has: its own goal, settings and name are there after opening, and
    /// your latest choices aren't touched.
    @Test func aManagersOwnSettingsCanBeKept() throws {
        TeamsConnection.connectNames()
        let (page, all, folder) = try scratch()
        let manager = all.make(root: folder, name: "Vega", from: nil, adopting: false)
        manager.setGoal("Ship", for: manager.id)
        manager.setTurns(4)
        _ = try page.capture(root: folder, name: "Shop")
        let id = try #require(page.rows().first?.id)
        func change() throws {
            try #require(page.closing(id)).close()
            manager.setGoal("Something new", for: manager.id)
            manager.setTurns(8)
            manager.setName("Nova")
        }
        try change()
        #expect(page.replacing(id) == ["goal", "turn limit", "manager's name"])
        let last = all.lastChoices?.turns
        _ = try page.open(id, from: nil, keeping: true)
        #expect(manager.team.goal == "Something new" && manager.team.turns == 8 && manager.name == "Nova")
        #expect(all.lastChoices?.turns == last)
        try change()
        _ = try page.open(id, from: nil, keeping: false)
        #expect(manager.team.goal == "Ship" && manager.team.turns == 4 && manager.name == "Vega")
    }

    /// What the manager has on its usual setting is kept too, and the question names it.
    @Test func keepingCoversWhatIsNotSet() throws {
        let (page, all, folder) = try scratch()
        let manager = all.make(root: folder, name: "Vega", from: nil, adopting: false)
        let before = manager.own
        manager.setControls { $0 = OrchestratorControls(); $0.reviewsPlan = true }
        manager.setTurns(20)
        manager.setEngine(.codex)
        _ = try page.capture(root: folder, name: "Shop")
        let id = try #require(page.rows().first?.id)
        try #require(page.closing(id)).close()
        manager.putBack(before)
        manager.setControls { $0 = OrchestratorControls() }
        manager.setTurns(OrchestratorTeams.turns)
        manager.setGoal("Something new", for: manager.id)
        // The conversation its engine is in is kept as well.
        manager.brain.seat = .init(engine: .claude, session: "talk", model: nil)
        let own = SavedTeamActions.settings(of: manager)
        #expect(own.controls == nil && own.turns == nil && own.engine == nil)
        #expect(page.replacing(id) == ["turn limit", "engine", "setup"])
        _ = try page.open(id, from: nil, keeping: true)
        #expect(SavedTeamActions.settings(of: manager) == own)
        #expect(manager.brain.preferredEngine == nil && manager.brain.seat == .init(engine: .claude, session: "talk", model: nil))
    }
}
