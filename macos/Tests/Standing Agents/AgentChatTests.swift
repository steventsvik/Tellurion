import Foundation
import Testing

@testable import Ghostty

struct AgentChatTests {
    private func turn(_ engine: AgentChatEngine, _ lines: [String]) -> AgentChatTurn {
        var turn = AgentChatTurn()
        for line in lines { turn.take(Data(line.utf8), from: engine) }
        return turn
    }

    @Test func aClaudeCodeTurnIsReadAsItComes() {
        var turn = turn(.claude, [
            #"{"type":"system","subtype":"init","session_id":"s1"}"#,
            #"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"echo hi"}}]}}"#,
            #"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"t2","name":"Read","input":{"file_path":"/a/b/nope.txt"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":"missing"}]}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Bash printed"}}}"#,
        ])
        #expect(turn.session == "s1")
        #expect(turn.work.map(\.text) == ["Ran echo hi", "Read nope.txt"])
        #expect(turn.work.map(\.failed) == [false, true])
        #expect(turn.text == "Bash printed")
        #expect(!turn.finished)
        // The whole piece replaces what the deltas built, once.
        let whole = #"{"type":"assistant","message":{"id":"m2","content":[{"type":"text","text":"Bash printed hi; nope.txt is missing."}]}}"#
        turn.take(Data(whole.utf8), from: .claude)
        turn.take(Data(whole.utf8), from: .claude)
        turn.take(Data(#"{"type":"result","is_error":false,"result":"x","session_id":"s1","total_cost_usd":0.25,"permission_denials":[{"tool_name":"Edit"},{"tool_name":"Edit"}]}"#.utf8), from: .claude)
        #expect(turn.text == "Bash printed hi; nope.txt is missing.")
        #expect(turn.finished)
        #expect(turn.dollars == 0.25)
        #expect(turn.denied == ["Edit"])
        #expect(turn.failure == nil)
    }

    @Test func aFailedClaudeCodeTurnSaysWhy() {
        let turn = turn(.claude, [#"{"type":"result","is_error":true,"result":"Credit balance is too low","session_id":"s2"}"#, "not json", ""])
        #expect(turn.failure == "Credit balance is too low")
        #expect(turn.session == "s2")
    }

    @Test func aHermesTurnIsReadAsItComes() {
        let turn = turn(.hermes, [
            #"{"type":"system","subtype":"init","model":"x","session_id":""}"#,
            #"{"type":"text","text":"Looking. "}"#,
            #"{"type":"tool_use","name":"terminal","tool_call_id":"c1","input":{"command":"ls"}}"#,
            #"{"type":"tool_result","name":"terminal","tool_call_id":"c1","output":"no","is_error":true}"#,
            #"{"type":"text","text":"Nothing there."}"#,
            #"{"type":"result","session_id":"h9","exit_code":0,"text":"Looking. Nothing there."}"#,
        ])
        #expect(turn.session == "h9")
        #expect(turn.work.map(\.text) == ["Ran ls"])
        #expect(turn.work.first?.failed == true)
        #expect(turn.text == "Looking.\n\nNothing there.")
        #expect(turn.failure == nil)
        let failed = self.turn(.hermes, [#"{"type":"result","session_id":"h1","exit_code":1,"text":"","error":"No provider is set up"}"#])
        #expect(failed.failure == "No provider is set up")
    }

    @Test func notesForItsMemoryAreTakenOutOfTheReply() {
        let taken = AgentChatTurn.notes(in: "Done.\nREMEMBER: use pnpm\n```\nREMEMBER: not this one\n```\n  REMEMBER:   second  \nREMEMBER:\nREMEMBER: third\nREMEMBER: fourth")
        #expect(taken.notes == ["use pnpm", "second", "third"])
        #expect(taken.text == "Done.\n```\nREMEMBER: not this one\n```")
    }

    @Test func aToolCallIsOneLine() {
        #expect(AgentChatTurn.describe("Edit", ["file_path": "/x/y/Main.swift"]) == "Edited Main.swift")
        #expect(AgentChatTurn.describe("Grep", ["pattern": "TODO"]) == "Searched for TODO")
        #expect(AgentChatTurn.describe("Bash", ["command": "echo a\necho b"]).contains("\n") == false)
        #expect(AgentChatTurn.describe("mcp__linear__list", [:]) == "mcp__linear__list")
    }

    @Test func eachTurnsCommandLineSaysHowMuchItMayDo() {
        let looks = AgentChatEngine.claude.arguments(session: nil, profile: nil, access: .looks, intro: "You are Scout.")
        #expect(looks.contains("default") && !looks.contains("--resume") && looks.contains("You are Scout."))
        let full = AgentChatEngine.claude.arguments(session: "s1", profile: "reviewer; rm -rf", access: .full, intro: "i")
        #expect(full.contains("bypassPermissions") && full.suffix(2) == ["--resume", "s1"] && !full.contains("--agent"))
        let hermes = AgentChatEngine.hermes.arguments(session: "h1", profile: "work", access: .edits, intro: "i")
        #expect(hermes == ["-p", "work", "chat", "--query-file", "-", "--format", "stream-json", "--resume", "h1"])
        #expect(AgentChatEngine.hermes.arguments(session: nil, profile: nil, access: .full, intro: "i").contains("--yolo"))
        // Hermes reads who it is at the top of the first message only.
        #expect(String(bytes: AgentChatEngine.hermes.input("hi", session: nil, intro: "You are Moss."), encoding: .utf8) == "You are Moss.\n\nhi")
        #expect(String(bytes: AgentChatEngine.hermes.input("hi", session: "h1", intro: "You are Moss."), encoding: .utf8) == "hi")
        #expect(String(bytes: AgentChatEngine.claude.input("hi", session: nil, intro: "You are Moss."), encoding: .utf8) == "hi")
    }

    @Test func aReplyIsLaidOutAsMarkdown() {
        let blocks = AgentChatText.blocks(of: "## Runs\n\nFour passed.\nOne failed.\n- lint\n1. Wrap it\n\n```sh\nswiftlint\n# not a heading\n```\n---\nopen fence:\n```\ncode")
        #expect(blocks == [.heading("Runs", 2), .paragraph("Four passed.\nOne failed."), .item("•", "lint"), .item("1.", "Wrap it"),
                           .code("swiftlint\n# not a heading"), .rule, .paragraph("open fence:"), .code("code")])
    }

    @Test func theFolderIsListedFoldersFirstWithoutHiddenFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agent-chat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("skills"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["memory.md", "Purpose.md", ".secret", "chat.json"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let entries = AgentChatPanel.entries(in: folder)
        #expect(entries.map(\.url.lastPathComponent) == ["skills", "chat.json", "memory.md", "Purpose.md"])
        #expect(entries.map(\.isFolder) == [true, false, false, false])
        #expect(AgentChatPanel.entries(in: folder, limit: 2).count == 2)
        #expect(AgentChatPanel.entries(in: folder.appendingPathComponent("missing")).isEmpty)
    }

    @Test func howLongAgoFitsANarrowSidebar() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        #expect(StandingAgents.ago(now.addingTimeInterval(-20), now: now) == "now")
        #expect(StandingAgents.ago(now.addingTimeInterval(-5 * 60 - 3), now: now) == "5m")
        #expect(StandingAgents.ago(now.addingTimeInterval(-3 * 3600 - 59), now: now) == "3h")
        #expect(StandingAgents.ago(now.addingTimeInterval(-2 * 86400 - 5), now: now) == "2d")
        #expect(StandingAgents.ago(now.addingTimeInterval(30), now: now) == "now")
    }

    @Test func aPreviewIsPlainWords() {
        #expect(AgentChats.plain("## Last five runs\n\nFour passed. The one that **failed** is `lint`:\n- nothing else\n```\nls\n```\n---") ==
                "Last five runs Four passed. The one that failed is lint: nothing else ls")
        #expect(AgentChats.plain("> quoted\n* starred") == "quoted starred")
        #expect(AgentChats.plain(String(repeating: "word ", count: 80)).count <= 121)
        #expect(AgentChats.plain("") == "")
    }

    @Test func aProposalIsTakenOutOfTheReply() {
        let asked = AgentChatTurn.proposal(in: "I can do that.\nPROPOSE:  Weekdays   09:00 | Check CI and say what broke | briefly\n```\nPROPOSE: every 2 | not this\n```\nPROPOSE: every 6 | nor this second one")
        #expect(asked.when == "weekdays 09:00")
        #expect(asked.prompt == "Check CI and say what broke | briefly")
        #expect(asked.text == "I can do that.\n```\nPROPOSE: every 2 | not this\n```")
        #expect(AutomationProposal.problem(prompt: asked.prompt, when: asked.when) == nil)
        let none = AgentChatTurn.proposal(in: "Nothing to propose.")
        #expect(none.when == nil && none.text == "Nothing to propose.")
        // Half a proposal is taken out of the reply and is nothing AutomationProposal accepts.
        let half = AgentChatTurn.proposal(in: "PROPOSE: whenever")
        #expect(half.text.isEmpty && half.prompt == "")
        #expect(AutomationProposal.problem(prompt: half.prompt, when: half.when) != nil)
        #expect(AutomationProposal.problem(prompt: "x", when: AgentChatTurn.proposal(in: "PROPOSE: every 900 | x").when) != nil)
        #expect(AgentChatTurn.shown("Hi.\nREMEMBER: a\nPROPOSE: every 6 | b") == "Hi.")
    }

    @Test func aChatPutAwayCanBeFoundAgain() throws {
        let shelf = FileManager.default.temporaryDirectory.appendingPathComponent("agent-chats-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: shelf) }
        #expect(try AgentChat.shelve(AgentChat.Stored(), in: shelf) == nil)
        #expect(AgentChat.earlier(in: shelf).isEmpty)
        for day in 1...4 {
            let date = Date(timeIntervalSinceReferenceDate: Double(day) * 86400)
            let messages = [AgentChatMessage(role: .agent, text: "Hello.", date: date), AgentChatMessage(role: .you, text: "## Day \(day)\nmore", date: date)]
            #expect(try AgentChat.shelve(AgentChat.Stored(session: "s\(day)", messages: messages, dollars: 0.5), in: shelf) != nil)
        }
        AgentChat.trim(shelf, keep: 3)
        try Data("not a chat".utf8).write(to: shelf.appendingPathComponent("broken.json"))
        let found = AgentChat.earlier(in: shelf)
        // Newest first, the oldest dropped, each called by the first thing you said.
        #expect(found.map(\.title) == ["Day 4 more", "Day 3 more", "Day 2 more"])
        #expect(found.first?.count == 2)
        let stored = try JSONDecoder().decode(AgentChat.Stored.self, from: Data(contentsOf: #require(found.first).url))
        #expect(stored.session == "s4" && stored.dollars == 0.5)
        #expect(AgentChat.title(of: []) == "Chat")
        #expect(AgentChat.title(of: [AgentChatMessage(role: .agent, text: "Only me.")]) == "Only me.")
    }

    @Test func theProgramsThatChatInTheWindowComeFirst() {
        let offered = AgentChatPanel.engines(current: "claude", installed: []).map(\.id)
        #expect(Array(offered.prefix(2)) == ["claude", "hermes"])
        #expect(Set(offered).count == offered.count && offered.count == StartableAgent.all.count)
        let gemini = try? #require(ProtocolAgent.named("gemini"))
        #expect(AgentChatPanel.engines(current: "claude", installed: [gemini].compactMap { $0 }).last { $0.id != "codex" }?.id == "gemini")
        #expect(AgentChatPanel.engines(current: "gemini", installed: []).contains { $0.id == "gemini" })
        // The one it runs on now is never pushed down the list.
        #expect(AgentChatPanel.engines(current: "codex").prefix(3).map(\.id).contains("codex"))
    }

    @Test func aTurnsProgramGetsTheFlightRulesAndNoTerminal() {
        let environment = AgentChat.environment(inherited: ["TELLURION_TEST_HOME": "/tmp/h", "GHOSTTY_EXTREME_EVENT_TOKEN": "secret", "ANTHROPIC_API_KEY": "k"])
        #expect(environment["GHOSTTY_EXTREME_AGENT_EVENTS"] == "1")
        #expect(environment["TELLURION_NO_TERMINAL"] == "1")
        #expect(environment["TELLURION_TEST_HOME"] == "/tmp/h")
        #expect(AgentChat.environment(inherited: [:])["TELLURION_TEST_HOME"] == nil)
        // Nothing else of the app's own environment goes along.
        #expect(environment["GHOSTTY_EXTREME_EVENT_TOKEN"] == nil)
    }

    @Test func aChatsModelIsOneTheProgramKnows() {
        let chosen = AgentChatEngine.claude.arguments(session: "s1", profile: nil, access: .looks, intro: "i", model: "haiku")
        #expect(chosen.contains("--model") && chosen[chosen.firstIndex(of: "--model")! + 1] == "haiku")
        #expect(chosen.suffix(2) == ["--resume", "s1"])
        // Anything else is left out, whatever a stored file says.
        #expect(!AgentChatEngine.claude.arguments(session: nil, profile: nil, access: .looks, intro: "i", model: "haiku --dangerously").contains("--model"))
        #expect(!AgentChatEngine.claude.arguments(session: nil, profile: nil, access: .looks, intro: "i").contains("--model"))
        #expect(AgentChatEngine.hermes.models.isEmpty)
        #expect(!AgentChatEngine.hermes.arguments(session: nil, profile: nil, access: .looks, intro: "i", model: "haiku").contains("haiku"))
    }

    @Test func attachedFilesGoWithTheMessage() {
        let files = [URL(fileURLWithPath: "/tmp/a/one.txt"), URL(fileURLWithPath: "/tmp/a/two.txt"), URL(fileURLWithPath: "/tmp/b", isDirectory: true)]
        #expect(AgentChatTurn.message("Compare these.", files: files) == "Compare these.\n\nAttached files:\n- /tmp/a/one.txt\n- /tmp/a/two.txt\n- /tmp/b")
        #expect(AgentChatTurn.message("", files: [files[0]]) == "Attached file:\n- /tmp/a/one.txt")
        #expect(AgentChatTurn.message("Hi.", files: []) == "Hi.")
        #expect(AgentChatTurn.folders(of: files) == ["/tmp/a", "/tmp/b"])
        let many = (1...20).map { URL(fileURLWithPath: "/tmp/f\($0)/x") }
        #expect(AgentChatTurn.folders(of: many).count == AgentChatTurn.mostFiles)
        // Claude Code may read those folders; a folder's name is one argument whatever it is called.
        let arguments = AgentChatEngine.claude.arguments(session: "s", profile: nil, access: .looks, intro: "i", folders: ["/tmp/a", "/tmp/--weird name"])
        #expect(arguments.suffix(2) == ["--add-dir=/tmp/a", "--add-dir=/tmp/--weird name"])
        #expect(!AgentChatEngine.hermes.arguments(session: nil, profile: nil, access: .looks, intro: "i", folders: ["/tmp/a"]).contains { $0.contains("/tmp/a") })
    }

    @Test func theSidebarSaysWhenItAnsweredUnseen() {
        #expect(AgentChats.status(busy: true, showing: false, unread: true) == "Working")
        #expect(AgentChats.status(busy: false, showing: true, unread: true) == "In chat")
        #expect(AgentChats.status(busy: false, showing: false, unread: true) == "Replied")
        #expect(AgentChats.status(busy: false, showing: false, unread: false) == nil)
    }

    @Test func anAgentsMenuOffersOnlyWhatItCanDo() {
        var plain = ScheduledTask(name: "Scout", folder: "", prompt: "")
        plain.enabled = false
        plain.character = AgentCharacter.scout.rawValue
        #expect(AgentRowMenu.items(for: plain, inPane: false, talked: false) == [.chat, .divider, .page, .copyPath, .showFolder])
        #expect(AgentRowMenu.items(for: plain, inPane: true, talked: true).prefix(3) == [.chat, .newChat, .terminalChat])
        #expect(!AgentRowMenu.items(for: plain, inPane: true, talked: false).contains(.newChat))
        plain.agent = "gemini"
        #expect(!AgentRowMenu.items(for: plain, inPane: true, talked: true).contains(.terminalChat))
        #expect(StandingAgents.panePrompt(for: plain, purpose: "x", memory: "").contains("the user is asked in the app"))
        var scheduled = ScheduledTask(name: "Scout", folder: "/tmp/a", prompt: "Check CI.")
        #expect(StandingAgents.panePrompt(for: scheduled, purpose: "x", memory: "").contains("You can't stop to ask"))
        scheduled.enabled = true
        scheduled.character = AgentCharacter.scout.rawValue
        #expect(AgentRowMenu.items(for: scheduled, inPane: false, talked: false).contains(.pause))
        scheduled.enabled = false
        let off = AgentRowMenu.items(for: scheduled, inPane: false, talked: false)
        #expect(off.contains(.resume) && off.contains(.runNow) && !off.contains(.pause))
    }

    @Test func aReplyThatStoppedShortCanBeAskedAgain() {
        let asked = AgentChatMessage(role: .you, text: "Check CI.")
        var failed = AgentChatMessage(role: .agent, text: "")
        failed.problem = "Stopped."
        #expect(AgentChat.canRetry([asked, failed], busy: false))
        #expect(!AgentChat.canRetry([asked, failed], busy: true))
        #expect(!AgentChat.canRetry([asked, AgentChatMessage(role: .agent, text: "All green.")], busy: false))
        // Not for the chat's own opening turn, which nobody asked, nor over a proposal that was kept.
        #expect(!AgentChat.canRetry([failed], busy: false))
        failed.proposal = UUID()
        #expect(!AgentChat.canRetry([asked, failed], busy: false))
        #expect(!AgentChat.canRetry([], busy: false))
    }

    @Test func anEmptyChatOffersThingsToSay() {
        var own = ScheduledTask(name: "Scout", folder: "", prompt: "")
        own.character = AgentCharacter.scout.rawValue
        #expect(AgentChat.starters(for: own, purpose: "", remembers: false) == ["What can you help me with?", "What would be worth doing on a schedule?"])
        #expect(AgentChat.starters(for: own, purpose: "", remembers: true).last == "What do you remember so far?")
        var scheduled = ScheduledTask(name: "Scout", folder: "/tmp/shop", prompt: "Check CI.")
        scheduled.character = AgentCharacter.scout.rawValue
        let offered = AgentChat.starters(for: scheduled, purpose: AgentTemplate.ciWatcher.purpose + "\n", remembers: true)
        // Its template's first job leads, and there are never more than three.
        #expect(offered == [AgentTemplate.ciWatcher.first, "Look around shop and tell me what needs attention.", "What did your last runs find?"])
    }

    @Test func whatYouWriteMeanwhileWaitsAsOneMessage() {
        #expect(AgentChat.queued(nil, adding: "  And the tests?  ") == "And the tests?")
        #expect(AgentChat.queued("And the tests?", adding: "Also lint.") == "And the tests?\n\nAlso lint.")
        #expect(AgentChat.queued("And the tests?", adding: "  ") == "And the tests?")
        #expect(AgentChat.queued(nil, adding: "") == nil)
    }

    @Test func aReplysTablesAndQuotesAreLaidOut() {
        let blocks = AgentChatText.blocks(of: "Runs:\n| Run | Result |\n|:---|---:|\n| lint | **failed** |\n| test | passed\nAfter.\n> first\n> second\n\n|\n```\n| not | a table |\n```")
        #expect(blocks == [.paragraph("Runs:"), .table([["Run", "Result"], ["lint", "**failed**"], ["test", "passed"]]), .paragraph("After."),
                           .quote("first\nsecond"), .paragraph("|"), .code("| not | a table |")])
        // An empty cell keeps its place.
        #expect(AgentChatText.blocks(of: "| a |  | c |") == [.table([["a", "", "c"]])])
    }

    @Test func theChatButtonSaysWhereTheChatOpens() {
        #expect(StandingAgents.chatButton(inWindow: true, open: true, name: "Scout").help.contains("in the window"))
        #expect(StandingAgents.chatButton(inWindow: true, open: false).title == "Chat")
        #expect(StandingAgents.chatButton(inWindow: false, open: true).title == "Go to Chat")
        #expect(StandingAgents.chatButton(inWindow: false, open: false, name: "Scout").help.contains("in a terminal"))
    }

    @Test func anAnswerIsAnnouncedOnlyWhenYouAreElsewhere() {
        #expect(AgentChat.announces(unread: true, appActive: false, stopped: false, testing: false))
        #expect(!AgentChat.announces(unread: true, appActive: true, stopped: false, testing: false))
        #expect(!AgentChat.announces(unread: false, appActive: false, stopped: false, testing: false))
        #expect(!AgentChat.announces(unread: true, appActive: false, stopped: true, testing: false))
        // A test copy never puts anything on the screen.
        #expect(!AgentChat.announces(unread: true, appActive: false, stopped: false, testing: true))
    }

    @Test func anUnsentMessageIsStoredOnlyWhenThereIsOne() {
        #expect(AgentChat.keptDraft("  \n ") == nil)
        #expect(AgentChat.keptDraft("Before you push, check the") == "Before you push, check the")
        #expect(AgentChat.keptDraft(String(repeating: "a", count: 30_000))?.count == 20_000)
    }

    @Test func anEmptiedMessageBoxIsWrittenDownToo() {
        // The file holds a draft and the box is now empty: that is a change to write.
        #expect(AgentChat.draftChanged("", saved: "Before you push"))
        #expect(AgentChat.draftChanged("Before you push, check", saved: "Before you push"))
        #expect(!AgentChat.draftChanged("  ", saved: nil))
        #expect(!AgentChat.draftChanged("Before you push", saved: "Before you push"))
    }

    @Test func aChatIsKeptOutOfTheAgentsOwnFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chat-store-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let folder = root.appendingPathComponent("agents/scout-1234", isDirectory: true)
        let store = AgentChat.store(for: id, root: root)
        #expect(!store.path.hasPrefix(folder.path) && store.path.hasPrefix(root.path))

        // What 2.5.0 kept in the agent's folder is brought over, without the access it claimed.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("chats"), withIntermediateDirectories: true)
        let old = AgentChat.Stored(session: "s1", messages: [AgentChatMessage(role: .you, text: "hello")], access: .full, dollars: 1.5)
        try JSONEncoder().encode(old).write(to: folder.appendingPathComponent("chat.json"))
        try JSONEncoder().encode(old).write(to: folder.appendingPathComponent("chats/20261201-100000-abc123.json"))
        AgentChat.bringOver(from: folder, to: store)
        let moved = try JSONDecoder().decode(AgentChat.Stored.self, from: Data(contentsOf: store.appendingPathComponent("chat.json")))
        #expect(moved.session == "s1" && moved.messages.count == 1 && moved.dollars == 1.5 && moved.access == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("chat.json").path))
        #expect(AgentChat.earlier(in: store.appendingPathComponent("chats")).count == 1)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("chats").path))

        // A file written there afterwards is never read: the chat that is kept stays.
        try JSONEncoder().encode(AgentChat.Stored(session: "forged", access: .full)).write(to: folder.appendingPathComponent("chat.json"))
        AgentChat.bringOver(from: folder, to: store)
        let kept = try JSONDecoder().decode(AgentChat.Stored.self, from: Data(contentsOf: store.appendingPathComponent("chat.json")))
        #expect(kept.session == "s1" && kept.access == nil)
    }

    @Test func aLinkedChatFileIsNotBroughtOver() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chat-link-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("agents/scout", isDirectory: true), elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try JSONEncoder().encode(AgentChat.Stored(session: "s9")).write(to: elsewhere.appendingPathComponent("chat.json"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("chat.json"), withDestinationURL: elsewhere.appendingPathComponent("chat.json"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("chats"), withDestinationURL: elsewhere)
        let store = AgentChat.store(for: UUID(), root: root)
        AgentChat.bringOver(from: folder, to: store)
        #expect(!FileManager.default.fileExists(atPath: store.path))
        #expect(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("chat.json").path))
    }

    @Test func onlyAPlainSessionNameReachesTheProgram() {
        for name in ["s1", "0f2c9a1e-7b3d-4c55-9a51-2f6f0d3b8e11", "20260504_001730_f62833", "test-session-1"] {
            #expect(AgentChatEngine.isSession(name))
        }
        for name in ["", "--dangerously-skip-permissions", "-p", "a b", "a\nb", "a;b", "s1/../x", String(repeating: "a", count: 201)] {
            #expect(!AgentChatEngine.isSession(name))
        }
        let odd = AgentChatEngine.claude.arguments(session: "--add-dir=/", profile: nil, access: .looks, intro: "i")
        #expect(!odd.contains("--resume") && !odd.contains("--add-dir=/"))
        #expect(!AgentChatEngine.hermes.arguments(session: "--yolo", profile: nil, access: .looks, intro: "i").contains("--yolo"))
    }

    @Test func aTurnSaysWhenALineChangedWhatItShows() {
        var turn = AgentChatTurn()
        func take(_ line: String) -> Bool {
            let before = turn.revision
            turn.take(Data(line.utf8), from: .claude)
            return turn.revision != before
        }
        #expect(!take(#"{"type":"system","session_id":"s1"}"#))
        #expect(take(#"{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"Hel"}}}"#))
        #expect(!take(#"{"type":"stream_event","event":{"delta":{"type":"text_delta","text":""}}}"#))
        #expect(take(#"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/a/b.txt"}}]}}"#))
        #expect(take(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true}]}}"#))
        #expect(!take(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true}]}}"#))
        #expect(!take("not json"))
        #expect(take(#"{"type":"result","result":"Hello"}"#))
    }

    @Test func aReplysLinksOnlyOpenWebPages() {
        for link in ["https://example.com/a", "http://localhost:3000", "HTTPS://EXAMPLE.COM", "mailto:someone@example.com"] {
            #expect(AgentChatText.mayOpen(URL(string: link)!))
        }
        for link in ["file:///tmp/run.command", "x-apple.systempreferences:com.apple.preference.security", "ssh://host", "javascript:alert(1)", "tel:1"] {
            #expect(!AgentChatText.mayOpen(URL(string: link)!))
        }
    }
}
