import Foundation
import Testing
@testable import Ghostty

/// What an orchestrator's wired agents use, read from their sessions turn by turn.
struct OrchestratorMeterTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("meter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// One reply in a Claude Code transcript.
    private func reply(_ id: String, input: Int, output: Int, model: String = "claude-fable-5-2") -> String {
        #"{"type":"assistant","message":{"id":"\#(id)","model":"\#(model)","usage":{"input_tokens":\#(input),"output_tokens":\#(output)}}}"# + "\n"
    }

    private func append(_ text: String, to file: URL) throws {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func measure(_ meter: OrchestratorMeter, _ sources: [OrchestratorMeter.Source]) async -> [OrchestratorMeter.Used] {
        await withCheckedContinuation { continuation in
            meter.measure(sources) { continuation.resume(returning: $0) }
        }
    }

    @Test func aSessionThatWasGoingIsMeasuredFromWhereItStood() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.jsonl")
        try append(reply("m1", input: 500_000, output: 9000), to: file)
        // The run begins after the session did.
        let meter = OrchestratorMeter(since: Date().addingTimeInterval(60))
        let source = OrchestratorMeter.Source(name: "Ada", transcript: file.path, format: .claude)
        #expect(await measure(meter, [source]).isEmpty)
        // Nothing new: nothing used.
        #expect(await measure(meter, [source]).isEmpty)
        try append(reply("m2", input: 1000, output: 100), to: file)
        let used = await measure(meter, [source])
        #expect(used.count == 1 && used[0].name == "Ada" && used[0].tokens == 1100)
        #expect(abs((used[0].dollars ?? 0) - 0.012) < 0.000_001)
        // Read once: the same spend isn't handed back twice.
        #expect(await measure(meter, [source]).isEmpty)
    }

    @Test func aSessionStartedDuringTheRunCountsWhole() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("b.jsonl")
        let meter = OrchestratorMeter(since: Date().addingTimeInterval(-60))
        try append(reply("m1", input: 2000, output: 500), to: file)
        let used = await measure(meter, [.init(name: "Bo", transcript: file.path, format: .claude)])
        #expect(used.map(\.tokens) == [2500])
    }

    @Test func aModelWithNoPriceHasTokensAndNoCost() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("c.jsonl")
        let meter = OrchestratorMeter(since: Date().addingTimeInterval(-60))
        try append(reply("m1", input: 300, output: 40, model: "some-model-nobody-priced"), to: file)
        let used = await measure(meter, [.init(name: "Cy", transcript: file.path, format: .claude)])
        #expect(used.map(\.tokens) == [340] && used.first?.dollars == nil)
        // A session that isn't there, or holds no usage, adds nothing.
        #expect(await measure(meter, [.init(name: "Gone", transcript: folder.appendingPathComponent("no.jsonl").path, format: .claude)]).isEmpty)
        #expect(await measure(meter, []).isEmpty)
    }

    @Test func aReplacedTranscriptAddsNothing() {
        let before = BudgetUsage(tokens: 900, dollars: 0.5)
        #expect(OrchestratorMeter.used("Ada", from: before, to: BudgetUsage(tokens: 100, dollars: 0.1)) == nil)
        #expect(OrchestratorMeter.used("Ada", from: before, to: before) == nil)
        let more = OrchestratorMeter.used("Ada", from: before, to: BudgetUsage(tokens: 1000, dollars: 0.75))
        #expect(more == OrchestratorMeter.Used(name: "Ada", tokens: 100, dollars: 0.25))
    }

    // MARK: In a run

    private func header() -> OrchestratorRun.Header {
        OrchestratorRun.Header(id: UUID(), goal: "Ship it", project: "/work/app", engine: "claude", model: nil, started: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func whatAgentsUsedIsKeptWithTheRunAndDoesNotReopenIt() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = header()
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(.init(turn: 1, started: header.started, seconds: 4, dollars: 0.02))
        journal.add(OrchestratorRun.Spend(turn: 1, name: "Ada", tokens: 1000, dollars: 0.4))
        journal.end(.done)
        // The last reading lands after the run has ended, and is added to the same turn.
        journal.add(OrchestratorRun.Spend(turn: 1, name: "Ada", tokens: 500, dollars: 0.1))
        journal.add(OrchestratorRun.Spend(turn: 1, name: "Bo", tokens: 200, dollars: nil))
        let run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.ending == .done)
        #expect(run.spends.count == 2)
        #expect(run.spends[0].tokens == 1500 && abs((run.spends[0].dollars ?? 0) - 0.5) < 0.000_001)
        #expect(run.agentCostLine == "$0.50+" && run.hasUnpricedSpend)
        #expect(OrchestratorTimeline.summary(run) == "1 turn · 4s thinking · lead $0.02 · agents $0.50+")
        let row = try #require(OrchestratorTimeline.rows(run).first { $0.turn == 1 })
        #expect(row.agentCost == "Ada $0.50 · Bo 200 tokens")
    }

    @Test func spendSomeoneElseWroteIsCutToSize() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = header()
        OrchestratorJournal(header, in: folder).add(.init(turn: 1, started: header.started, seconds: 1))
        OrchestratorJournal.flush()
        let long = String(repeating: "x", count: 500)
        let lines = [
            #"{"spend":{"turn":-4,"name":"\#(long)","tokens":10,"dollars":-3}}"#,
            #"{"spend":{"turn":2,"name":"Zero","tokens":0,"dollars":1}}"#,
            #"{"spend":{"turn":2,"name":"Huge","tokens":5,"dollars":1e300}}"#,
        ]
        try append(lines.joined(separator: "\n") + "\n", to: OrchestratorJournal.file(for: header.id, in: folder))
        let run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.spends.count == 2)
        #expect(run.spends[0].turn == 0 && run.spends[0].name.count <= 81 && run.spends[0].dollars == nil)
        #expect(run.spends[1].name == "Huge" && run.spends[1].dollars == nil)
        #expect(run.agentDollars == nil)
    }

    @Test func tokenCountsReadShort() {
        #expect(OrchestratorTimeline.count(950) == "950")
        #expect(OrchestratorTimeline.count(18_400) == "18k")
        #expect(OrchestratorTimeline.count(2_400_000) == "2.4M")
    }

    @Test @MainActor func aTurnsWorkIsCostedWhenTheNextTurnBegins() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let transcript = folder.appendingPathComponent("session.jsonl")
        try append(reply("old", input: 800_000, output: 20_000), to: transcript)
        let host = FakeOrchestratorHost()
        let pane = host.wire("Ada", kind: .claude)
        host.infos[pane]?.transcriptPath = transcript.path
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.canned = [
            OrchestratorReply(say: "Ada fixes it.", actions: [OrchestratorAction(type: "send", agent: "A1", text: "Fix the login bug")], done: false),
            OrchestratorReply(say: "That's everything.", actions: [], done: true),
        ]
        brain.command("Ship the login fix")
        for _ in 0..<50 where brain.busy || brain.turn < 1 { try? await Task.sleep(nanoseconds: 100_000_000) }
        // Ada does the work turn 1 handed her, then says she's done.
        try append(reply("new", input: 1000, output: 100), to: transcript)
        brain.agentsChanged([.init(tile: pane, name: "Ada", activity: .done, detail: nil, answer: "Fixed.")])
        for _ in 0..<80 where brain.running || brain.busy || brain.record?.spends.isEmpty != false {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(brain.ending == .done)
        // Only what she used since the run began, on the turn that asked for it.
        let spends = try #require(brain.record?.spends)
        #expect(spends.map(\.turn) == [1] && spends.map(\.name) == ["Ada"] && spends.map(\.tokens) == [1100])
        let id = try #require(brain.record?.id)
        let saved = try #require(OrchestratorJournal.load(id, in: folder))
        #expect(saved.spends == spends && saved.ending == .done)
    }
}
