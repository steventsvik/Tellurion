import Foundation
import Testing
@testable import Ghostty

/// Which changes in an agent's status its orchestrators hear about, and how a burst of them
/// becomes one update.
struct OrchestratorRelayTests {
    @Test func aTurnThatEndedIsNews() {
        #expect(OrchestratorRelay.reports(from: .working, to: .done))
        #expect(OrchestratorRelay.reports(from: .working, to: .ready))
        #expect(OrchestratorRelay.reports(from: .needsPermission, to: .done))
        #expect(OrchestratorRelay.reports(from: .needsPermission, to: .ready))
    }

    @Test func sittingReadyWithoutHavingWorkedIsNot() {
        #expect(!OrchestratorRelay.reports(from: nil, to: .ready))
        #expect(!OrchestratorRelay.reports(from: nil, to: .done))
        #expect(!OrchestratorRelay.reports(from: .done, to: .ready))
        #expect(!OrchestratorRelay.reports(from: .needsInput, to: .ready))
        #expect(!OrchestratorRelay.reports(from: .failed, to: .done))
    }

    @Test func questionsPermissionPromptsAndErrorsAreNewsFromAnywhere() {
        for before: VerticalTabAgentActivity? in [nil, .ready, .working, .done] {
            #expect(OrchestratorRelay.reports(from: before, to: .needsInput))
            #expect(OrchestratorRelay.reports(from: before, to: .needsPermission))
            #expect(OrchestratorRelay.reports(from: before, to: .failed))
        }
    }

    @Test func startingWorkAndStayingPutAreNot() {
        #expect(!OrchestratorRelay.reports(from: .ready, to: .working))
        #expect(!OrchestratorRelay.reports(from: .needsPermission, to: .working))
        #expect(!OrchestratorRelay.reports(from: .done, to: .done))
        #expect(!OrchestratorRelay.reports(from: .needsPermission, to: .needsPermission))
        #expect(!OrchestratorRelay.reports(from: .failed, to: .failed))
    }

