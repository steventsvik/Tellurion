import Foundation
import Testing
@testable import Ghostty

struct NightShiftTests {
    private func shift(_ states: [NightTask.State], atOnce: Int = 2) -> NightShift {
        var shift = NightShift(root: "/work/app")
        shift.tasks = states.enumerated().map { index, state in
            var task = NightTask(text: "Task \(index + 1)")
            task.state = state
            return task
        }
        shift.settings.atOnce = atOnce
        shift.state = .running
        shift.started = Date(timeIntervalSince1970: 1000)
        return shift
    }

    private let now = Date(timeIntervalSince1970: 2000)

    // MARK: The list

    @Test func oneTaskPerLine() {
        let tasks = NightShift.tasks(in: "- Fix the login bug\n* Add a dark mode toggle\n\n3. Write tests for the parser\n   \n")
        #expect(tasks.map(\.text) == ["Fix the login bug", "Add a dark mode toggle", "Write tests for the parser"])
        #expect(tasks.allSatisfy { $0.state == .waiting })
        #expect(NightShift.tasks(in: "  \n\n ").isEmpty)
    }

    @Test func blankLinesKeepALongTaskTogether() {
        let tasks = NightShift.tasks(in: "Fix the login bug.\nIt fails when the email has a plus sign.\n\n2) Add a dark mode toggle\r\n\r\nUpdate the README")
        #expect(tasks.count == 3)
        #expect(tasks.map(\.text)[1...] == ["Add a dark mode toggle", "Update the README"])
        #expect(tasks.first?.text == "Fix the login bug.\nIt fails when the email has a plus sign.")
        #expect(tasks.first?.title == "Fix the login bug.")
        #expect(NightShift.tasks(in: "Fix a\nFix b\nFix c").count == 3)
        #expect(NightTask(text: String(repeating: "x", count: 200)).title.count == 72)
    }

    // MARK: The plan

    @Test func itFillsTheFreeSlotsInOrder() {
        let fresh = shift([.waiting, .waiting, .waiting])
        #expect(NightShiftPlan.next(fresh, now: now) == .start(Array(fresh.tasks.prefix(2).map(\.id))))
        let busy = shift([.finished, .working, .waiting, .waiting])
        #expect(NightShiftPlan.next(busy, now: now) == .start([busy.tasks[2].id]))
        #expect(NightShiftPlan.next(shift([.working, .checking, .waiting]), now: now) == .wait)
        // A setting outside the range is held to it.
        let one = shift([.waiting, .waiting], atOnce: 0)
        #expect(NightShiftPlan.next(one, now: now) == .start([one.tasks[0].id]))
    }

    @Test func itEndsWhenEverythingIsSettled() {
        #expect(NightShiftPlan.next(shift([.finished, .checkFailed, .needsYou, .failed, .overBudget]), now: now) == .finish(""))
        #expect(NightShiftPlan.next(shift([.finished, .working]), now: now) == .wait)
        #expect(NightShiftPlan.next(shift([]), now: now) == .finish(""))
        var stopped = shift([.waiting])
        stopped.state = .stopped
        #expect(NightShiftPlan.next(stopped, now: now) == .wait)
    }

    @Test func theLimitsStopNewWorkButNotWorkUnderWay() {
        var capped = shift([.finished, .working, .waiting])
        capped.settings.totalDollars = 10
        capped.tasks[0].dollars = 6
        capped.tasks[1].dollars = 3.5
        #expect(NightShiftPlan.closed(capped, now: now) == nil)
        capped.tasks[1].dollars = 4
        #expect(NightShiftPlan.closed(capped, now: now) == "The shift reached its limit of $10.")
        #expect(NightShiftPlan.next(capped, now: now) == .wait)
        capped.tasks[1].state = .finished
        #expect(NightShiftPlan.next(capped, now: now) == .finish("The shift reached its limit of $10."))

        var timed = shift([.finished, .waiting])
        timed.settings.hours = 0.25
        #expect(NightShiftPlan.next(timed, now: Date(timeIntervalSince1970: 1000 + 899)) == .start([timed.tasks[1].id]))
        #expect(NightShiftPlan.closed(timed, now: Date(timeIntervalSince1970: 1000 + 900)) != nil)
        timed.settings.hours = 1
        #expect(NightShiftPlan.closed(timed, now: Date(timeIntervalSince1970: 1000 + 3600)) == "The shift's hour was up.")
        timed.settings.hours = 8
        #expect(NightShiftPlan.closed(timed, now: Date(timeIntervalSince1970: 1000 + 8 * 3600)) == "The shift's 8 hours were up.")
        #expect(NightShiftPlan.closed(timed, now: Date(timeIntervalSince1970: 1000 + 8 * 3600 - 1)) == nil)
    }

