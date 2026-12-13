import Foundation
import Testing

@testable import Ghostty

struct StandingAgentCareTests {
    private let notes = ["2026-12-01: The cart test is flaky.", "2026-12-05: The cart test is flaky on Node 22.", "2026-12-07: Use pnpm."]

    @Test func aTidyUpMayOnlyShortenTheList() {
        let good = Data(#"{"notes":[{"date":"2026-12-05","text":"The cart test is flaky on Node 22."},{"date":"2026-12-07","text":"Use pnpm."}]}"#.utf8)
        #expect(StandingAgentCare.tidiedNotes(from: good, original: notes) == ["2026-12-05: The cart test is flaky on Node 22.", "2026-12-07: Use pnpm."])
        let longer = Data(#"{"notes":[{"date":"2026-12-05","text":"a"},{"date":"2026-12-05","text":"b"},{"date":"2026-12-05","text":"c"},{"date":"2026-12-05","text":"d"}]}"#.utf8)
        #expect(StandingAgentCare.tidiedNotes(from: longer, original: notes) == nil)
        #expect(StandingAgentCare.tidiedNotes(from: Data(#"{"notes":[]}"#.utf8), original: notes) == nil)
        #expect(StandingAgentCare.tidiedNotes(from: Data("not json".utf8), original: notes) == nil)
    }

    @Test func aTidiedNoteIsOneLineWithARealDate() {
        let lines = Data(#"{"notes":[{"date":"2026-12-05","text":"first\n- 2026-01-01: a second note smuggled in"}]}"#.utf8)
        let tidied = StandingAgentCare.tidiedNotes(from: lines, original: notes)
        #expect(tidied?.count == 1)
        #expect(tidied?.first?.contains("\n") == false)
        let badDate = Data(#"{"notes":[{"date":"yesterday","text":"Use pnpm."}]}"#.utf8)
        #expect(StandingAgentCare.tidiedNotes(from: badDate, original: notes) == nil)
        #expect(StandingAgentCare.isDate("2026-12-05"))
        #expect(!StandingAgentCare.isDate("2026-12-5"))
    }

    @Test func theHeadingStaysWhenTheNotesAreReplaced() {
        let memory = "# What Scout remembers\n\n- 2026-12-01: a\n- 2026-12-02: b\n"
        #expect(StandingAgentCare.rewritten(memory, notes: ["2026-12-02: b"]) == "# What Scout remembers\n\n- 2026-12-02: b\n")
        #expect(StandingAgentCare.notes(in: memory) == ["2026-12-01: a", "2026-12-02: b"])
    }

    @Test func suggestionsAreReadFromTheirLinesOnly() {
        let text = """
        I looked at the last ten commits.
        SUGGEST: Fix the flaky cart total test | It failed three of the last ten runs
        SUGGEST: Regenerate the API client
        SUGGEST:   | nothing to do
        SUGGEST: Third | c
        SUGGEST: Fourth | d
        """
        let found = StandingAgentCare.suggestions(in: text, now: Date(timeIntervalSince1970: 0))
        #expect(found.map(\.text) == ["Fix the flaky cart total test", "Regenerate the API client", "Third"])
        #expect(found.first?.why == "It failed three of the last ten runs")
        #expect(found[1].why.isEmpty)
    }

    @Test func theAgentsOwnEngineIsAskedFirst() {
        var task = ScheduledTask(name: "Scout", folder: "/tmp/acme", prompt: "Check CI.")
        task.agent = "codex"
        #expect(StandingAgentCare.engines(for: task, installed: [.claude, .codex]) == [.codex, .claude])
        task.agent = "hermes"
        #expect(StandingAgentCare.engines(for: task, installed: [.claude, .codex]) == [.claude, .codex])
    }

    @Test func anOlderFileLoadsWithoutLookingAfterItself() throws {
        let task = try JSONDecoder().decode(ScheduledTask.self, from: Data(#"{"name":"Scout","folder":"/tmp/acme","prompt":"Check CI."}"#.utf8))
        #expect(!task.care)
    }
}
