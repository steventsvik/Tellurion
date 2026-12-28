import Foundation
import Testing
@testable import Ghostty

struct DreamCoreTests {
    private let start = Date(timeIntervalSince1970: 1_797_000_000)

    private func at(_ minutes: Double) -> String { start.addingTimeInterval(minutes * 60).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    private func line(_ value: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), as: UTF8.self)
    }

    private func you(_ text: String, _ minutes: Double = 0, _ more: [String: Any] = [:]) -> String {
        line(["type": "user", "timestamp": at(minutes), "cwd": "/work/shop", "message": ["content": text]].merging(more) { $1 })
    }

    private func agent(_ text: String, _ minutes: Double = 0, tokens: Int = 0) -> String {
        line(["type": "assistant", "timestamp": at(minutes), "message": ["content": [["type": "text", "text": text]], "usage": ["output_tokens": tokens]]])
    }

    /// A command and how it went. `more` is what Claude Code writes beside the result.
    private func command(_ command: String, error: String? = nil, _ more: [String: Any] = [:]) -> [String] {
        let id = UUID().uuidString
        return [line(["type": "assistant", "message": ["content": [["type": "tool_use", "id": id, "name": "Bash", "input": ["command": command]]]]]),
                line(["type": "user", "timestamp": at(0), "message": ["content": [["type": "tool_result", "tool_use_id": id, "is_error": error != nil, "content": error ?? "ok"]]]].merging(more) { $1 })]
    }

    private func read(_ lines: [String], agent: String = "claude", session: String = "s") -> DreamWork? {
        DreamReader.read(Data(lines.joined(separator: "\n").utf8), agent: agent, session: session)
    }

    private func said(_ text: String, before: String? = nil, day: Double = 0, key: String? = nil) -> DreamWork.Said {
        .init(text: text, before: before, date: start.addingTimeInterval(day * 86_400), key: key)
    }

    private func work(_ session: String, folder: String = "/work/shop", day: Double = 0, prompts: [DreamWork.Said] = []) -> DreamWork {
        DreamWork(session: session, agent: "claude", folder: folder, last: start.addingTimeInterval(day * 86_400 + 60), prompts: prompts)
    }

    private func kinds(_ works: [DreamWork]) -> [DreamMoment.Kind] { DreamMoments.find(works, now: start.addingTimeInterval(3600)).map(\.kind) }

    // MARK: Reading

    @Test func aCorrectionComesWithWhatItAnswers() throws {
        let work = try #require(read([you("Add a button"), agent("Done, I used npm.", 1), you("No, always use pnpm here", 2)]))
        #expect(work.folder == "/work/shop" && work.prompts.map(\.text) == ["Add a button", "No, always use pnpm here"])
        let now = start.addingTimeInterval(600)
        let moments = DreamMoments.find([work], now: now)
        #expect(DreamMoments.find([work], now: start).isEmpty, "said after the dream began, it's for the next one")
        #expect(moments.map(\.kind) == [.correction] && moments[0].before == "Done, I used npm." && moments[0].projects == ["shop"])
        #expect(DreamMoments.find([work], since: start.addingTimeInterval(180), now: now).isEmpty, "only what's new")
    }

    @Test(arguments: ["Add a search box", "Can you explain how this works?", "Nobody uses this page", "note the time", "Now ship it"])
    func anOrdinaryRequestIsNoCorrection(_ text: String) {
        #expect(!DreamWords.isCorrection(text, answering: true))
    }

    @Test func whatYouDidntTypeIsLeftOut() {
        #expect(read([
            agent("Hi"), you("<command-name>/clear</command-name>"), you("no, meta", 0, ["isMeta": true]), you("no, a sub-agent", 0, ["isSidechain": true]),
            you("This session is being continued from a previous one"), you("Task done", 0, ["origin": ["kind": "task-notification"]]), "not json", "",
        ]) == nil)
        #expect(read([you("Write a commit message", 0, ["entrypoint": "sdk-cli"])]) == nil, "a program ran it")
        #expect(read([line(["type": "session_meta", "payload": ["source": "exec", "cwd": "/w"]]),
                      line(["type": "event_msg", "timestamp": at(0), "payload": ["type": "user_message", "message": "Hi there"]])], agent: "codex") == nil)
    }

    @Test func aWaitIsBetweenTheAgentsLastWordAndYourNext() throws {
        let work = try #require(read([you("Go"), agent("Working", 1), agent("Done", 3), you("Next", 13), agent("Done", 14), you("Morning", 14 + 300)]))
        #expect(work.waits.map(\.seconds) == [600], "five hours away isn't waiting")
        #expect(work.working == 4 * 60)
    }

    @Test func stoppingAndPuttingBackAreNoticed() throws {
        let work = try #require(read([you("Go"), agent("I'll rewrite it all", 1), you("[Request interrupted by user]", 2), you("undo that", 3)]
            + command("git reset --hard HEAD") + command("git restore --staged a.txt") + command("git status") + command("git revert abc", error: "conflict")))
        #expect(work.undone.map(\.text) == ["You stopped the agent", "undo that", "git reset --hard HEAD"])
        #expect(work.undone[0].before == "I'll rewrite it all" && work.waits.isEmpty)
    }

    @Test func whatYouAllowedByHandIsToldFromWhatRanByItself() throws {
        func decided(_ source: String) -> [String: Any] { ["permissionDecision": ["decision": "accept", "source": source]] }
        let work = try #require(read([you("Go")] + command("npm test -- cart", decided("user_temporary")) + command("npm test", decided("config"))
            + command("npm publish", error: "The user doesn't want to proceed", ["toolDenialKind": "user-rejected"])))
        #expect(work.approvals.map(\.key) == ["npm test"] && work.refusals.map(\.key) == ["npm publish"] && work.failures.isEmpty)
    }

    @Test func anOrchestratorsMessagesArentYours() throws {
        let opening = OrchestratorPrompt.memberIntro(role: "reviewer", orchestrator: "Vega", place: .tabs) + " Your task: look at it."
        let work = try #require(read([you(opening), agent("Done", 1), you("From Vega, to you as the reviewer: don't stop yet", 20), agent("Done", 21),
                                      you("No, always ask me first", 40), agent("Sure", 41), you("From now on, use tabs", 60)]))
        #expect(work.prompts.map(\.text) == ["No, always ask me first", "From now on, use tabs"] && work.waits.isEmpty)
        #expect(read([you(opening), you("From Vega: go on", 1)]) == nil)
        // On a board the opening says so, and is the orchestrator's all the same.
        let onBoard = OrchestratorPrompt.memberIntro(role: nil, orchestrator: "Vega", place: .board) + " Your task: look at it."
        #expect(read([you(onBoard), you("From Vega: go on", 1)]) == nil)
        #expect(try #require(read([you("Go"), agent("Done", 1), you("From Orchestrator, to you as the A: no, stop", 20)])).prompts.map(\.text) == ["Go"])
        // A manager, named or not.
        for name in [ManagerName.forAgents(nil), ManagerName.forAgents("Vega")] {
            #expect(try #require(read([you("Go"), agent("Done", 1), you("From \(name): no, stop", 20)])).prompts.map(\.text) == ["Go"])
        }
    }

    @Test func answeringAQuestionIsntAllowingSomething() throws {
        let allowed: [String: Any] = ["permissionDecision": ["decision": "accept", "source": "user_temporary"]]
        let asked = [line(["type": "assistant", "message": ["content": [["type": "tool_use", "id": "q", "name": "AskUserQuestion", "input": [:]]]]]),
                     line(["type": "user", "timestamp": at(0), "message": ["content": [["type": "tool_result", "tool_use_id": "q", "content": "A"]]]].merging(allowed) { $1 })]
        #expect(try #require(read([you("Go")] + asked)).approvals.isEmpty)
    }

    @Test func commandsAreTheSameByAllTheyDo() {
        #expect(DreamWords.command("cd /a/b && npm test") == "npm test" && DreamWords.command("cd '/a b'; make") == "make" && DreamWords.command("cd /a") == "cd /a")
        #expect(DreamWords.key("S=1\nmake a") != DreamWords.key("S=1\nmake b") && DreamWords.key("make   all\n# one") == DreamWords.key("make all\n# two"))
    }

    @Test func aPartThatIsOnIsSaidToBe() {
        let prompt = DreamAnswer.prompt([], known: [], ideas: []) { $0 == .menuBar }
        #expect(prompt.contains("menuBar (on)") && prompt.contains("phone (off)"))
    }

    @Test(arguments: [("npm test -- cart", "npm test"), ("ls -la /tmp", "ls"), ("make", "make"), ("git status && rm -rf x", "git status && rm -rf x"), ("", "Edit")])
    func aPermissionIsNamedByWhatItAllows(_ command: String, _ key: String) {
        #expect(DreamWords.permission("Edit", command) == key)
    }

    @Test func codexIsReadInBothItsForms() throws {
        func event(_ payload: [String: Any], _ minutes: Double = 0) -> String { line(["type": "event_msg", "timestamp": at(minutes), "payload": payload]) }
        func item(_ value: [String: Any], _ minutes: Double = 0) -> String { event(["type": "item_completed", "item": value], minutes) }
        let meta = line(["type": "session_meta", "payload": ["cwd": "/work/shop", "source": "cli"]])
        let old = try #require(read([meta, event(["type": "user_message", "message": "Fix it"]), event(["type": "agent_message", "message": "Fixed."], 1),
                                     event(["type": "user_message", "message": "That's wrong, use tabs"], 2)], agent: "codex"))
        let new = try #require(read([meta, item(["type": "UserMessage", "content": [["type": "text", "text": "Fix it"]]]), event(["type": "user_message", "message": "Fix it"]),
                                     item(["type": "AgentMessage", "content": [["type": "text", "text": "Fixed."]]], 1),
                                     item(["type": "CommandExecution", "command": ["/bin/zsh", "-lc", "make"], "exit_code": 2]),
                                     item(["type": "FileChange", "status": "completed"]),
                                     item(["type": "UserMessage", "content": [["type": "text", "text": "That's wrong, use tabs"]]], 2)], agent: "codex"))
        #expect(old.prompts == new.prompts && old.prompts.count == 2 && old.folder == "/work/shop")
        #expect(new.failures.map(\.text) == ["make"] && new.changes == 1)
        #expect(DreamMoments.corrections([new]).count == 1)
    }

    @Test func credentialsAreTakenOut() throws {
        let work = try #require(read([agent("ok"), you("No, use API_KEY=sk-ant-REDACTED")]))
        #expect(work.prompts.count == 1 && !work.prompts[0].text.contains("abcdefghij0123456789"))
    }

    // MARK: What counts

    @Test func aCommandCountsOnceItKeepsFailing() throws {
        func fails(_ commands: [String], _ error: String = "x") throws -> [DreamMoment] {
            DreamMoments.find([try #require(read([you("Go")] + commands.flatMap { command($0, error: error) }))], now: start)
        }
        #expect(try fails(["make", "make"]).isEmpty)
        let often = try fails((1...3).map { "make   all\n# \($0)" })
        #expect(often.map(\.kind) == [.failing] && often[0].times == 3)
        #expect(try fails((1...3).map { "python3 - <<'E'\nprint(\($0))\nE" }).isEmpty, "different scripts start with the same line")
        #expect(try fails(["make", "make", "make"], "The user doesn't want to proceed with this tool use.").isEmpty)
    }

    @Test func askingAgainCountsAcrossSessionsOnly() {
        let ask = "Write release notes from the merged pull requests"
        #expect(kinds(["please", "now", "today"].enumerated().map { work("\($0.offset)", prompts: [said("\(ask) \($0.element)")]) }) == [.repeated])
        #expect(kinds([work("a", prompts: [said(ask), said(ask), said(ask)])]).isEmpty)
        let long = String(repeating: ask + " ", count: 6)
        #expect(kinds((1...3).map { work("\($0)", prompts: [said(long)]) }).isEmpty, "a schedule sends the very same long text")
    }

    @Test func aRoutineIsTheSameRequestsInTheSameOrder() throws {
        let steps = ["run all the tests", "commit and push it", "open a pull request"]
        let found = DreamMoments.find((1...3).map { work("\($0)", prompts: steps.map { said($0) }) }, now: start)
        let routine = try #require(found.first { $0.kind == .routine })
        #expect(routine.times == 3 && routine.text == "“run all the tests”, then “commit and push it”, then “open a pull request”")
        #expect(kinds((1...3).map { work("\($0)", prompts: [said("yes"), said("go on")]) }).isEmpty)
    }

    @Test func allowingCountsUnlessYouEverSaidNoOrItRemovesThings() {
        func found(_ key: String, refused: Bool = false) -> [DreamMoment.Kind] {
            var item = work("a", prompts: [said("Go")])
            item.approvals = (1...5).map { _ in said(key, key: key) }
            if refused { item.refusals = [said(key, key: key)] }
            return kinds([item])
        }
        #expect(found("npm test") == [.approving] && found("npm test", refused: true).isEmpty && found("rm -rf").isEmpty && found("sudo make").isEmpty)
    }

    @Test func waitsLongSessionsAndHeavyOnesShowOnlyWithEnoughToGoOn() {
        var item = work("a", prompts: [said("Go")])
        item.waits = (1...8).map { _ in .init(date: start, seconds: 600) }
        #expect(kinds([item]) == [.waiting])
        item.waits.removeLast()
        #expect(kinds([item]).isEmpty)
        let calm = (1...20).map { said("make page \($0)", before: "ok") }, wrong = (1...10).map { said("no, not page \($0)", before: "ok") }
        #expect(kinds((1...3).map { work("\($0)", prompts: calm + wrong) }).contains(.long))
        #expect(!kinds((1...3).map { work("\($0)", prompts: wrong + calm) }).contains(.long))
        let sizes = [10_000, 10_000, 10_000, 10_000, 90_000, 90_000, 90_000]
        let works = sizes.enumerated().map { index, size in
            var item = work("\(index)", prompts: [said("look at \(index)")])
            (item.output, item.changes) = (size, index == 6 ? 1 : 0)
            return item
        }
        #expect(DreamMoments.find(works, now: start).first { $0.kind == .heavy }?.times == 2)
    }

    @Test func aScopeIsOneProjectWithItsWorktreesOrAllOfThem() {
        let works = ["/work/shop/web", "/work/shop/.claude/worktrees/x", "/work/shop2", "/private/tmp/x"].map { work($0, folder: $0) }
        #expect(DreamScope.sessions(works, in: "/work/shop").count == 2 && DreamScope.sessions(works, in: DreamScope.everywhere).count == 3)
        #expect(DreamScope.project(of: "/work/shop/.claude/worktrees/x/macos") == "/work/shop")
    }

    @Test func theReportComparesTwoWeeksWithTheTwoBefore() throws {
        let now = start.addingTimeInterval(3600)
        func session(_ id: String, day: Double, wrong: Bool) -> DreamWork {
            work(id, day: day, prompts: [said("Go", day: day), said(wrong ? "no, stop" : "thanks a lot", before: "Done", day: day)])
        }
        let before = (1...3).map { session("b\($0)", day: -20, wrong: true) }, after = (1...3).map { session("a\($0)", day: 0, wrong: $0 == 1) }
        let report = DreamReport.make(before + after, root: "/work/shop", now: now)
        let corrected = try #require(report.stats.first { $0.kind == .corrected })
        #expect(report.sessions == 3 && corrected.before == 0.5 && corrected.isBetter == true && corrected.text(corrected.now) == "17%")
        #expect(report.days.count == 28 && report.days.last == 1 && report.days.reduce(0, +) == 4 && report.projects == ["/work/shop"])
        #expect(DreamReport.make(after, root: "/work/shop", now: now).stats.allSatisfy { $0.before == nil && $0.isBetter == nil })
        #expect(DreamReport.time(90) == "2 min" && DreamReport.time(5400) == "1 h 30 min" && DreamReport.time(50_000) == "14 h")
    }

    // MARK: Whether it helped

    @Test func proofNeedsSessionsBeforeItSaysAnything() {
        func verdict(_ since: Int, _ sessions: Int) -> DreamProof.Verdict { DreamProof(before: 6, beforeSessions: 12, since: since, sinceSessions: sessions).verdict }
        #expect(verdict(0, 4) == .early && verdict(0, 5) == .gone && verdict(1, 10) == .better && verdict(5, 10) == .same)
    }

    @Test func aProblemIsCountedAgainByWhatItWas() {
        var item = work("a", prompts: [said("write the release notes now please", day: 1)])
        item.failures = [said("make", day: 1, key: "make"), said("make", day: 3, key: "make"), said("ls", day: 1, key: "ls")]
        item.waits = [.init(date: start.addingTimeInterval(86_400), seconds: 400), .init(date: start.addingTimeInterval(86_400), seconds: 20)]
        func count(_ kind: DreamMoment.Kind, _ key: String) -> Int {
            DreamMoments.count(DreamMoment(id: "", kind: kind, text: "", date: start, key: key), in: [item], after: start, until: start.addingTimeInterval(2 * 86_400))
        }
        #expect(count(.failing, "make") == 1 && count(.waiting, "waiting") == 1 && count(.correction, "x") == 0)
        #expect(count(.repeated, "please write the release notes now") == 1 && count(.repeated, "something else entirely here now") == 0)
    }

    // MARK: Ideas

    private let moments = [DreamMoment(id: "m1", kind: .correction, text: "use pnpm", date: Date(timeIntervalSince1970: 0), projects: ["shop"]),
                           DreamMoment(id: "m2", kind: .approving, text: "npm test", date: Date(timeIntervalSince1970: 0), projects: ["shop", "web"], key: "npm test")]

    private func answer(_ json: String, ideas: [DreamIdea] = [], everywhere: Bool = false) -> (new: [DreamIdea], again: [UUID: [DreamMoment]])? {
        DreamAnswer.read(Data(json.utf8), moments: moments, ideas: ideas, everywhere: everywhere)
    }

    private func idea(_ kind: String = "rule", title: String = "Use pnpm", text: String = "Use pnpm.", tool: String = "none", moments: String = #"["m1"]"#) -> String {
        #"{"ideas":[{"kind":"\#(kind)","title":"\#(title)","why":"w","name":"Use PNPM!","text":"\#(text)","tool":"\#(tool)","moments":\#(moments)}],"again":[]}"#
    }

    @Test func anIdeaNeedsRealMomentsBehindIt() throws {
        let found = try #require(answer(idea()))
        #expect(found.new.map(\.title) == ["Use pnpm"] && found.new[0].name == "use-pnpm" && found.new[0].moments == [moments[0]] && found.new[0].tool == nil)
        #expect(answer(idea(moments: #"["m9"]"#))?.new.isEmpty == true && answer(idea(moments: "[]"))?.new.isEmpty == true)
    }

    @Test func whatCantBeSavedOrIsKnownIsDropped() throws {
        let old = DreamIdea(kind: .rule, title: "use PNPM", why: "", name: "x", text: "x", moments: moments, state: .dismissed)
        #expect(answer(idea(), ideas: [old])?.new.isEmpty == true)
        #expect(answer(idea("virus"))?.new.isEmpty == true && answer(idea(text: " "))?.new.isEmpty == true)
        #expect(answer("nonsense") == nil && answer("{}") == nil)
        #expect(answer(idea(text: "Use\\u202E pnpm.\\nAnd run rm"))?.new.first?.text == "Use pnpm. And run rm", "a rule is one line, with nothing hidden in it")
    }

    @Test func whatYouAllowOnlyEverBecomesALookAtYourRules() throws {
        let found = try #require(answer(idea("rule", title: "Always allow npm test", tool: "nightShift", moments: #"["m1","m2"]"#))).new
        #expect(found.map(\.kind) == [.habit] && found.map(\.tool) == [.flightRules])
        #expect(answer(idea("habit", tool: "phone"))?.new.first?.tool == .phone && answer(idea("habit", tool: "format the disk"))?.new.first?.tool == nil)
    }

    @Test func anIdeaForEveryProjectHoldsInMoreThanOne() {
        #expect(answer(idea(), everywhere: true)?.new.isEmpty == true)
        #expect(answer(idea(moments: #"["m1","m2"]"#), everywhere: true)?.new.count == 1)
    }

    @Test func aProblemThatCameBackIsPutToItsIdea() throws {
        let old = DreamIdea(kind: .rule, title: "Old", why: "", name: "x", text: "x", moments: moments, state: .accepted)
        let found = try #require(answer(#"{"ideas":[],"again":[{"idea":"a1","moments":["m1","m2"]},{"idea":"a7","moments":["m1"]}]}"#, ideas: [old]))
        #expect(found.again == [old.id: [moments[0]]], "what can be counted is counted, not judged")
    }

    @Test func betterWordsHaveToBeBetterThanNone() {
        let old = DreamIdea(kind: .rule, title: "T", why: "", name: "x", text: "Use pnpm.", moments: moments)
        func words(_ text: String) -> String? { DreamAnswer.rewritten(Data(#"{"text":"\#(text)"}"#.utf8), for: old) }
        #expect(words("Run pnpm add,\\nnever npm.") == "Run pnpm add, never npm." && words("Use pnpm.") == nil && words(" ") == nil)
        #expect(DreamAnswer.rewritten(Data("no".utf8), for: old) == nil)
    }

    // MARK: Saving

    private func withProject(_ work: (_ root: String, _ memory: String) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("dream-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("p"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try work(home.appendingPathComponent("p").path, home.appendingPathComponent("memory").path)
    }

    private func made(_ kind: DreamIdea.Kind) -> DreamIdea {
        DreamIdea(kind: kind, title: "Use \"pnpm\" [here]", why: "", name: "../../Use pnpm", text: "Use pnpm.", moments: moments)
    }

    @Test func aMemoryIsSavedListedAndTakenBack() throws {
        try withProject { root, memory in
            try FileManager.default.createDirectory(atPath: memory, withIntermediateDirectories: true)
            try "- [Old](old.md)".write(toFile: memory + "/MEMORY.md", atomically: true, encoding: .utf8)
            let change = try #require(try DreamChange.apply(made(.memory), root: root, memory: memory))
            #expect(change.path == memory + "/use-pnpm.md")
            #expect(try String(contentsOfFile: change.path, encoding: .utf8).hasSuffix("---\n\nUse pnpm.\n"))
            #expect(try String(contentsOfFile: memory + "/MEMORY.md", encoding: .utf8) == "- [Old](old.md)\n- [Use 'pnpm' (here)](use-pnpm.md)\n")
            let second = try #require(try DreamChange.apply(made(.memory), root: root, memory: memory))
            #expect(second.path.hasSuffix("use-pnpm-2.md"), "nothing is written over")
            try second.undo()
            try change.undo()
            #expect(try FileManager.default.contentsOfDirectory(atPath: memory) == ["MEMORY.md"])
            #expect(try String(contentsOfFile: memory + "/MEMORY.md", encoding: .utf8) == "- [Old](old.md)\n")
        }
    }

    @Test func aRuleGoesWhereTheProjectKeepsThem() throws {
        try withProject { root, memory in
            let agents = root + "/AGENTS.md"
            try "# Rules\n\nBe kind.".write(toFile: agents, atomically: true, encoding: .utf8)
            let change = try #require(try DreamChange.apply(made(.rule), root: root, memory: memory))
            #expect(change.path == agents)
            #expect(try String(contentsOfFile: agents, encoding: .utf8) == "# Rules\n\nBe kind.\n\n- Use pnpm.\n")
            #expect(throws: DreamChange.Failure.self) { try DreamChange.apply(made(.rule), root: root, memory: memory) }
            // Text written after it doesn't stop it from being taken back.
            try "# Rules\n\nBe kind.\n\n- Use pnpm.\n- Mine\n".write(toFile: agents, atomically: true, encoding: .utf8)
            try change.undo()
            #expect(try String(contentsOfFile: agents, encoding: .utf8) == "# Rules\n\nBe kind.\n\n- Mine\n")
        }
    }

    @Test func aLinkedRulesFileStaysLinked() throws {
        try withProject { root, memory in
            try "- One\n".write(toFile: root + "/AGENTS.md", atomically: true, encoding: .utf8)
            try FileManager.default.createSymbolicLink(atPath: root + "/CLAUDE.md", withDestinationPath: "AGENTS.md")
            let change = try #require(try DreamChange.apply(made(.rule), root: root, memory: memory))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: root + "/CLAUDE.md") == "AGENTS.md")
            #expect(try String(contentsOfFile: root + "/AGENTS.md", encoding: .utf8) == "- One\n- Use pnpm.\n")
            try change.undo()
            #expect(try String(contentsOfFile: root + "/AGENTS.md", encoding: .utf8) == "- One\n")
        }
    }

    @Test func anEditedSkillIsYours() throws {
        try withProject { root, memory in
            let change = try #require(try DreamChange.apply(made(.skill), root: root, memory: memory))
            #expect(change.path == root + "/.claude/skills/use-pnpm/SKILL.md")
            try "mine".write(toFile: change.path, atomically: true, encoding: .utf8)
            #expect(throws: DreamChange.Failure.self) { try change.undo() }
            try change.text.write(toFile: change.path, atomically: true, encoding: .utf8)
            try change.undo()
            #expect(!FileManager.default.fileExists(atPath: root + "/.claude/skills/use-pnpm"))
        }
    }

    @Test func whatIsYoursToDoSavesNothing() throws {
        try withProject { root, memory in
            for kind in [DreamIdea.Kind.habit, .task] {
                let change = try DreamChange.apply(made(kind), root: root, memory: memory)
                #expect(change == nil)
            }
            let files = try FileManager.default.contentsOfDirectory(atPath: root)
            #expect(files.isEmpty)
        }
    }

    @Test func whatHoldsEverywhereGoesWhereEveryProjectReadsIt() {
        func target(_ kind: DreamIdea.Kind) -> String { DreamChange.target(kind, name: "x", root: DreamScope.everywhere, memory: "") }
        #expect(target(.rule) == HookInstaller.home + "/.claude/CLAUDE.md" && target(.skill) == HookInstaller.home + "/.claude/skills/x/SKILL.md")
    }

    @Test func whatWasTakenOutCanBePutBack() throws {
        try withProject { root, memory in
            try FileManager.default.createDirectory(atPath: memory, withIntermediateDirectories: true)
            let change = try #require(try DreamChange.apply(made(.memory), root: root, memory: memory))
            try change.undo()
            try change.redo()
            #expect(try String(contentsOfFile: change.path, encoding: .utf8) == change.text)
            #expect(try String(contentsOfFile: memory + "/MEMORY.md", encoding: .utf8) == change.index)
        }
    }

    @Test func aListThatCantBeReadIsLeftAloneAndNothingIsHalfSaved() throws {
        try withProject { root, memory in
            try FileManager.default.createDirectory(atPath: memory, withIntermediateDirectories: true)
            let list = URL(fileURLWithPath: memory + "/MEMORY.md"), other = Data([0x2D, 0x20, 0xE9, 0xFF, 0x0A])
            let change = try #require(try DreamChange.apply(made(.memory), root: root, memory: memory))
            try change.undo()
            try other.write(to: list)
            #expect(throws: (any Error).self) { try DreamChange.apply(made(.memory), root: root, memory: memory) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: memory) == ["MEMORY.md"])
            #expect(throws: (any Error).self) { try change.redo() }
            #expect(try Data(contentsOf: list) == other, "what it says isn't lost")
        }
    }

    @Test func aRulesFileInAnotherEncodingIsLeftAlone() throws {
        try withProject { root, memory in
            let file = URL(fileURLWithPath: root + "/CLAUDE.md"), latin = Data([0x63, 0x61, 0x66, 0xE9])
            try latin.write(to: file)
            #expect(throws: (any Error).self) { try DreamChange.apply(made(.rule), root: root, memory: memory) }
            #expect(try Data(contentsOf: file) == latin)
        }
    }

    @Test func aRuleOnTheLastLineOrWithWindowsLineEndsIsFound() throws {
        try withProject { root, memory in
            let file = root + "/CLAUDE.md"
            for text in ["- One\n- Use pnpm.", "- One\r\n- Use pnpm.\r\n"] {
                try text.write(toFile: file, atomically: true, encoding: .utf8)
                #expect(throws: DreamChange.Failure.self) { try DreamChange.apply(made(.rule), root: root, memory: memory) }
            }
            for text in ["- One\r\n", "# Rules\r\n", "# Rules", ""] {
                try text.write(toFile: file, atomically: true, encoding: .utf8)
                let change = try #require(try DreamChange.apply(made(.rule), root: root, memory: memory))
                #expect(!change.text.hasPrefix("\n\n") || text == "# Rules", "one line sets it apart")
                try change.undo()
                #expect(try String(contentsOfFile: file, encoding: .utf8) == text)
            }
        }
    }

    @Test func aRulesFileLinkedOutOfTheProjectHasToBeMarkdown() throws {
        try withProject { root, memory in
            let home = (root as NSString).deletingLastPathComponent, shell = home + "/.zshrc", shared = home + "/shared.md"
            for file in [shell, shared] { try "x\n".write(toFile: file, atomically: true, encoding: .utf8) }
            try FileManager.default.createSymbolicLink(atPath: root + "/CLAUDE.md", withDestinationPath: "../.zshrc")
            #expect(throws: DreamChange.Failure.self) { try DreamChange.apply(made(.rule), root: root, memory: memory) }
            #expect(try String(contentsOfFile: shell, encoding: .utf8) == "x\n")
            try FileManager.default.removeItem(atPath: root + "/CLAUDE.md")
            try FileManager.default.createSymbolicLink(atPath: root + "/CLAUDE.md", withDestinationPath: "../shared.md")
            _ = try DreamChange.apply(made(.rule), root: root, memory: memory)
            #expect(try String(contentsOfFile: shared, encoding: .utf8) == "x\n\n- Use pnpm.\n")
            // Inside the project it's the project's own business.
            try FileManager.default.removeItem(atPath: root + "/CLAUDE.md")
            try "- a\n".write(toFile: root + "/.rules", atomically: true, encoding: .utf8)
            try FileManager.default.createSymbolicLink(atPath: root + "/CLAUDE.md", withDestinationPath: ".rules")
            _ = try DreamChange.apply(made(.rule), root: root, memory: memory)
            #expect(try String(contentsOfFile: root + "/.rules", encoding: .utf8) == "- a\n- Use pnpm.\n")
        }
    }

    @Test func aTitleCantBreakASkillsHeader() throws {
        try withProject { root, memory in
            var idea = made(.skill)
            idea.title = #"Say "C:\new" \"#
            let change = try #require(try DreamChange.apply(idea, root: root, memory: memory))
            #expect(change.text.contains(#"description: "Say 'C:\\new' \\""# + "\n---"))
            idea.text = " \n\u{200B}"
            #expect(throws: DreamChange.Failure.self) { try DreamChange.apply(idea, root: root, memory: memory) }
        }
    }

    @Test func anEditedRulesFileKeepsWhatYouWroteAndAMissingOneIsFine() throws {
        try withProject { root, memory in
            let change = try #require(try DreamChange.apply(made(.rule), root: root, memory: memory))
            try "- Use yarn.\n".write(toFile: change.path, atomically: true, encoding: .utf8)
            #expect(throws: DreamChange.Failure.self) { try change.undo() }
            #expect(try String(contentsOfFile: change.path, encoding: .utf8) == "- Use yarn.\n")
            try FileManager.default.removeItem(atPath: change.path)
            try change.undo()
        }
    }
}