    // MARK: Which agent

    private func entry(_ agent: VerticalTabAgentKind, _ windows: [UsageWindow]) -> UsageEntry {
        UsageEntry(id: agent.rawValue, name: agent.rawValue, detail: "", shortDetail: "", agent: agent, windows: windows, updated: nil)
    }

    @Test func aPlanWithNoRoomIsPassedOver() {
        let reset = Date(timeIntervalSince1970: 5000)
        let full = NightShiftAgents.full([
            entry(.claude, [UsageWindow(label: "5h", usedPercent: 97, resetsAt: reset), UsageWindow(label: "7d", usedPercent: 40, resetsAt: nil)]),
            entry(.codex, [UsageWindow(label: "5h", usedPercent: 94.9, resetsAt: reset)]),
        ], now: now)
        #expect(full.kinds == [.claude])
        #expect(full.until == reset)
        // A window that has already reset is old news.
        let stale = NightShiftAgents.full([entry(.claude, [UsageWindow(label: "5h", usedPercent: 100, resetsAt: Date(timeIntervalSince1970: 1500))])], now: now)
        #expect(stale.kinds.isEmpty)

        let both: [VerticalTabAgentKind] = [.claude, .codex]
        #expect(NightShiftAgents.choose(.best, advised: nil, installed: both, full: []) == .claude)
        #expect(NightShiftAgents.choose(.best, advised: "codex", installed: both, full: []) == .codex)
        #expect(NightShiftAgents.choose(.best, advised: "codex", installed: both, full: [.codex]) == .claude)
        #expect(NightShiftAgents.choose(.best, advised: nil, installed: both, full: [.claude]) == .codex)
        #expect(NightShiftAgents.choose(.best, advised: "gemini", installed: [.codex], full: []) == .codex)
        // Asked for by name: it waits for room instead of going to the other one.
        #expect(NightShiftAgents.choose(.claude, advised: "codex", installed: both, full: [.claude]) == nil)
        #expect(NightShiftAgents.choose(.codex, advised: nil, installed: both, full: []) == .codex)
        #expect(NightShiftAgents.choose(.best, advised: nil, installed: both, full: [.claude, .codex]) == nil)
        #expect(NightShiftAgents.choose(.codex, advised: nil, installed: [.claude], full: []) == nil)
    }

    // MARK: What the agent is told

    @Test func thePromptSaysNobodyIsThere() {
        let task = NightTask(text: "Fix the login bug")
        let prompt = NightShiftPrompt.prompt(for: task, branch: "tellurion/night-1/task-1", check: "npm test")
        #expect(prompt.hasPrefix("Fix the login bug\n"))
        #expect(prompt.contains("Don't ask questions"))
        #expect(prompt.contains("tellurion/night-1/task-1"))
        #expect(prompt.contains("Don't push"))
        #expect(prompt.contains("`npm test`"))
        #expect(NightShiftPrompt.prompt(for: task, branch: "b", check: nil).contains("tests or build"))
        #expect(NightShiftPrompt.commitMessage(for: task) == "Night shift: Fix the login bug")
    }

    // MARK: The report

