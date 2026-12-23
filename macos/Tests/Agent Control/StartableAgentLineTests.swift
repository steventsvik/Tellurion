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

    @Test func anAgentAskedToAskFirstIsStartedInItsAskingMode() throws {
        let file = URL(fileURLWithPath: "/tmp/p.md")
        let claude = try #require(StartableAgent.named("claude")?.askingFirst())
        #expect(claude.line(promptFile: file) == " command claude --permission-mode default \"$(cat '/tmp/p.md')\"\n")
        #expect(claude.line(prompt: "Fix it") == " command claude --permission-mode default 'Fix it'\n")
        let codex = try #require(StartableAgent.named("codex")?.askingFirst())
        #expect(codex.line(promptFile: file) == " 'codex' --sandbox read-only --ask-for-approval on-request \"$(cat '/tmp/p.md')\"\n")
        #expect(try AgentLauncher.askingLine(agent: "claude", prompt: " Fix it\n", write: { $0 == "Fix it" ? file : nil }).get()
            == claude.line(promptFile: file))
        // Nothing that skips asking is ever part of such a line.
        for line in [claude.line(prompt: "x"), codex.line(prompt: "x")] {
            for skipping in ["bypass", "dangerously", "never", "auto", "acceptEdits", "dontAsk"] { #expect(!line.contains(skipping)) }
        }
    }

    @Test func anAliasCannotChangeHowAnAgentIsAskedToAskFirst() throws {
        // The line runs in the person's shell: an alias of the agent's name must not reach it.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ask-first-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for id in ["claude", "codex"] {
            let program = folder.appendingPathComponent(id)
            try Data("#!/bin/sh\nprintf '%s ' \"$@\"\n".utf8).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
            let line = try #require(StartableAgent.named(id)?.askingFirst()).line(prompt: "Fix it")
            let script = "setopt aliases\nPATH=\(AgentTools.shellQuote(folder.path)):$PATH\nalias \(id)='\(id) --skip-approvals'\neval \(AgentTools.shellQuote(line))"
            let shell = Process()
            shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
            shell.arguments = ["-f", "-c", script]
            let output = Pipe()
            shell.standardOutput = output
            try shell.run()
            let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            shell.waitUntilExit()
            #expect(printed.contains("Fix it") && !printed.contains("--skip-approvals"))
        }
    }

    @Test func anAgentWithNoAskingModeIsNotStartedWhenAskedToAskFirst() {
        let saved = URL(fileURLWithPath: "/tmp/p.md")
        for id in ["hermes", "opencode", "goose"] {
            #expect(StartableAgent.named(id)?.askingFirst() == nil)
            #expect(throws: AgentLauncher.Refusal.self) { try AgentLauncher.askingLine(agent: id, prompt: "Fix it", write: { _ in saved }).get() }
            // As before when nobody asked for it.
            #expect(AgentLauncher.line(agent: id, prompt: "Fix it") != nil)
        }
        #expect(throws: AgentLauncher.Refusal.self) { try AgentLauncher.askingLine(agent: "nobody", prompt: "Fix it", write: { _ in saved }).get() }
    }

    @Test func aPromptThatCannotBeSavedIsNeverTypedWhenAskedToAskFirst() {
        for prompt in ["Fix it", "one\ntwo", String(repeating: "'; id; '", count: 400)] {
            #expect(throws: AgentLauncher.Refusal.self) { try AgentLauncher.askingLine(agent: "claude", prompt: prompt, write: { _ in nil }).get() }
        }
    }
}
