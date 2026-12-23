import Foundation
import Testing
@testable import Ghostty

/// An orchestrator's run as it's kept on disk: added to line by line, and read back whole.
struct OrchestratorRunTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("runs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func header(_ goal: String = "Ship the login fix", project: String = "/work/app", started: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> OrchestratorRun.Header {
        OrchestratorRun.Header(id: UUID(), goal: goal, project: project, engine: "claude", model: "opus", started: started)
    }

    @Test func aRunIsReadBackAsItWasWritten() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = header()
        let start = header.started
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(.init(at: start, turn: 0, kind: "user", text: "Ship the login fix", images: 1))
        journal.add(.init(at: start.addingTimeInterval(4), turn: 1, kind: "say", text: "Two agents: one fixes, one tests."))
        journal.add(.init(at: start.addingTimeInterval(4), turn: 1, kind: "action", text: "Sent Claude Code: fix the token check"))
        journal.add(.init(turn: 1, started: start, seconds: 4, dollars: 0.021, tokensIn: 9000, tokensOut: 300, session: "2b4826aa-54e3-4961-bfd1-c5d6d4c4f915"))
        journal.add(.init(turn: 2, started: start.addingTimeInterval(60), seconds: 6, dollars: nil, tokensIn: 100, tokensOut: 20, session: nil))
        journal.end(.done, at: start.addingTimeInterval(70))

        let run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.header == header)
        #expect(run.entries.map(\.kind) == ["user", "say", "action"])
        #expect(run.entries[0].images == 1 && run.entries[1].turn == 1)
        #expect(run.turns.map(\.turn) == [1, 2])
        #expect(run.ending == .done && !run.wasCutShort)
        #expect(run.session == "2b4826aa-54e3-4961-bfd1-c5d6d4c4f915")
        #expect(run.turn == 2 && run.thinking == 10 && run.span == 70)
        // One turn has no price: the total says it's at least this much.
        #expect(run.dollars == 0.021 && run.hasUnpricedTurns && run.costLine == "$0.02+")
        #expect(run.entries(of: 1).count == 2)
    }

    @Test func aRunWithNoEndWasCutShortAndCarryingOnReopensIt() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = header()
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(.init(at: header.started, turn: 1, kind: "say", text: "Working."))
        #expect(OrchestratorJournal.load(header.id, in: folder)?.wasCutShort == true)
        journal.end(.stopped)
        #expect(OrchestratorJournal.load(header.id, in: folder)?.ending == .stopped)
        // What's noted after it ended is in its log, and it stays ended.
        let later = OrchestratorJournal(continuing: header.id, in: folder)
        later.add(.init(at: Date(), turn: 1, kind: "event", text: "Ada finished"))
        later.add(OrchestratorRun.Spend(turn: 1, name: "Ada", tokens: 10, dollars: 0.01))
        var run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.ending == .stopped && run.entries.count == 2)
        // Carried on later, by a journal that only knows the run's id.
        later.reopen()
        later.add(.init(at: Date(), turn: 2, kind: "event", text: "Carrying on."))
        run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.wasCutShort && run.entries.count == 3 && run.header == header)
    }

    @Test @MainActor func aFinishedRunStaysFinishedWhateverHappensAfter() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = FakeOrchestratorHost()
        let ada = host.wire("Ada", kind: .claude)
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.canned = [OrchestratorReply(say: "Nothing to do.", actions: [], done: true)]
        brain.command("Ship the login fix")
        await settle(brain)
        #expect(brain.ending == .done)
        // An agent says something after the run is over: it's logged, and that's all.
        brain.agentsChanged([.init(tile: ada, name: "Ada", activity: .done, detail: nil, answer: "Late.")])
        let first = try #require(brain.record?.id)
        #expect(OrchestratorJournal.load(first, in: folder)?.ending == .done)

        // The next command is a run of its own, and starts at turn 0 whatever the last one reached.
        brain.canned = [OrchestratorReply(say: "Also nothing.", actions: [], done: true)]
        brain.command("And the tests")
        await settle(brain)
        let second = try #require(brain.record?.id)
        let run = try #require(OrchestratorJournal.load(second, in: folder))
        #expect(second != first && run.entries.first?.kind == "user" && run.entries.first?.turn == 0)
        #expect(run.turn == 1 && run.ending == .done)
    }

    @Test func whatSomeoneElseWroteIsCutToSize() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        let long = String(repeating: "x", count: 50_000)
        let lines = [
            #"{"run":{"id":"\#(id.uuidString)","goal":"\#(long)","project":"/p","engine":"rm -rf","model":"--dangerous","started":1800000000}}"#,
            #"{"run":{"id":"\#(UUID().uuidString)","goal":"a second header","project":"/q","started":1}}"#,
            #"{"entry":{"at":1800000001,"turn":-5,"kind":"say","text":"\#(long)","images":999}}"#,
            #"{"entry":{"at":1800000002,"turn":1,"kind":"shell","text":"not a kind we know"}}"#,
            #"{"turn":{"turn":1,"started":1800000000,"seconds":1e99,"dollars":-4,"tokensIn":-1,"tokensOut":5,"session":"--resume-anything; rm"}}"#,
            "not json at all",
            #"{"turn":{"turn":2,"started":1800000000,"seconds":3,"dollars":0.5,"session":"abc12345-def"}}"#,
        ]
        try lines.joined(separator: "\n").write(to: OrchestratorJournal.file(for: id, in: folder), atomically: true, encoding: .utf8)
        let run = try #require(OrchestratorJournal.load(id, in: folder))
        #expect(run.header.goal.count <= 4001 && run.header.project == "/p")
        #expect(run.header.engine == nil && run.header.model == nil)
        #expect(run.entries.count == 1 && run.entries[0].text.count <= 8001 && run.entries[0].turn == 0 && run.entries[0].images == 20)
        #expect(run.turns.count == 2)
        #expect(run.turns[0].seconds == 86_400 && run.turns[0].dollars == nil && run.turns[0].tokensIn == 0 && run.turns[0].session == nil)
        #expect(run.session == "abc12345-def")
        // Another run's file isn't this one, whatever it's called.
        #expect(OrchestratorJournal.load(UUID(), in: folder) == nil)
        try lines.joined(separator: "\n").write(to: OrchestratorJournal.file(for: UUID(), in: folder), atomically: true, encoding: .utf8)
    }

    @Test func aSessionIsOnlyWhatOneLooksLike() {
        #expect(OrchestratorJournal.isSession("2b4826aa-54e3-4961-bfd1-c5d6d4c4f915"))
        #expect(OrchestratorJournal.isSession("019ab3c4_thread"))
        #expect(!OrchestratorJournal.isSession("--model"))
        #expect(!OrchestratorJournal.isSession("abc def"))
        #expect(!OrchestratorJournal.isSession("short"))
        #expect(!OrchestratorJournal.isSession(String(repeating: "a", count: 200)))
    }

    @Test func aProjectsRunsAreListedNewestFirstAndOldOnesGo() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let day: TimeInterval = 86_400, now = Date()
        let old = header("old", started: now.addingTimeInterval(-3 * day)), new = header("new", started: now.addingTimeInterval(-day))
        let other = header("other project", project: "/work/site", started: now)
        for header in [old, new, other] { _ = OrchestratorJournal(header, in: folder) }
        #expect(OrchestratorJournal.runs(project: "/work/app", in: folder).map(\.header.goal) == ["new", "old"])

        // Past a month, a file goes; so does anything beyond the newest fifty.
        let stale = OrchestratorJournal.file(for: old.id, in: folder)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-40 * day)], ofItemAtPath: stale.path)
        OrchestratorJournal.prune(in: folder, now: now)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(OrchestratorJournal.runs(project: "/work/app", in: folder).map(\.header.goal) == ["new"])
    }

    @Test func moneyAndTimeReadPlainly() {
        #expect(OrchestratorRun.money(0.004) == "<$0.01" && OrchestratorRun.money(0.42) == "$0.42" && OrchestratorRun.money(123.4) == "$123")
        #expect(OrchestratorRun.time(45) == "45s" && OrchestratorRun.time(200) == "3m 20s" && OrchestratorRun.time(3900) == "1h 05m")
        var run = OrchestratorRun(header: header())
        #expect(run.dollars == nil && run.costLine == nil)
        run.turns = [.init(turn: 1, started: Date(), seconds: 1, dollars: 0.1), .init(turn: 2, started: Date(), seconds: 1, dollars: 0.2)]
        #expect(run.costLine == "$0.30" && !run.hasUnpricedTurns)
    }

    // MARK: Written as the brain works

    @MainActor private func settle(_ brain: OrchestratorBrain) async {
        for _ in 0..<100 where brain.running || brain.busy { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    @Test @MainActor func aCommandIsKeptAsItIsWorkedOn() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = FakeOrchestratorHost()
        _ = host.wire("Claude Code", kind: .claude)
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.canned = [
            OrchestratorReply(say: "One agent can do this.", actions: [OrchestratorAction(type: "send", agent: "A1", text: "Fix the login bug")], done: false),
        ]
        brain.command("Ship the login fix")
        await settle(brain)

        let id = try #require(host.runs.last ?? nil)
        #expect(brain.record?.id == id)
        let run = try #require(OrchestratorJournal.load(id, in: folder))
        #expect(run.header.goal == "Ship the login fix" && run.header.project == "/work/app")
        #expect(run.entries.map(\.kind) == ["user", "say", "action"])
        #expect(run.entries.map(\.turn) == [0, 1, 1])
        #expect(run.turns.map(\.turn) == [1])
        // What's in memory is what's on disk.
        #expect(brain.record?.entries.map(\.text) == run.entries.map(\.text))
        #expect(brain.record?.turns.count == 1)
    }

    @Test @MainActor func howItEndedIsWrittenWhenItsKnown() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = FakeOrchestratorHost()
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.canned = [OrchestratorReply(say: "Nothing to do.", actions: [], done: true)]
        brain.command("Is anything left?")
        await settle(brain)
        let first = try #require(host.runs.last ?? nil)
        #expect(OrchestratorJournal.load(first, in: folder)?.ending == .done)

        // A new command is a new run; the one it replaced is over, not cut short.
        brain.canned = [OrchestratorReply(say: "", actions: [OrchestratorAction(type: "wait")], done: false),
                        OrchestratorReply(say: "", actions: [], done: true)]
        brain.command("Wait for them")
        let second = try #require(host.runs.last ?? nil)
        #expect(second != first)
        brain.command("Something else")
        await settle(brain)
        #expect(OrchestratorJournal.load(second, in: folder)?.ending == .stopped)
        #expect(OrchestratorJournal.runs(project: "/work/app", in: folder).count == 3)

        // Cleared: it has no run any more.
        brain.clear()
        #expect(host.runs.last == .some(nil) && brain.record == nil)
    }

    // MARK: Coming back

    @Test @MainActor func aRunCutShortComesBackAndCarriesOn() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        // What a launch finds: a run with turns and a log, and nothing saying how it ended.
        let header = header()
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(.init(at: header.started, turn: 0, kind: "user", text: "Ship the login fix"))
        journal.add(.init(at: header.started, turn: 2, kind: "say", text: "Waiting on the tests."))
        journal.add(.init(turn: 2, started: header.started, seconds: 3, dollars: 0.01, session: "2b4826aa-54e3-4961"))
        let saved = try #require(OrchestratorJournal.load(header.id, in: folder))

        let host = FakeOrchestratorHost()
        _ = host.wire("Claude Code", kind: .claude)
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.restore(saved)
        #expect(brain.ending == .interrupted && brain.turn == 2 && !brain.running)
        #expect(brain.log.map(\.kind) == [.user, .say])
        #expect(brain.canResume)
        // Putting it back wrote nothing: it's still cut short on disk.
        #expect(OrchestratorJournal.load(header.id, in: folder)?.wasCutShort == true)

        brain.canned = [OrchestratorReply(say: "The tests passed; that's everything.", actions: [], done: true)]
        brain.resume()
        await settle(brain)
        #expect(brain.turn == 3 && brain.ending == .done && !brain.canResume)
        #expect(brain.lastBody?.contains("You were cut off") == true)
        #expect(brain.lastBody?.contains("Ship the login fix") == true)
        let after = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(after.ending == .done && after.turns.map(\.turn) == [2, 3])
        #expect(after.entries.map(\.kind) == ["user", "say", "event", "say"])
        // The same run, not a new one.
        #expect(brain.record?.id == header.id && host.runs.isEmpty)
    }

    @Test @MainActor func aFinishedRunComesBackAsItsLogOnly() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = header()
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(.init(at: header.started, turn: 1, kind: "say", text: "All done."))
        journal.end(.done)
        let host = FakeOrchestratorHost()
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.restore(try #require(OrchestratorJournal.load(header.id, in: folder)))
        #expect(brain.ending == .done && !brain.canResume && brain.log.count == 1)
        brain.resume()
        #expect(!brain.running)
    }

    @Test @MainActor func outOfTurnsItSaysSoInsteadOfCarryingOn() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = header()
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(.init(turn: OrchestratorTeams.turns, started: header.started, seconds: 1))
        let host = FakeOrchestratorHost()
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.restore(try #require(OrchestratorJournal.load(header.id, in: folder)))
        brain.resume()
        #expect(!brain.running && brain.log.last?.text.contains("used its") == true)
        #expect(OrchestratorResume.title(ending: .interrupted, turn: 4) == "Cut short at turn 4")
        #expect(OrchestratorResume.title(ending: .stopped, turn: 0) == "Stopped")
        #expect(OrchestratorResume.note(turn: 12, limit: 12).contains("used its 12 turns"))
    }

    @Test func theProjectsRecordKeepsItsRun() {
        let id = UUID()
        var record = ClassicOrchestratorRecord(goal: "g", run: id.uuidString)
        #expect(record.checked.run == id.uuidString)
        record.run = "../../etc/passwd"
        #expect(record.checked.run == nil)
        #expect(!ClassicOrchestratorRecord(run: id.uuidString).isEmpty)
    }

    // MARK: Turn by turn

    @Test func aRunIsLaidOutTurnByTurn() {
        var run = OrchestratorRun(header: header())
        let start = run.header.started
        run.entries = [
            .init(at: start, turn: 0, kind: "user", text: "Ship the login fix"),
            .init(at: start.addingTimeInterval(4), turn: 1, kind: "say", text: "One fixes, one tests."),
            .init(at: start.addingTimeInterval(4), turn: 1, kind: "action", text: "Sent Ada: fix the token check"),
            .init(at: start.addingTimeInterval(4), turn: 1, kind: "action", text: "Started Codex · Tester"),
            .init(at: start.addingTimeInterval(90), turn: 1, kind: "event", text: "Ada finished"),
            .init(at: start.addingTimeInterval(95), turn: 2, kind: "error", text: "Codex didn't answer"),
        ]
        run.turns = [.init(turn: 1, started: start, seconds: 4, dollars: 0.021), .init(turn: 2, started: start.addingTimeInterval(91), seconds: 62)]
        let rows = OrchestratorTimeline.rows(run)
        #expect(rows.map(\.turn) == [0, 1, 2])
        #expect(rows[0].asked == ["Ship the login fix"] && rows[0].cost == nil)
        #expect(rows[1].said == ["One fixes, one tests."] && rows[1].did.count == 2 && rows[1].heard == ["Ada finished"])
        #expect(rows[1].cost == "4s · $0.02")
        #expect(rows[2].problems == ["Codex didn't answer"] && rows[2].cost == "1m 02s")
        #expect(OrchestratorTimeline.summary(run) == "2 turns · 1m 06s thinking · $0.02+")
        #expect(OrchestratorTimeline.outcome(run) == "Cut short")
        run.ending = .done
        #expect(OrchestratorTimeline.outcome(run) == "Done")
        // A turn with a record and no log lines still has its row.
        run.turns.append(.init(turn: 5, started: start, seconds: 1))
        #expect(OrchestratorTimeline.rows(run).last?.turn == 5)
        #expect(OrchestratorTimeline.summary(OrchestratorRun(header: header())) == "0 turns")
    }

    @Test func entryKindsGoToTheirNamesAndBack() {
        for kind in [OrchestratorBrain.Entry.Kind.user, .say, .action, .event, .error] {
            #expect(OrchestratorBrain.kind(named: OrchestratorBrain.name(of: kind)) == kind)
        }
        #expect(OrchestratorBrain.kind(named: "shell") == nil)
    }
}