    @Test func theReportSaysWhatEachTaskCameTo() {
        var done = shift([.finished, .checkFailed, .needsYou, .stopped])
        done.state = .done
        done.ended = Date(timeIntervalSince1970: 4600)
        done.tasks[0].files = 3
        done.tasks[0].added = 120
        done.tasks[0].removed = 14
        done.tasks[0].checkPassed = true
        done.tasks[0].dollars = 1.204
        done.tasks[0].started = Date(timeIntervalSince1970: 1000)
        done.tasks[0].ended = Date(timeIntervalSince1970: 1000 + 14 * 60)
        done.tasks[0].agent = "codex"
        done.tasks[0].worktree = AgentWorktrees.Record(root: "/work/app", path: "/w/1", branch: "tellurion/night/task-1",
                                                       base: "abc", group: "night", agent: "task-1")
        done.tasks[1].checkPassed = false
        done.tasks[1].checkSummary = "2 tests failed"
        done.tasks[2].note = "It stopped to ask and nobody was there."
        #expect(done.headline == "1 of 4 finished, 1 with a failing check, 1 waiting for you, 1 not done")
        #expect(NightShiftReport.facts(done.tasks[0]) == "3 files, +120 −14 · check passed · $1.20 · 14 min")
        #expect(NightShiftReport.facts(done.tasks[3]).isEmpty)
        let report = NightShiftReport.markdown(done)
        #expect(report.hasPrefix("# Night shift: app\n"))
        #expect(report.contains("## 1. Task 1\n\n**Finished** · 3 files, +120 −14 · check passed · $1.20 · 14 min"))
        #expect(report.contains("Branch `tellurion/night/task-1`, by Codex."))
        #expect(report.contains("**Check failing** · check failed"))
        #expect(report.contains("The check: 2 tests failed"))
        #expect(report.contains("It stopped to ask and nobody was there."))
        #expect(report.contains("**Not started**"))
        #expect(NightShiftPlan.money(5) == "$5" && NightShiftPlan.money(1.2) == "$1.20" && NightShiftPlan.money(120.4) == "$120")
    }

    // MARK: On disk

    @Test func aShiftCutShortByAQuitSaysSo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("night-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("shifts.json")
        var store = NightShiftStore(url: url)
        #expect(store.shifts.isEmpty)
        var finished = shift([.finished])
        finished.state = .done
        let saved = store.save(finished)
        #expect(saved)
        let running = shift([.finished, .working, .checking, .waiting])
        store.save(running)
        #expect(store.shifts.map(\.id) == [running.id, finished.id])

        let back = NightShiftStore(url: url)
        #expect(back.shifts.count == 2)
        let cut = try #require(back.shifts.first)
        #expect(cut.state == .interrupted)
        #expect(cut.ended != nil)
        #expect(cut.tasks.map(\.state) == [.finished, .stopped, .stopped, .stopped])
        #expect(cut.tasks[1].note.contains("worktree"))
        #expect(cut.tasks[3].note == "Tellurion was quit before this was started.")
        #expect(back.shifts.last == finished)

        // Saving again replaces it rather than adding it, and old shifts fall off the end.
        var again = back
        again.save(cut)
        #expect(again.shifts.count == 2)
        for _ in 0..<(NightShiftStore.kept + 3) { again.save(shift([.finished])) }
        #expect(again.shifts.count == NightShiftStore.kept)
        again.remove(again.shifts[0].id)
        #expect(again.shifts.count == NightShiftStore.kept - 1)
    }

    @Test func aBranchsChangesAreCounted() {
        let record = AgentWorktrees.Record(root: "/work/app", path: "/w/1", branch: "b", base: "abc", group: "g", agent: "a")
        let stats = NightShiftRunner.changes(in: record) { arguments, _ in
            if arguments.first == "diff" {
                #expect(arguments.last == "abc")
                return AgentTools.Result(status: 0, output: "10\t2\tsrc/a.swift\n-\t-\timage.png\n3\t0\tREADME.md\n", error: "")
            }
            return AgentTools.Result(status: 0, output: "notes.txt\n", error: "")
        }
        #expect(stats.files == 4)
        #expect(stats.added == 13)
        #expect(stats.removed == 2)
    }
}
