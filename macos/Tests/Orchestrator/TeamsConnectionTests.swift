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
        return (TeamsConnection(library: SavedTeamLibrary(setups: setups, all: all, installed: ["claude"]), all: all), all, folder.path)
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
        #expect(throws: (any Error).self) { try page.open(row.id, from: nil) }
        #expect(all.orchestrator(root: folder) == nil)
    }

    @Test func itsOwnMessageNamesEveryTab() {
        let items = ["Ada", "Claude Code", "Claude Code 2"].map { SavedTeamClosing.Item(pane: UUID(), label: $0, kind: "Claude Code", working: $0 == "Ada") }
        let asked = SavedTeamClosing(team: "Shop", items: items)
        let question = SavedTeamQuestion(title: asked.title, tabs: items.map(\.label), message: asked.message, button: asked.button, close: {})
        #expect(question.detail == asked.message)
    }
}
