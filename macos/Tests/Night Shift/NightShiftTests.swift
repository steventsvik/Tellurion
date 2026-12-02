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
        #expect(prompt.hasPrefix("Your task:\n\nFix the login bug\n"))
        // A task that starts with a dash mustn't reach the agent's command line as an option.
        #expect(!NightShiftPrompt.prompt(for: NightTask(text: "--help me"), branch: "b", check: nil).hasPrefix("-"))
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

    // MARK: Lists as people write them

    @Test func checkboxesHeadingsAndDoneItems() {
        let text = "## Tonight\n- [ ] Fix the login bug\n- [x] Already done\n- [X] Also done\n* [] Add a test\n1. [ ] Update the docs\n"
        #expect(NightShift.tasks(in: text).map(\.text) == ["Fix the login bug", "Add a test", "Update the docs"])
        #expect(NightShift.tasks(in: "# Only a heading\n").isEmpty)
        #expect(NightShift.tasks(in: "one\rtwo\r").map(\.text) == ["one", "two"])
        // Not a checkbox: the words are kept.
        #expect(NightShift.tasks(in: "- [WIP] tidy the parser").map(\.text) == ["[WIP] tidy the parser"])
        #expect(NightShift.tasks(in: "#123 is still broken").map(\.text) == ["#123 is still broken"])
    }

    // MARK: Agents that go missing

    @Test func aSilentAgentIsGivenUpOn() {
        let opened = Date(timeIntervalSince1970: 1_000_000)
        typealias Runner = NightShiftRunner
        // Still being set up.
        #expect(Runner.silence(opened: nil, heard: nil, hasAgent: false, now: opened) == nil)
        // Not reported in yet: given a few minutes.
        #expect(Runner.silence(opened: opened, heard: nil, hasAgent: false, now: opened + Runner.startGrace - 1) == nil)
        #expect(Runner.silence(opened: opened, heard: nil, hasAgent: false, now: opened + Runner.startGrace)?
            .contains("never reported in") == true)
        // Was there and is gone: it exited.
        #expect(Runner.silence(opened: opened, heard: opened + 60, hasAgent: false, now: opened + 61)?.contains("exited") == true)
        // Working, and heard from lately.
        #expect(Runner.silence(opened: opened, heard: opened + 3600, hasAgent: true, now: opened + 3600 + Runner.quiet - 1) == nil)
        #expect(Runner.silence(opened: opened, heard: opened + 3600, hasAgent: true, now: opened + 3600 + Runner.quiet) != nil)
        #expect(Runner.silence(opened: opened, heard: nil, hasAgent: true, now: opened + Runner.quiet) != nil)
    }

    @Test func unattendedAgentsAreStartedNotToAsk() {
        let file = URL(fileURLWithPath: "/tmp/night shift/p.md")
        let plain = NightShiftRunner.command(.claude, promptFile: file, unattended: false)
        #expect(plain == AgentTools.agentCommand(.claude, promptFile: file))
        let claude = NightShiftRunner.command(.claude, promptFile: file, unattended: true)
        #expect(claude.hasPrefix("claude --dangerously-skip-permissions -- \"$(cat '"))
        #expect(claude.hasSuffix("\n"))
        let codex = NightShiftRunner.command(.codex, promptFile: file, unattended: true)
        #expect(codex.hasPrefix("codex --sandbox workspace-write --ask-for-approval never -- \"$(cat '"))
    }

    // MARK: What a sweep-up commit leaves alone

    @Test func secretsAndHugeFilesStayOutOfTheCommit() {
        typealias Leftovers = NightShiftLeftovers
        for secret in [".env", "api/.env.local", "prod.env", "certs/server.pem", "deploy.key", "id_ed25519", ".npmrc", "a/credentials.json"] {
            #expect(Leftovers.looksSecret(secret), "\(secret)")
        }
        for fine in [".env.example", ".env.sample", "src/environment.swift", "keyboard.swift", "docs/keys.md", "envelope.txt"] {
            #expect(!Leftovers.looksSecret(fine), "\(fine)")
        }
        let sorted = Leftovers.sort(["src/a.swift", ".env", "dump.sql", ""]) { $0 == "dump.sql" ? Leftovers.largest + 1 : 10 }
        #expect(sorted.add == ["src/a.swift"])
        #expect(sorted.leave == [".env", "dump.sql"])
        #expect(Leftovers.note(leaving: []) == nil)
        #expect(Leftovers.note(leaving: ["a", "b", "c", "d", "e"])?.contains("a, b, c and 2 more") == true)
    }

    // MARK: Real git

    private func git(_ arguments: [String], in folder: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                             "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main"] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A repository with one commit, and a worktree of it on its own branch.
    private func repository() throws -> (root: URL, record: AgentWorktrees.Record) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("night git " + UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("project"), tree = base.appendingPathComponent("task 1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try git(["init", "-q"], in: root)
        try Data("one\n".utf8).write(to: root.appendingPathComponent("a.txt"))
        _ = try git(["add", "-A"], in: root)
        _ = try git(["commit", "-q", "-m", "first"], in: root)
        let head = try git(["rev-parse", "HEAD"], in: root)
        _ = try git(["worktree", "add", "-q", "-b", "night/task-1", tree.path], in: root)
        // The identity the app's own commits need, where a test Mac may have none.
        _ = try git(["config", "user.name", "Test"], in: root)
        _ = try git(["config", "user.email", "test@example.invalid"], in: root)
        return (root, AgentWorktrees.Record(root: root.path, path: tree.path, branch: "night/task-1", base: head, group: "g", agent: "a"))
    }

    @Test func leftoversAreCommittedWithoutTheSecrets() async throws {
        let made = try repository()
        defer { try? FileManager.default.removeItem(at: made.root.deletingLastPathComponent()) }
        let tree = URL(fileURLWithPath: made.record.path)
        try Data("one\ntwo\n".utf8).write(to: tree.appendingPathComponent("a.txt"))
        try Data("new\n".utf8).write(to: tree.appendingPathComponent("b file.txt"))
        try Data("KEY=1\n".utf8).write(to: tree.appendingPathComponent(".env"))
        let record = made.record
        let note = await Task.detached { NightShiftRunner.commitLeftovers(of: NightTask(text: "Add b"), in: record) }.value
        #expect(note.committed)
        #expect(note.note?.contains(".env") == true)
        #expect(try git(["log", "-1", "--format=%s"], in: tree) == "Night shift: Add b")
        #expect(try git(["show", "--name-only", "--format=", "HEAD"], in: tree).split(separator: "\n").sorted() == ["a.txt", "b file.txt"])
        #expect(try git(["status", "--porcelain"], in: tree) == "?? .env")
        // Nothing left to sweep up: no empty commit, and still a word about what was left.
        let again = await Task.detached { NightShiftRunner.commitLeftovers(of: NightTask(text: "Add b"), in: record) }.value
        #expect(again.committed)
        #expect(again.note?.contains(".env") == true)
        #expect(try git(["rev-list", "--count", "HEAD"], in: tree) == "2")
    }

    @Test func aCommitThatFailsFailsTheTaskAndItIsNotMerged() async throws {
        let made = try repository()
        defer { try? FileManager.default.removeItem(at: made.root.deletingLastPathComponent()) }
        let tree = URL(fileURLWithPath: made.record.path)
        try Data("one\ntwo\n".utf8).write(to: tree.appendingPathComponent("a.txt"))
        let record = made.record
        // Real git, except that the commit itself is refused (a hook, no identity, a full disk).
        let refusing: AgentWorktrees.Git = { arguments, directory in
            if arguments.first == "commit" { return AgentTools.git(["commit", "--no-such-option"], in: directory) }
            return AgentTools.git(arguments, in: directory)
        }
        let swept = await Task.detached {
            NightShiftRunner.commitLeftovers(of: NightTask(text: "Change a"), in: record, git: refusing)
        }.value
        #expect(!swept.committed)
        #expect(swept.note?.contains("aren't committed") == true)
        #expect(try git(["rev-list", "--count", "HEAD"], in: tree) == "1")

        // New files that couldn't be listed are work left behind too, though nothing else failed.
        try Data("new\n".utf8).write(to: tree.appendingPathComponent("b.txt"))
        let blind: AgentWorktrees.Git = { arguments, directory in
            if arguments.first == "ls-files" { return AgentTools.git(["ls-files", "--no-such-option"], in: directory) }
            return AgentTools.git(arguments, in: directory)
        }
        let unlisted = await Task.detached {
            NightShiftRunner.commitLeftovers(of: NightTask(text: "Change a"), in: record, git: blind)
        }.value
        #expect(!unlisted.committed)
        #expect(try git(["rev-list", "--count", "HEAD"], in: tree) == "1")
        #expect(NightShiftRunner.ending(swept: unlisted, checkPassed: true, files: 2).state == .failed)
        try FileManager.default.removeItem(at: tree.appendingPathComponent("b.txt"))

        // The work counts as changed files, and the check passed: the task has failed all the same.
        let files = await Task.detached { NightShiftRunner.changes(in: record).files }.value
        #expect(files == 1)
        let ending = NightShiftRunner.ending(swept: swept, checkPassed: true, files: files)
        #expect(ending.state == .failed)
        #expect(ending.note == swept.note)
        #expect(NightShiftRunner.ending(swept: swept, checkPassed: nil, files: 0).state == .failed)

        var task = NightTask(text: "Change a")
        task.state = ending.state
        #expect(NightShiftRunner.mergeRefusal(task) != nil)

        // A commit that goes through ends as before, and is offered for merging.
        let fine = NightShiftRunner.Swept(note: "left .env")
        #expect(NightShiftRunner.ending(swept: fine, checkPassed: true, files: 2).state == .finished)
        #expect(NightShiftRunner.ending(swept: fine, checkPassed: true, files: 2).note == "left .env")
        #expect(NightShiftRunner.ending(swept: fine, checkPassed: nil, files: 0).note == "It finished without changing anything.")
        #expect(NightShiftRunner.ending(swept: fine, checkPassed: false, files: 2).state == .checkFailed)
        task.state = .finished
        #expect(NightShiftRunner.mergeRefusal(task) == nil)
        task.state = .checkFailed
        #expect(NightShiftRunner.mergeRefusal(task) == nil)
        task.merged = true
        #expect(NightShiftRunner.mergeRefusal(task) != nil)
        for state in [NightTask.State.waiting, .working, .checking, .needsYou, .failed, .overBudget, .stopped] {
            var other = NightTask(text: "x")
            other.state = state
            #expect(NightShiftRunner.mergeRefusal(other) != nil, "\(state)")
        }
    }

    @Test func aMergeThatCannotGoThroughLeavesTheProjectAsItWas() async throws {
        let made = try repository()
        defer { try? FileManager.default.removeItem(at: made.root.deletingLastPathComponent()) }
        let root = made.root, tree = URL(fileURLWithPath: made.record.path)
        try Data("theirs\n".utf8).write(to: tree.appendingPathComponent("a.txt"))
        _ = try git(["commit", "-q", "-am", "theirs"], in: tree)
        func merge() async -> String? {
            await Task.detached { NightShiftRunner.merge("night/task-1", into: root.path) }.value
        }

        // Uncommitted work in the project: refused, untouched.
        try Data("mine, unsaved\n".utf8).write(to: root.appendingPathComponent("a.txt"))
        #expect(await merge()?.contains("uncommitted changes") == true)
        #expect(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8) == "mine, unsaved\n")

        // A conflict: taken back, the project's own commit still in place.
        _ = try git(["commit", "-q", "-am", "mine"], in: root)
        let before = try git(["rev-parse", "HEAD"], in: root)
        #expect(await merge()?.contains("conflicts") == true)
        #expect(try git(["rev-parse", "HEAD"], in: root) == before)
        #expect(try git(["status", "--porcelain"], in: root).isEmpty)

        // No branch checked out: nothing to merge into.
        _ = try git(["checkout", "-q", "--detach"], in: root)
        #expect(await merge()?.contains("isn't on a branch") == true)
        _ = try git(["checkout", "-q", "main"], in: root)

        // A branch that isn't there: the merge never starts.
        let missing = await Task.detached { NightShiftRunner.merge("night/gone", into: root.path) }.value
        #expect(missing?.contains("didn't start") == true)

        // And one that goes through.
        _ = try git(["reset", "-q", "--hard", "HEAD~1"], in: root)
        #expect(await merge() == nil)
        #expect(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8) == "theirs\n")
    }

    // MARK: Files from other versions

    @Test func aFileFromAnotherVersionStillLoads() throws {
        let json = #"""
        {"shifts":[{"root":"/work/app","state":"napping","later":1,"settings":{"agent":"gemini","atOnce":3},
          "tasks":[{"text":"Fix it","state":"teleported","extra":true},{"text":"Second","state":"finished","files":2,"merged":true}]}]}
        """#
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("night-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("shifts.json")
        try Data(json.utf8).write(to: url)
        let shift = try #require(NightShiftStore(url: url).shifts.first)
        #expect(shift.state == .interrupted)
        #expect(shift.settings.agent == .best)
        #expect(shift.settings.atOnce == 3)
        #expect(!shift.settings.unattended)
        #expect(shift.tasks.map(\.state) == [.stopped, .finished])
        #expect(shift.tasks[1].merged)
        #expect(NightShiftReport.markdown(shift).contains("**Merged**"))
    }

    @Test func aTaskCutShortIsNotCalledNotStarted() {
        var task = NightTask(text: "x")
        task.state = .stopped
        #expect(NightShiftReport.label(task) == "Not started")
        task.started = Date()
        #expect(NightShiftReport.label(task) == "Cut short")
    }
}
