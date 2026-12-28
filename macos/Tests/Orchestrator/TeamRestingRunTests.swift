import Foundation
import Testing
@testable import Ghostty

/// A team nobody is looking at reads nothing: its manager's last run stays in its file, and the
/// list says where it stood from what was kept about it.
struct TeamRestingRunTests {
    /// A project naming a run that's on disk as `write` leaves it, with `last` kept about it.
    private struct Kept {
        let all: ClassicOrchestrators, root: String, run: UUID, file: URL
    }

    private func setUp(last: (UUID) -> ClassicOrchestratorRecord.Last?, write: (OrchestratorJournal) -> Void) throws -> Kept {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("resting-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("orchestrators.json")
        let root = "/tmp/resting-\(UUID().uuidString)"
        let header = OrchestratorRun.Header(id: UUID(), goal: "Ship the login fix", project: root, engine: "claude", model: nil, started: Date())
        let journal = OrchestratorJournal(header)
        journal.add(.init(at: header.started, turn: 0, kind: "user", text: "Ship the login fix"))
        journal.add(.init(turn: 1, started: header.started, seconds: 2))
        write(journal)
        OrchestratorJournal.flush()
        ClassicOrchestratorStore(file: file).save([root: ClassicOrchestratorRecord(goal: header.goal, run: header.id.uuidString, last: last(header.id))])
        return Kept(all: ClassicOrchestrators(store: ClassicOrchestratorStore(file: file)), root: root, run: header.id, file: file)
    }

    private func tidy(_ file: URL, _ run: UUID) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        try? FileManager.default.removeItem(at: OrchestratorJournal.file(for: run))
    }

    @Test @MainActor func aTeamInTheListSaysWhereItStoodWithoutReadingItsRun() async throws {
        let kept = try setUp(last: { .init(run: $0.uuidString, ending: "done", turn: 3, says: "All in.") }, write: { $0.end(.done) })
        defer { tidy(kept.file, kept.run) }
        let orchestrators = kept.all, root = kept.root, run = kept.run, file = kept.file
        let team = orchestrators.open(root: root)
        // Long enough for a read to have come back, had one been started.
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(team.isAsleep && team.mind.record == nil && team.mind.log.isEmpty)
        #expect(team.status.line == "Done" && team.status.turn == 3 && team.says == "All in.")
        let listed = try #require(orchestrators.teams().teams.first { $0.root == root })
        #expect(listed.status.line == "Done" && listed.says == "All in.")
        #expect(team.isAsleep)
        // Nothing about it changes in the file for having been listed.
        #expect(orchestrators.record(root: root)?.last == .init(run: run.uuidString, ending: "done", turn: 3, says: "All in."))
    }

    @Test @MainActor func aRunThatWasNotEndedReadsAsCutShortAndItsPlanAsWaiting() throws {
        let kept = try setUp(last: { .init(run: $0.uuidString, ending: nil, turn: 4, plan: true) }, write: { _ in })
        defer { tidy(kept.file, kept.run) }
        let orchestrators = kept.all, root = kept.root, run = kept.run, file = kept.file
        let team = orchestrators.open(root: root)
        #expect(team.isAsleep && team.status.tone == .needsYou && team.status.reviewing)
        let second = try setUp(last: { .init(run: $0.uuidString, ending: nil, turn: 4) }, write: { _ in })
        defer { tidy(second.file, second.run) }
        #expect(second.all.open(root: second.root).status.line == "Cut short at turn 4")
    }

    @Test @MainActor func lookingAtItsConversationReadsTheRunBack() throws {
        let kept = try setUp(last: { .init(run: $0.uuidString, ending: "stopped", turn: 1) }, write: { $0.end(.stopped) })
        defer { tidy(kept.file, kept.run) }
        let orchestrators = kept.all, root = kept.root, run = kept.run, file = kept.file
        let team = orchestrators.open(root: root)
        #expect(team.isAsleep)
        let brain = team.brain
        #expect(!team.isAsleep && brain.record?.id == run && brain.ending == .stopped && brain.log.contains { $0.text == "Ship the login fix" })
        #expect(team.status.line == "Stopped")
    }

    @Test @MainActor func aCardComingIntoViewReadsItOffTheMainThread() async throws {
        let kept = try setUp(last: { .init(run: $0.uuidString, ending: "done", turn: 1) }, write: { $0.end(.done) })
        defer { tidy(kept.file, kept.run) }
        let orchestrators = kept.all, root = kept.root, run = kept.run, file = kept.file
        let team = orchestrators.open(root: root)
        team.wake(later: true)
        team.wake(later: true)
        #expect(team.isAsleep)
        for _ in 0..<300 where team.isAsleep { try? await Task.sleep(nanoseconds: 100_000_000) }
        #expect(!team.isAsleep && team.mind.record?.id == run && team.mind.ending == .done)
    }

    @Test @MainActor func aFileFromBeforeReadsTheRunAtOnceAndKeepsWhereItStood() async throws {
        let kept = try setUp(last: { _ in nil }, write: { $0.end(.stopped) })
        defer { tidy(kept.file, kept.run) }
        let orchestrators = kept.all, root = kept.root, run = kept.run, file = kept.file
        let team = orchestrators.open(root: root)
        for _ in 0..<300 where team.isAsleep { try? await Task.sleep(nanoseconds: 100_000_000) }
        #expect(team.mind.record?.id == run && team.status.line == "Stopped")
        for _ in 0..<50 where orchestrators.record(root: root)?.last == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        #expect(orchestrators.record(root: root)?.last == .init(run: run.uuidString, ending: "stopped", turn: 1))
        // And the next launch finds it in the file.
        #expect(ClassicOrchestratorStore(file: file).load()[root]?.last?.ending == "stopped")
    }

    @Test func whatIsKeptAboutARunIsCheckedLikeTheRest() {
        let run = UUID().uuidString
        var record = ClassicOrchestratorRecord(run: run, last: .init(run: run, ending: "exploded", turn: -4, plan: false, says: String(repeating: "a", count: 900)))
        var checked = record.checked.last
        #expect(checked?.ending == nil && checked?.turn == 0 && checked?.plan == nil && (checked?.says?.count ?? 0) <= 201)
        // About some other run: dropped.
        record.last?.run = UUID().uuidString
        checked = record.checked.last
        #expect(checked == nil)
    }
}
