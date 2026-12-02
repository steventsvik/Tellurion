import Foundation
import Testing
@testable import Ghostty

/// A tool window comes back where it was left, by the kind of window it is.
struct ToolWindowPlaceTests {
    @Test func aWindowThereIsOneOfKeepsItsOwnPlace() {
        #expect(AgentToolWindows.frameName(for: "checks") == "TellurionTool-checks")
        #expect(AgentToolWindows.frameName(for: "mission-control") == "TellurionTool-mission-control")
        #expect(AgentToolWindows.frameName(for: "race-setup") == "TellurionTool-race-setup")
    }

    @Test func windowsPerProjectOrRunShareOnePlace() {
        // No entry per folder or per race: the kind is what's remembered.
        #expect(AgentToolWindows.frameName(for: "orchestrator-/Users/someone/work/app") == "TellurionTool-orchestrator")
        #expect(AgentToolWindows.frameName(for: "orchestrator-/tmp/x") == AgentToolWindows.frameName(for: "orchestrator-/tmp/y"))
        #expect(AgentToolWindows.frameName(for: "race-3F2504E0-4F89-11D3-9A0C-0305E82C3301") == "TellurionTool-race")
    }
}
