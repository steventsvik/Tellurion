import Foundation
import Testing
@testable import Ghostty

/// The lead agent's plan: made on a turn of its own, yours to change, and carried out only
/// once you've approved it.
struct OrchestratorPlanTests {
    typealias Step = OrchestratorPlan.Step

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor private func settle(_ brain: OrchestratorBrain) async {
        for _ in 0..<100 where brain.busy { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    /// A host in tabs whose orchestrator shows its plan first, with one agent wired.
    private func reviewing() -> (FakeOrchestratorHost, UUID) {
        let host = FakeOrchestratorHost()
        host.team.controls = OrchestratorControls(reviewsPlan: true)
        let ada = host.wire("Ada", kind: .claude)
        return (host, ada)
    }

    private let planned = OrchestratorReply(say: "Two steps.", actions: [], done: false, plan: [
        OrchestratorPlanItem(agent: "A1", task: "Fix the token check"),
        OrchestratorPlanItem(agent: "codex", task: "Write tests for it"),
    ])

    // MARK: The steps

    @Test func stepsAreCutToSize() {
        let long = String(repeating: "x", count: 5000)
        let steps = OrchestratorPlan.checked([
            Step(who: "  Ada\nthe fixer ", task: "  Fix it  "),
            Step(who: "Bo", task: "   "),
            Step(who: long, task: long),
        ])
        #expect(steps.count == 2)
        #expect(steps[0].who == "Ada the fixer" && steps[0].task == "Fix it")
        #expect(steps[1].who.count <= OrchestratorPlan.longestWho + 1 && steps[1].task.count <= OrchestratorPlan.longestTask + 1)
        let many = (0..<60).map { Step(who: "A", task: "Step \($0)") }
        #expect(OrchestratorPlan.checked(many).count == OrchestratorPlan.mostSteps)
    }

    @Test func aPlanReadsByNameNotByHandle() {
        let steps = OrchestratorPlan.steps(from: planned) { $0.uppercased() == "A1" ? "Ada" : nil }
        #expect(steps.map(\.who) == ["Ada", "codex"])
        #expect(OrchestratorPlan.text(steps) == "1. Ada: Fix the token check\n2. codex: Write tests for it")
        #expect(OrchestratorPlan.reminder(steps).hasSuffix(OrchestratorPlan.text(steps)))
        #expect(OrchestratorPlan.count(steps) == "2 steps" && OrchestratorPlan.count([steps[0]]) == "1 step")
    }

    @Test func aLeadAgentThatActedInsteadHasItsActionsTurnedIntoThePlan() {
        let reply = OrchestratorReply(say: "", actions: [
            OrchestratorAction(type: "send", agent: "A1", text: "Fix the login bug"),
            OrchestratorAction(type: "spawn", agent: "codex", role: "tester", task: "Test it"),
            OrchestratorAction(type: "broadcast", text: "Stop touching main"),
            OrchestratorAction(type: "wait"),
        ], done: false)
        let steps = OrchestratorPlan.steps(from: reply) { _ in "Ada" }
        #expect(steps.map(\.who) == ["Ada", "A new codex as tester", "Everyone"])
        #expect(steps.map(\.task) == ["Fix the login bug", "Test it", "Stop touching main"])
        // Nothing planned and nothing asked: no plan.
        #expect(OrchestratorPlan.steps(from: OrchestratorReply(say: "Done.", actions: [], done: true)) { _ in nil }.isEmpty)
    }

    @Test func theChoiceIsKeptWithTheControls() {
        var controls = OrchestratorControls()
        #expect(controls.isEmpty)
        controls.reviewsPlan = true
        #expect(!controls.isEmpty && controls.checked.reviewsPlan == true)
        controls.reviewsPlan = false
        #expect(controls.isEmpty && controls.checked.reviewsPlan == nil)
    }

    @Test func aWaitingPlanIsWhatTheStatusSays() {
        var status = OrchestratorStatus(running: true, turn: 1)
        status.reviewing = true
        #expect(status.tone == .needsYou && status.line == "Waiting on you: look over its plan")
    }

    // MARK: In a run's file

    @Test func aPlanIsKeptAsProposedAndThenAsApproved() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = OrchestratorRun.Header(id: UUID(), goal: "Ship it", project: "/work/app", engine: "claude", model: nil, started: Date())
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(OrchestratorPlan.Record(steps: [Step(who: "Ada", task: "Fix it"), Step(who: "Bo", task: "")], approved: false))
        var run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.plan == nil && run.proposed?.map(\.task) == ["Fix it"])
        journal.add(OrchestratorPlan.Record(steps: [Step(who: "Ada", task: "Fix it properly")], approved: true))
        run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.proposed == nil && run.plan?.map(\.task) == ["Fix it properly"])
        // An approval with nothing in it approves nothing.
        journal.add(OrchestratorPlan.Record(steps: [], approved: true))
        run = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(run.plan?.count == 1)
    }

    // MARK: In the brain

    @Test @MainActor func nothingIsDoneUntilThePlanIsApproved() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (host, ada) = reviewing()
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.canned = [planned, OrchestratorReply(say: "On it.", actions: [OrchestratorAction(type: "send", agent: "A1", text: "Fix the token check first")], done: false)]
        brain.command("Ship the login fix")
        await settle(brain)
        #expect(brain.lastBody?.contains("don't act") == true)
        let proposed = try #require(brain.proposed)
        #expect(proposed.map(\.who) == ["Ada", "codex"] && brain.plan == nil)
        #expect(brain.running && !brain.canResume && host.delivered.isEmpty && host.spawned.isEmpty)
        #expect(brain.log.last?.text == "It has a plan of 2 steps. Look it over to start.")
        // What happens meanwhile waits with it.
        brain.agentsChanged([.init(tile: ada, name: "Ada", activity: .needsInput, detail: nil, answer: "Which branch?")])
        #expect(brain.turn == 1 && !brain.busy)

        // Yours now: the second step goes, and the first says more.
        var steps = proposed
        steps.removeLast()
        steps[0].task = "Fix the token check, and nothing else"
        brain.approvePlan(steps)
        await settle(brain)
        #expect(brain.proposed == nil && brain.plan?.map(\.task) == ["Fix the token check, and nothing else"])
        #expect(brain.turn == 2 && host.delivered.count == 1)
        let body = try #require(brain.lastBody)
        #expect(body.contains("The plan the user approved") && body.contains("1. Ada: Fix the token check, and nothing else"))
        #expect(body.contains("Which branch?") && !body.contains("don't act"))
        #expect(brain.log.contains { $0.text == "Plan approved with your changes." })
        let id = try #require(brain.record?.id)
        let saved = try #require(OrchestratorJournal.load(id, in: folder))
        #expect(saved.plan?.count == 1 && saved.proposed == nil)
        brain.stop(quietly: true)
    }

    @Test @MainActor func actionsOnAPlanningTurnAreShownNotCarriedOut() async {
        let (host, _) = reviewing()
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.canned = [OrchestratorReply(say: "", actions: [
            OrchestratorAction(type: "send", agent: "A1", text: "Delete the old migrations"),
            OrchestratorAction(type: "spawn", agent: "codex", task: "Review it"),
        ], done: false)]
        brain.command("Clean up")
        await settle(brain)
        #expect(brain.proposed?.map(\.task) == ["Delete the old migrations", "Review it"])
        #expect(host.delivered.isEmpty && host.spawned.isEmpty)
        // An approval with every step emptied is no approval.
        brain.approvePlan([Step(who: "Ada", task: " ")])
        #expect(brain.proposed != nil && brain.log.last?.kind == .error)
        brain.dismissPlan()
        #expect(brain.proposed == nil && !brain.running && brain.ending == .stopped)
        #expect(host.delivered.isEmpty && host.spawned.isEmpty)
    }

    @Test @MainActor func withoutTheChoiceOrOnABoardItActsAtOnce() async {
        let host = FakeOrchestratorHost()
        _ = host.wire("Ada", kind: .claude)
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.canned = [OrchestratorReply(say: "", actions: [OrchestratorAction(type: "send", agent: "A1", text: "Fix it")], done: false)]
        brain.command("Ship it")
        await settle(brain)
        #expect(brain.proposed == nil && host.delivered.count == 1 && brain.lastBody?.contains("don't act") == false)
        brain.stop(quietly: true)

        let (board, _) = reviewing()
        board.place = .board
        let other = OrchestratorBrain(host: board, id: board.id)
        other.canned = [OrchestratorReply(say: "", actions: [OrchestratorAction(type: "send", agent: "A1", text: "Fix it")], done: false)]
        other.command("Ship it")
        await settle(other)
        #expect(other.proposed == nil && board.delivered.count == 1)
        other.stop(quietly: true)
    }

    @Test @MainActor func aPlanThatWaitedThroughAQuitIsStillWaiting() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = OrchestratorRun.Header(id: UUID(), goal: "Ship it", project: "/work/app", engine: "claude", model: nil, started: Date())
        let journal = OrchestratorJournal(header, in: folder)
        journal.add(.init(at: header.started, turn: 0, kind: "user", text: "Ship it"))
        journal.add(.init(turn: 1, started: header.started, seconds: 2))
        journal.add(OrchestratorPlan.Record(steps: [Step(who: "Ada", task: "Fix it")], approved: false))
        let saved = try #require(OrchestratorJournal.load(header.id, in: folder))

        let (host, _) = reviewing()
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.journalFolder = folder
        brain.restore(saved)
        #expect(brain.proposed?.count == 1 && !brain.running && !brain.canResume)
        brain.canned = [OrchestratorReply(say: "Sent.", actions: [OrchestratorAction(type: "send", agent: "A1", text: "Fix it")], done: true)]
        brain.approvePlan(try #require(brain.proposed))
        await settle(brain)
        #expect(brain.plan?.count == 1 && host.delivered.count == 1 && brain.ending == .done)
        #expect(brain.log.contains { $0.text == "Plan approved." })
        let after = try #require(OrchestratorJournal.load(header.id, in: folder))
        #expect(after.plan?.count == 1 && after.ending == .done)

        // One that had been stopped comes back without the question.
        let stopped = OrchestratorJournal(OrchestratorRun.Header(id: UUID(), goal: "Other", project: "/work/app", engine: nil, model: nil, started: Date()), in: folder)
        stopped.add(OrchestratorPlan.Record(steps: [Step(who: "Ada", task: "Fix it")], approved: false))
        stopped.end(.stopped)
        let run = try #require(OrchestratorJournal.load(stopped.id, in: folder))
        let fresh = OrchestratorBrain(host: host, id: host.id)
        fresh.restore(run)
        #expect(fresh.proposed == nil && fresh.canResume)
    }
}
