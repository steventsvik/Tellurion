import Foundation
import Testing

@testable import Ghostty

struct AgentFirstTests {
    private func agent(prompt: String = "", folder: String = "", purpose: String = "") -> ScheduledTask {
        var task = ScheduledTask(name: "Scout", folder: folder, prompt: prompt)
        task.character = AgentCharacter.scout.rawValue
        task.purpose = purpose
        return task
    }

    @Test func anAgentNeedsOnlyAName() {
        let made = agent()
        #expect(made.problem == nil)
        #expect(!made.hasAutomation)
        #expect(made.workFolder == StandingAgents.folder(for: made).path)
        #expect(made.project == "Scout")
        var nameless = made
        nameless.name = " "
        #expect(nameless.problem == "Give it a name.")
        // A plain task is still nothing without something to do and somewhere to do it.
        #expect(ScheduledTask(name: "Check", folder: "/tmp/a", prompt: "").problem == "Write what the agent should do.")
        #expect(ScheduledTask(name: "Check", folder: "", prompt: "go").problem == "Choose the project's folder.")
    }

    @Test func anAutomationNeedsAProject() {
        #expect(agent(prompt: "Check CI").problem == "Choose the project its automation works in.")
        let working = agent(prompt: "Check CI", folder: "/tmp/acme-shop")
        #expect(working.problem == nil && working.hasAutomation)
        #expect(working.workFolder == "/tmp/acme-shop" && working.project == "acme-shop")
    }

    @Test func anAgentWithNothingToRunNeverRuns() {
        var idle = agent()
        idle.enabled = true
        idle.trigger.kind = .every
        idle.trigger.hours = 1
        idle.anchor = Date(timeIntervalSince1970: 0)
        let later = Date(timeIntervalSince1970: 2 * 3600)
        #expect(idle.clock(now: later) == .wait)
        #expect(idle.nextRun() == nil)
        #expect(StandingAgents.status(of: idle, runs: []).isEmpty)
        idle.prompt = "Check CI"
        #expect(idle.clock(now: later) == .run)
    }

    @Test func theFirstChatSettlesWhatItIsFor() {
        let first = StandingAgents.chatPrompt(for: agent(), purpose: "", memory: "")
        #expect(first.contains("This is your first chat"))
        #expect(first.contains("purpose.md"))
        #expect(first.contains("This folder is your own"))
        let later = StandingAgents.chatPrompt(for: agent(), purpose: "Watches CI.", memory: "")
        #expect(!later.contains("first chat") && later.contains("Watches CI."))
        // One with a project isn't told its folder is its own.
        #expect(!StandingAgents.chatPrompt(for: agent(folder: "/tmp/a"), purpose: "x", memory: "").contains("This folder is your own"))
    }

    @Test func everyTemplateMakesAnAgentThatCanBeSaved() {
        #expect(Set(AgentTemplate.allCases.map(\.title)).count == AgentTemplate.allCases.count)
        for template in AgentTemplate.allCases {
            let made = agent(purpose: template.purpose)
            #expect(made.problem == nil, "\(template.title)")
            #expect(template.purpose.count <= StandingAgents.purposeLimit, "\(template.title)")
            // What it proposes to come back to is something an agent may ask for.
            if let when = template.when {
                #expect(AutomationProposal.problem(prompt: template.first, when: when) == nil, "\(template.title)")
                #expect(template.comesWith.hasPrefix("A proposal"), "\(template.title)")
                #expect(template.opening.contains(when))
            } else {
                #expect(template.comesWith.hasPrefix("No schedule"))
            }
            #expect(template.opening.hasPrefix(template.first))
            // It has a purpose, so its first chat doesn't ask what it's for.
            #expect(!StandingAgents.chatPrompt(for: made, purpose: template.purpose, memory: "").contains("first chat"))
        }
    }

    @Test func itemsPutWhatNeedsYouFirst() {
        let task = UUID()
        func run(_ why: String, _ state: ScheduledRun.State, note: String = "") -> ScheduledRun {
            ScheduledRun(task: task, name: "Scout", date: Date(), why: why, state: state, folder: "/tmp/a", note: note)
        }
        let waiting = UUID(), busy = UUID(), finished = UUID()
        let items = AgentItem.items(
            chat: .some(.working),
            workers: [.init(id: busy, title: "Add coupons", activity: .working), .init(id: waiting, title: "Fix the test", activity: .needsPermission),
                      .init(id: finished, title: "Bump deps", activity: .done)],
            runs: [run("09:00", .started), run("Run now", .finished), run("Issue #4", .failed, note: "Tests failed"), run("x", .notStarted)],
            suggestions: [.init(date: Date(), text: "Update the lockfile", why: "It is a month old")])
        #expect(items.map(\.state) == [.needsYou, .inProgress, .inProgress, .inProgress, .planned, .closed, .closed, .closed])
        #expect(items.map(\.title) == ["Fix the test", "Your chat with it", "Add coupons", "09:00", "Update the lockfile", "Bump deps", "Run now", "Issue #4"])
        #expect(items.last?.detail == "Tests failed")
        #expect(Set(items.map(\.id)).count == items.count)
        // No chat, or one that is only open, is not an item; nothing at all gives nothing.
        #expect(AgentItem.items(chat: nil, workers: [], runs: [], suggestions: []).isEmpty)
        #expect(AgentItem.items(chat: .some(.ready), workers: [], runs: [], suggestions: []).isEmpty)
        #expect(AgentItem.items(chat: .some(.needsInput), workers: [], runs: [], suggestions: []).first?.state == .needsYou)
        // Only the newest few closed runs are kept.
        let many = (0..<9).map { run("r\($0)", .finished) }
        #expect(AgentItem.items(chat: nil, workers: [], runs: many, suggestions: []).count == AgentItem.mostClosed)
    }

    @Test func aWorkerIsCalledByWhatItWasAskedToDo() {
        #expect(StandingAgents.workerTitle("  Fix the flaky cart test \nand report back", agent: "claude") == "Fix the flaky cart test")
        #expect(StandingAgents.workerTitle(String(repeating: "word ", count: 30), agent: "claude").count == 60)
        #expect(StandingAgents.workerTitle(String(repeating: "word ", count: 30), agent: "claude").hasSuffix("…"))
        // Nothing asked: the agent it runs on.
        #expect(StandingAgents.workerTitle(nil, agent: "codex") == StartableAgent.named("codex")?.title)
        #expect(StandingAgents.workerTitle(" \n", agent: "nobody") == "Session")
        #expect(StandingAgents.workerStatus(.needsPermission).needsYou && StandingAgents.workerStatus(.needsInput).text == "Needs you")
        #expect(StandingAgents.workerStatus(.working).text == "Working" && StandingAgents.workerStatus(.done).text == "Done")
        #expect(StandingAgents.workerStatus(nil).text == "Open" && !StandingAgents.workerStatus(.failed).needsYou)
    }

    @Test func whatAnAgentWroteAboutItselfIsNotWiped() throws {
        let made = agent()
        defer { try? FileManager.default.removeItem(at: StandingAgents.folder(for: made)) }
        StandingAgents.prepare(made)
        try "I watch CI.\n".write(to: StandingAgents.purposeFile(for: made), atomically: true, encoding: .utf8)
        StandingAgents.prepare(made)
        #expect(StandingAgents.purpose(of: made) == "I watch CI.")
        // What you write in its settings still wins.
        var told = made
        told.purpose = "Triage issues."
        StandingAgents.prepare(told)
        #expect(StandingAgents.purpose(of: told) == "Triage issues.")
    }
}
