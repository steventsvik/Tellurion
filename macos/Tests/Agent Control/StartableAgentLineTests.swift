import Foundation
import Testing

@testable import Ghostty

struct StartableAgentLineTests {
    private let file = URL(fileURLWithPath: "/tmp/it's here/prompt.md")

    @Test func aShortPromptOfOneLineIsTypedAsItIs() throws {
        let claude = try #require(StartableAgent.named("claude"))
        var written: [String] = []
        let line = claude.line(starting: "  Fix the cart total  ") { written.append($0); return file }
        #expect(line == claude.line(prompt: "Fix the cart total"))
        #expect(written.isEmpty)
    }

    @Test func aLongPromptOrOneOfSeveralLinesIsReadFromAFile() throws {
        let claude = try #require(StartableAgent.named("claude"))
        var written: [String] = []
        let lines = claude.line(starting: "You are Scout.\nYour notes:\n- one") { written.append($0); return file }
        #expect(lines == " claude \"$(cat '/tmp/it'\\''s here/prompt.md')\"\n")
        #expect(written == ["You are Scout.\nYour notes:\n- one"])
        let long = String(repeating: "word ", count: 200)
        #expect(claude.line(starting: long) { _ in file } == lines)
        // None of the prompt is in what's typed, so no length cuts it short.
        #expect(!lines.contains("Scout"))
    }

    @Test func everyAgentTakesTheFileItsOwnWay() {
        let made = StartableAgent.all.map { $0.line(promptFile: URL(fileURLWithPath: "/tmp/p.md")) }
        #expect(made == [
            " claude \"$(cat '/tmp/p.md')\"\n",
            " codex \"$(cat '/tmp/p.md')\"\n",
            " hermes chat --query=\"$(cat '/tmp/p.md')\"\n",
            " opencode --prompt \"$(cat '/tmp/p.md')\"\n",
            " goose run -s --text=\"$(cat '/tmp/p.md')\"\n",
        ])
    }

    @Test func aPromptThatCannotBeSavedIsStillTyped() throws {
        let codex = try #require(StartableAgent.named("codex"))
        let line = codex.line(starting: "one\ntwo") { _ in nil }
        #expect(line == codex.line(prompt: "one\ntwo"))
        #expect(AgentLauncher.line(agent: "nobody", prompt: "anything") == nil)
    }
}
