import Foundation
import Testing
@testable import Ghostty

struct AutomationProposalTests {
    @Test func theTimesAnAgentMayAskFor() {
        let weekdays = AutomationProposal.trigger(from: "weekdays 09:00")
        #expect(weekdays?.kind == .daily)
        #expect(weekdays?.hour == 9 && weekdays?.minute == 0)
        #expect(weekdays?.weekdays == [2, 3, 4, 5, 6])
        #expect(weekdays?.summary() == "Weekdays at 09:00")
        #expect(AutomationProposal.trigger(from: "daily 18:30")?.summary() == "Every day at 18:30")
        #expect(AutomationProposal.trigger(from: "every 6")?.summary() == "Every 6 hours")
        // Nothing else: no GitHub triggers, no odd times, nothing extra on the line.
        for when in ["", "daily", "daily 24:00", "daily 9:60", "daily 9", "weekdays 09:00 extra", "every 0", "every 169",
                     "every 6.5", "issue agent", "failedRun main", "hourly 1", "daily -1:00"] {
            #expect(AutomationProposal.trigger(from: when) == nil, "\(when)")
        }
    }

    @Test func aProposalNeedsAPlainPromptAndATime() {
        #expect(AutomationProposal.problem(prompt: "Check the open pull requests.", when: "weekdays 09:00") == nil)
        #expect(AutomationProposal.problem(prompt: "  ", when: "weekdays 09:00") != nil)
        #expect(AutomationProposal.problem(prompt: nil, when: "weekdays 09:00") != nil)
        #expect(AutomationProposal.problem(prompt: "Check CI.", when: nil) != nil)
        #expect(AutomationProposal.problem(prompt: "Check CI.", when: "whenever") != nil)
        #expect(AutomationProposal.problem(prompt: String(repeating: "a", count: ScheduledTask.promptLimit + 1), when: "every 6") != nil)
        #expect(AutomationProposal.problem(prompt: "Check CI.\u{1B}[2J", when: "every 6") != nil)
        #expect(AutomationProposal.problem(prompt: "Line one\nline two", when: "every 6") == nil)
    }

    @Test func theRequestIsCheckedLikeAnyOther() throws {
        let request = try JSONDecoder().decode(AgentControlRequest.self, from: Data("""
            {"id": "tc-1-1", "action": "propose", "cwd": "/tmp/x", "when": "every 6", "prompt": "Look at CI."}
            """.utf8))
        #expect(request.problem == nil)
        var bad = request
        bad.when = "issue agent"
        #expect(bad.problem != nil)
        bad = request
        bad.prompt = ""
        #expect(bad.problem != nil)
    }

    @Test func approvingChangesOnlyWhatWasProposed() throws {
        var agent = ScheduledTask(name: "Muse", folder: "/tmp/acme", prompt: "")
        agent.character = AgentCharacter.scout.rawValue
        agent.enabled = false
        agent.dollars = 2
        agent.worktree = false
        let trigger = try #require(AutomationProposal.trigger(from: "weekdays 09:00"))
        let proposal = AutomationProposal(agent: agent.id, prompt: "Check the open pull requests.", trigger: trigger)
        let applied = proposal.applied(to: agent)
        #expect(applied.prompt == "Check the open pull requests.")
        #expect(applied.trigger == trigger)
        #expect(applied.enabled && applied.hasAutomation)
        #expect(applied.problem == nil)
        // The budget, the project and the rest stay the user's.
        #expect(applied.dollars == 2 && applied.worktree == false && applied.folder == "/tmp/acme" && applied.id == agent.id)
        // No project: it can't be saved as it is, so the form asks for one.
        var homeless = agent
        homeless.folder = ""
        #expect(proposal.applied(to: homeless).problem != nil)
    }
}
