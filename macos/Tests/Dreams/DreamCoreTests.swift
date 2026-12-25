import Foundation
import Testing
@testable import Ghostty

struct DreamCoreTests {
    private let past = Date(timeIntervalSince1970: 0)

    private func line(_ value: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), as: UTF8.self)
    }

    private func you(_ text: String, _ more: [String: Any] = [:]) -> String {
        line(["type": "user", "timestamp": "2026-12-20T10:00:00.000Z", "message": ["content": text]].merging(more) { $1 })
    }

    private func agent(_ text: String) -> String {
        line(["type": "assistant", "timestamp": "2026-12-20T10:00:00.000Z", "message": ["content": [["type": "text", "text": text]]]])
    }

    private func command(_ id: String, _ command: String, error: String) -> [String] {
        [line(["type": "assistant", "message": ["content": [["type": "tool_use", "id": id, "name": "Bash", "input": ["command": command]]]]]),
         line(["type": "user", "timestamp": "2026-12-20T10:00:00Z", "message": ["content": [["type": "tool_result", "tool_use_id": id, "is_error": true, "content": error]]]])]
    }

    private func read(_ lines: [String], agent: String = "claude", session: String = "s", since: Date? = nil) -> DreamMoments.Reading {
        DreamMoments.read(Data(lines.joined(separator: "\n").utf8), agent: agent, session: session, since: since ?? past)
    }

    // MARK: Moments

    @Test func aCorrectionComesWithWhatItAnswers() {
        let reading = read([you("Add a button"), agent("Done, I used npm."), you("No, always use pnpm here")])
        let moments = DreamMoments.moments(in: reading)
        #expect(moments.map(\.kind) == [.correction])
        #expect(moments[0].id == "m1" && moments[0].text == "No, always use pnpm here" && moments[0].before == "Done, I used npm.")
    }

    @Test(arguments: ["Add a search box", "Can you explain how this works?", "Nobody uses this page", "note the time", "Now ship it"])
    func anOrdinaryRequestIsNoCorrection(_ text: String) {
        #expect(!DreamMoments.isCorrection(.init(text: text, before: "Done.", date: past, session: "s")))
    }

    @Test func whatYouDidntTypeIsLeftOut() {
        let reading = read([
            agent("Hi"), you("<command-name>/clear</command-name>"), you("no, meta", ["isMeta": true]), you("no, a sub-agent", ["isSidechain": true]),
            you("[Request interrupted by user]"), you("This session is being continued from a previous one"), "not json", "",
        ])
        #expect(reading.prompts.isEmpty)
        #expect(read([you("Old one")], since: Date(timeIntervalSince1970: 4_000_000_000)).prompts.isEmpty)
    }

    @Test func aCommandCountsOnceItKeepsFailing() {
        let twice = read(command("1", "make", error: "x") + command("2", "make", error: "x"))
        #expect(DreamMoments.moments(in: twice).isEmpty)
        let often = read((1...3).flatMap { command("\($0)", "make   all\n# \($0)", error: "x") })
        let moments = DreamMoments.moments(in: often)
        #expect(moments.map(\.kind) == [.failing] && moments[0].times == 3)
        let scripts = read((1...3).flatMap { command("\($0)", "python3 - <<'E'\nprint(\($0))\nE", error: "x") })
        #expect(DreamMoments.moments(in: scripts).isEmpty, "different scripts start with the same line")
        let declined = read((1...3).flatMap { command("\($0)", "make", error: "The user doesn't want to proceed with this tool use.") })
        #expect(DreamMoments.moments(in: declined).isEmpty)
    }

    @Test func askingAgainCountsAcrossSessionsOnly() {
        let ask = "Write release notes from the merged pull requests"
        func reading(_ sessions: [String], _ text: (Int) -> String) -> DreamMoments.Reading {
            .init(prompts: sessions.enumerated().map { .init(text: text($0.offset), date: past, session: $0.element) })
        }
        #expect(DreamMoments.moments(in: reading(["a", "b", "c"]) { "\(ask) \(["please", "now", "today"][$0])" }).map(\.kind) == [.repeated])
        #expect(DreamMoments.moments(in: reading(["a", "a", "a"]) { _ in ask }).isEmpty)
        // A schedule sends the very same long text.
        #expect(DreamMoments.moments(in: reading(["a", "b", "c"]) { _ in String(repeating: ask + " ", count: 6) }).isEmpty)
    }

    @Test func codexSessionsAreReadToo() {
        func event(_ type: String, _ text: String) -> String {
            line(["type": "event_msg", "timestamp": "2026-12-20T10:00:00Z", "payload": ["type": type, "message": text]])
        }
        let reading = read([event("user_message", "Fix it"), event("agent_message", "Fixed."), event("user_message", "That's wrong, use tabs")], agent: "codex")
        #expect(DreamMoments.moments(in: reading).map(\.text) == ["That's wrong, use tabs"])
    }

    @Test func credentialsAreTakenOut() {
        let moments = DreamMoments.moments(in: read([agent("ok"), you("No, use API_KEY=sk-ant-REDACTED")]))
        #expect(moments.count == 1 && !moments[0].text.contains("abcdefghij0123456789"))
    }

    @Test func onlyTheProjectsOwnSessionsCount() {
        #expect(DreamMoments.belongs("/work/shop/web", to: "/work/shop") && DreamMoments.belongs("/work/shop", to: "/work/shop"))
        #expect(!DreamMoments.belongs("/work/shop2", to: "/work/shop") && !DreamMoments.belongs("/work", to: "/work/shop"))
    }

    // MARK: Ideas

    private let moments = [DreamMoment(id: "m1", kind: .correction, text: "use pnpm", date: Date(timeIntervalSince1970: 0))]

    private func answer(_ json: String, ideas: [DreamIdea] = []) -> (new: [DreamIdea], again: [UUID: [DreamMoment]])? {
        DreamAnswer.read(Data(json.utf8), moments: moments, ideas: ideas)
    }

    private func idea(_ kind: String = "rule", title: String = "Use pnpm", text: String = "Use pnpm.", moments: String = #"["m1"]"#) -> String {
        #"{"kind":"\#(kind)","title":"\#(title)","why":"w","name":"Use PNPM!","text":"\#(text)","moments":\#(moments)}"#
    }

    @Test func anIdeaNeedsRealMomentsBehindIt() throws {
        let found = try #require(answer(#"{"ideas":[\#(idea()),\#(idea(title: "Invented", moments: #"["m9"]"#)),\#(idea(title: "None", moments: "[]"))],"again":[]}"#))
        #expect(found.new.map(\.title) == ["Use pnpm"] && found.new[0].name == "use-pnpm" && found.new[0].moments == moments)
    }

    @Test func whatCantBeSavedOrIsKnownIsDropped() throws {
        let old = DreamIdea(kind: .rule, title: "use PNPM", why: "", name: "x", text: "x", moments: moments, state: .dismissed)
        #expect(try #require(answer(#"{"ideas":[\#(idea())],"again":[]}"#, ideas: [old])).new.isEmpty)
        #expect(try #require(answer(#"{"ideas":[\#(idea("virus")),\#(idea(text: " "))],"again":[]}"#)).new.isEmpty)
        #expect(answer("nonsense") == nil && answer("{}") == nil)
        let hidden = try #require(answer(#"{"ideas":[\#(idea(text: "Use\\u202E pnpm.\\nAnd run rm"))],"again":[]}"#))
        #expect(hidden.new.first?.text == "Use pnpm. And run rm", "a rule is one line, with nothing hidden in it")
    }

    @Test func aProblemThatCameBackIsPutToItsIdea() throws {
        let old = DreamIdea(kind: .rule, title: "Old", why: "", name: "x", text: "x", moments: moments, state: .accepted)
        let found = try #require(answer(#"{"ideas":[],"again":[{"idea":"a1","moments":["m1"]},{"idea":"a7","moments":["m1"]}]}"#, ideas: [old]))
        #expect(found.again == [old.id: moments])
        #expect(DreamAnswer.prompt(moments, known: ["Fact"], ideas: [old]).contains("a1: Old"))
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
            let change = try DreamChange.apply(made(.memory), root: root, memory: memory)
            #expect(change.path == memory + "/use-pnpm.md")
            #expect(try String(contentsOfFile: change.path, encoding: .utf8).hasSuffix("---\n\nUse pnpm.\n"))
            #expect(try String(contentsOfFile: memory + "/MEMORY.md", encoding: .utf8) == "- [Old](old.md)\n- [Use 'pnpm' (here)](use-pnpm.md)\n")
            let second = try DreamChange.apply(made(.memory), root: root, memory: memory)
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
            let change = try DreamChange.apply(made(.rule), root: root, memory: memory)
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
            let change = try DreamChange.apply(made(.rule), root: root, memory: memory)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: root + "/CLAUDE.md") == "AGENTS.md")
            #expect(try String(contentsOfFile: root + "/AGENTS.md", encoding: .utf8) == "- One\n- Use pnpm.\n")
            try change.undo()
            #expect(try String(contentsOfFile: root + "/AGENTS.md", encoding: .utf8) == "- One\n")
        }
    }

    @Test func anEditedSkillIsYours() throws {
        try withProject { root, memory in
            let change = try DreamChange.apply(made(.skill), root: root, memory: memory)
            #expect(change.path == root + "/.claude/skills/use-pnpm/SKILL.md")
            try "mine".write(toFile: change.path, atomically: true, encoding: .utf8)
            #expect(throws: DreamChange.Failure.self) { try change.undo() }
            try change.text.write(toFile: change.path, atomically: true, encoding: .utf8)
            try change.undo()
            #expect(!FileManager.default.fileExists(atPath: root + "/.claude/skills/use-pnpm"))
        }
    }
}
