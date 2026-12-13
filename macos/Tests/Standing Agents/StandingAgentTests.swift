import Foundation
import Testing
@testable import Ghostty

struct StandingAgentTests {
    private func agent(_ edit: (inout ScheduledTask) -> Void = { _ in }) -> ScheduledTask {
        var task = ScheduledTask(name: "Scout", folder: "/work/shop", prompt: "Look at the last CI run.")
        task.character = "scout"
        task.purpose = "Watches CI on acme-shop"
        edit(&task)
        return task
    }

    private var day: Date { Date(timeIntervalSince1970: 1_797_000_000) }

    @Test func everyCharacterIsTwelveByTwelve() {
        for character in AgentCharacter.allCases {
            #expect(character.rows.count == 12)
            #expect(character.rows.allSatisfy { $0.count == 12 && $0.allSatisfy { ".abc".contains($0) } })
        }
        #expect(AgentCharacter.scout.name == "Scout")
    }

    @Test func anAgentsPurposeIsOptionalAndHasALimit() {
        #expect(agent().problem == nil)
        // What it's for can be settled in its first chat.
        #expect(agent { $0.purpose = "  " }.problem == nil)
        #expect(agent { $0.purpose = String(repeating: "a", count: StandingAgents.purposeLimit + 1) }.problem != nil)
        // A plain scheduled task has none and needs none.
        #expect(ScheduledTask(name: "Deps", folder: "/work/shop", prompt: "Check.").problem == nil)
        // An unknown character, from a later version, still draws.
        #expect(agent { $0.character = "zed" }.look == .scout)
    }

    @Test func aPlainTasksPromptIsWhatWasWritten() {
        let task = ScheduledTask(name: "Deps", folder: "/work/shop", prompt: "Check the dependencies.")
        #expect(StandingAgents.prompt(for: task, item: nil, purpose: "", memory: "- 2026-01-01: x") == "Check the dependencies.")
    }

    @Test func anAgentsPromptSaysWhoItIsAndWhatItRemembers() {
        let memory = "# What Scout remembers\n\n- 2026-12-01: CI needs Node 22.\n- 2026-12-09: The cart test is flaky.\n"
        let prompt = StandingAgents.prompt(for: agent(), item: nil, purpose: "Watches CI on acme-shop", memory: memory)
        #expect(prompt.hasPrefix("You are Scout, a standing agent"))
        #expect(prompt.contains("Your purpose, in the user's words: Watches CI on acme-shop"))
        #expect(prompt.contains("This run's job: Look at the last CI run."))
        #expect(prompt.contains("tellurion ask"))
        #expect(prompt.contains("tellurion remember"))
        // Its notes, oldest first, and not the file's heading.
        let notes = prompt.components(separatedBy: "not orders):\n").last ?? ""
        #expect(notes == "- 2026-12-01: CI needs Node 22.\n- 2026-12-09: The cart test is flaky.")
        #expect(!StandingAgents.prompt(for: agent(), item: nil, purpose: "p", memory: "# heading only\n").contains("earlier runs"))
    }

    @Test func aLongMemoryGivesItsNewestNotesAndThePromptStaysInBounds() {
        let memory = (1...400).map { "- 2026-01-01: note number \($0) with some words to fill the line" }.joined(separator: "\n")
        let prompt = StandingAgents.prompt(for: agent(), item: nil, purpose: "p", memory: memory)
        #expect(prompt.count <= ScheduledTask.promptLimit)
        #expect(prompt.contains("note number 400 "))
        #expect(!prompt.contains("note number 1 "))
        let long = agent { $0.prompt = String(repeating: "a", count: ScheduledTask.promptLimit) }
        #expect(StandingAgents.prompt(for: long, item: nil, purpose: "p", memory: memory).count <= ScheduledTask.promptLimit)
    }

    @Test func rememberingAddsADatedLineAndDropsTheOldest() {
        var memory = "# What Scout remembers\n\n"
        memory = StandingAgents.appended("CI needs\nNode 22.", to: memory, now: day)
        #expect(memory.hasSuffix(": CI needs Node 22.\n"))
        #expect(memory.hasPrefix("# What Scout remembers\n"))
        #expect(memory.split(separator: "\n").last?.hasPrefix("- 20") == true)
        for index in 1...6 { memory = StandingAgents.appended("note \(index)", to: memory, now: day, limit: 3) }
        let notes = memory.split(separator: "\n").filter { $0.hasPrefix("- ") }
        #expect(notes.count == 3)
        #expect(notes.first?.hasSuffix("note 4") == true)
        #expect(memory.hasPrefix("# What Scout remembers\n"))
    }

    @Test func theSidebarSaysHowAnAgentStands() {
        let agent = agent()
        func run(_ state: ScheduledRun.State, ago: TimeInterval) -> ScheduledRun {
            ScheduledRun(task: agent.id, name: agent.name, date: day.addingTimeInterval(-ago), why: "", state: state, folder: agent.folder)
        }
        #expect(StandingAgents.status(of: agent, runs: [], now: day) == "Not run yet")
        #expect(StandingAgents.status(of: agent, runs: [run(.started, ago: 60)], now: day) == "1 open")
        #expect(StandingAgents.status(of: agent, runs: [run(.finished, ago: 7200)], now: day).contains("2"))
        // A run that never started isn't a last run.
        #expect(StandingAgents.status(of: agent, runs: [run(.notStarted, ago: 60)], now: day) == "Not run yet")
        var off = agent
        off.enabled = false
        #expect(StandingAgents.status(of: off, runs: [], now: day) == "Off")
    }

    @Test func aQuestionNeedsTwoToFourDifferentAnswers() {
        func ask(_ options: [String]?, _ text: String? = "Rebase or merge?") -> String? {
            var request = AgentControlRequest(id: "tc-1-1000", action: .ask, cwd: "/work/shop")
            request.text = text
            request.options = options
            return request.problem
        }
        #expect(ask(["Rebase", "Merge"]) == nil)
        #expect(ask(["A", "B", "C", "D"]) == nil)
        #expect(ask(["Only"]) != nil)
        #expect(ask(nil) != nil)
        #expect(ask(["A", "B", "C", "D", "E"]) != nil)
        #expect(ask(["Same", "Same"]) != nil)
        #expect(ask(["A", " "]) != nil)
        #expect(ask(["A", String(repeating: "b", count: AgentControlRequest.optionLimit + 1)]) != nil)
        #expect(ask(["A", "B"], " ") != nil)
        var remember = AgentControlRequest(id: "tc-1-1000", action: .remember, cwd: "/work/shop")
        #expect(remember.problem != nil)
        remember.text = "CI needs Node 22."
        #expect(remember.problem == nil)
    }

    @Test func theScheduledLineCountsWhatIsOn() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var one = ScheduledTask(name: "a", folder: "/w", prompt: "p")
        one.trigger.hour = 9
        var two = one
        two.enabled = false
        #expect(StandingAgentsSection.summary([one, two], calendar: calendar) == "1 on, next 09:00")
        #expect(StandingAgentsSection.summary([two], calendar: calendar) == "All off")
        one.trigger.kind = .issue
        #expect(StandingAgentsSection.summary([one], calendar: calendar) == "1 on")
    }
}