    @Test func aBurstKeepsTheLatestPerPaneInTheOrderTheyHappened() {
        let a = UUID(), b = UUID(), c = UUID()
        let events: [OrchestratorRelay.Event] = [
            .init(pane: a, activity: .needsPermission, detail: "Bash"),
            .init(pane: b, activity: .done, detail: nil),
            .init(pane: a, activity: .done, detail: nil),
            .init(pane: c, activity: .failed, detail: nil),
            .init(pane: b, activity: .needsInput, detail: "Which?"),
        ]
        #expect(OrchestratorRelay.latest(events) == [
            .init(pane: a, activity: .done, detail: nil),
            .init(pane: c, activity: .failed, detail: nil),
            .init(pane: b, activity: .needsInput, detail: "Which?"),
        ])
        #expect(OrchestratorRelay.latest([]).isEmpty)
    }

    @Test func theRelayRemembersEachPanesStatus() {
        let relay = OrchestratorRelay()
        let pane = UUID()
        func info(_ activity: VerticalTabAgentActivity, detail: String? = nil) -> VerticalTabAgentInfo {
            VerticalTabAgentInfo(kind: .claude, activity: activity, task: nil, detail: detail, unseen: false)
        }
        #expect(relay.note(pane, info: info(.ready)) == nil)
        #expect(relay.note(pane, info: info(.working)) == nil)
        #expect(relay.note(pane, info: info(.needsPermission, detail: "Bash: ls")) == .init(pane: pane, activity: .needsPermission, detail: "Bash: ls"))
        #expect(relay.note(pane, info: info(.working)) == nil)
        #expect(relay.note(pane, info: info(.done)) == .init(pane: pane, activity: .done, detail: nil))
        // The same status again says nothing new.
        #expect(relay.note(pane, info: info(.done)) == nil)
        // The agent quit: nothing to report, and the next one starts from nothing.
        #expect(relay.note(pane, info: nil) == nil)
        #expect(relay.last[pane] == nil)
        #expect(relay.note(pane, info: info(.done)) == nil)
    }

    @Test func eventsGatherPerOrchestratorUntilTheyAreSent() {
        let relay = OrchestratorRelay()
        let first = UUID(), second = UUID(), pane = UUID()
        relay.schedule(.init(pane: pane, activity: .done, detail: nil), for: first) { _ in }
        relay.schedule(.init(pane: pane, activity: .needsInput, detail: nil), for: first) { _ in }
        relay.schedule(.init(pane: pane, activity: .done, detail: nil), for: second) { _ in }
        #expect(relay.pending[first]?.count == 2)
        #expect(relay.pending[second]?.count == 1)
        #expect(relay.flush[first] != nil)
        relay.forget(orchestrator: first)
        #expect(relay.pending[first] == nil)
        #expect(relay.flush[first] == nil)
        #expect(relay.pending[second]?.count == 1)
        relay.forget(orchestrator: second)
    }

    // MARK: A check that fails late

    @Test func aLateCheckOnlyCountsForAPaneNothingElseHappenedTo() {
        let ada = UUID(), bo = UUID()
        let late = OrchestratorRelay.Event(pane: ada, activity: .done, detail: nil, lateCheck: true)
        // Alone, it's the news.
        #expect(OrchestratorRelay.latest([late]) == [late])
        // With the turn's own report in the same batch, that report says it.
        let done = OrchestratorRelay.Event(pane: ada, activity: .done, detail: nil)
        #expect(OrchestratorRelay.latest([done, late]) == [done])
        #expect(OrchestratorRelay.latest([late, done]) == [done])
        // Another pane's news doesn't hide it.
        let other = OrchestratorRelay.Event(pane: bo, activity: .needsInput, detail: nil)
        #expect(OrchestratorRelay.latest([other, late]) == [other, late])
    }

    @Test func aFailedCheckIsPassedOnOnceAndOnlyForTheAgentWhoseTurnItWas() {
        let relay = OrchestratorRelay()
        let ada = UUID(), bo = UUID()
        let finished = Date(timeIntervalSince1970: 1_800_000_000)
        // Still running, passed, or run by hand: nothing to pass on.
        #expect(ClassicOrchestrators.lateCheck(pane: ada, state: .running, finished: nil, setOffBy: ada, relay: relay) == nil)
        #expect(ClassicOrchestrators.lateCheck(pane: ada, state: .passed, finished: finished, setOffBy: ada, relay: relay) == nil)
        #expect(ClassicOrchestrators.lateCheck(pane: ada, state: .failed, finished: finished, setOffBy: nil, relay: relay) == nil)
        // Bo shares the project, and so the result, but it was Ada's turn that broke it.
        #expect(ClassicOrchestrators.lateCheck(pane: bo, state: .failed, finished: finished, setOffBy: ada, relay: relay) == nil)
        let event = ClassicOrchestrators.lateCheck(pane: ada, state: .failed, finished: finished, setOffBy: ada, relay: relay)
        #expect(event == .init(pane: ada, activity: .done, detail: nil, lateCheck: true))
        // The result is announced more than once; it's passed on once.
        #expect(ClassicOrchestrators.lateCheck(pane: ada, state: .failed, finished: finished, setOffBy: ada, relay: relay) == nil)
        // The next failure is news again, and so is one after the pane was forgotten.
        #expect(ClassicOrchestrators.lateCheck(pane: ada, state: .failed, finished: finished.addingTimeInterval(60), setOffBy: ada, relay: relay) != nil)
        relay.forget(pane: ada)
        #expect(ClassicOrchestrators.lateCheck(pane: ada, state: .failed, finished: finished.addingTimeInterval(60), setOffBy: ada, relay: relay) != nil)
    }

    @Test func aLateCheckReachesTheBrainUnlessTheAgentIsAlreadyOnIt() {
        let host = FakeOrchestratorHost()
        let ada = host.wire("Ada", kind: .claude, activity: .done)
        let bo = host.wire("Bo", kind: .codex, activity: .working)
        let cy = host.wire("Cy", kind: .claude, activity: .done)
        host.checks[ada] = "2 tests failed"
        host.checks[bo] = "2 tests failed"
        host.answers[ada] = "All done."
        let updates = host.orchestratorUpdates(host.id, events: [ada, bo, cy].map {
            OrchestratorRelay.Event(pane: $0, activity: .done, detail: nil, lateCheck: true)
        })
        // Bo is back at work, and Cy's check doesn't stand as failed any more.
        #expect(updates.map(\.tile) == [ada])
        #expect(updates[0].lateCheck && updates[0].failedCheck == "2 tests failed" && updates[0].answer == nil)
        let line = OrchestratorBrain.line(for: updates[0], handle: "A1")
        #expect(line == "- A1 Ada: the project check for the turn it finished earlier has now failed: 2 tests failed")
    }

    @Test @MainActor func theLogSaysWhoseCheckFailed() {
        let host = FakeOrchestratorHost()
        let ada = host.wire("Ada", kind: .claude, activity: .done)
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.agentsChanged([.init(tile: ada, name: "Ada", activity: .done, detail: nil, answer: nil, failedCheck: "lint failed", lateCheck: true)])
        #expect(brain.log.map(\.text) == ["Ada's project check failed"])
    }
}
