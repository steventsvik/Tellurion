import Foundation
import Testing

@testable import Ghostty

struct OrchestratorPageTests {
    @Test func aProjectWithoutAnOrchestratorSaysSo() {
        #expect(OrchestratorProject.line(nil) == "No orchestrator yet")
        #expect(!OrchestratorProject.needsYou(nil))
    }

    @Test func anIdleOrchestratorSaysWhatItsAgentsAreAt() {
        var status = OrchestratorStatus()
        #expect(OrchestratorProject.line(status) == "No agents wired")
        status.wired = 3
        status.working = 2
        status.needPermission = ["Claude Code 2"]
        #expect(OrchestratorProject.line(status) == "1 needs you · 2 working")
        #expect(OrchestratorProject.needsYou(status))
        status.needPermission = ["a", "b"]
        status.working = 0
        #expect(OrchestratorProject.line(status) == "2 need you")
    }

    @Test func aRunningOrchestratorSpeaksForItself() {
        var status = OrchestratorStatus()
        status.wired = 2
        status.working = 1
        status.running = true
        #expect(OrchestratorProject.line(status) == status.line)
    }

    @Test func whatItMayStartIsSaidInWords() {
        let installed = [(name: "Claude Code", binary: "claude"), (name: "Codex", binary: "codex")]
        #expect(OrchestratorMap.mayStart(installed: installed, controls: nil) == "Any installed agent, or a terminal, by itself")
        var controls = OrchestratorControls()
        #expect(OrchestratorMap.mayStart(installed: installed, controls: controls) == "Any installed agent, or a terminal, by itself")
        controls.starts = ["codex", OrchestratorControls.shell]
        #expect(OrchestratorMap.mayStart(installed: installed, controls: controls) == "Codex, a terminal, by itself")
        controls.starts = []
        #expect(OrchestratorMap.mayStart(installed: installed, controls: controls) == "Nothing by itself: it only uses the agents below")
    }

    @Test func anAgentNamedAfterItsKindDoesNotSayItTwice() {
        let agent = OrchestratorMapAgent(id: UUID(), name: "Claude Code 2", kind: .claude, role: nil, activity: .needsPermission,
                                         task: nil, now: nil, since: nil)
        #expect(agent.detail == "No role")
        #expect(agent.needsYou)
        let named = OrchestratorMapAgent(id: UUID(), name: "api", kind: .claude, role: "Reviewer", activity: .working,
                                         task: nil, now: nil, since: nil)
        #expect(named.detail == "Claude Code · Reviewer")
        #expect(!named.needsYou)
    }
}
