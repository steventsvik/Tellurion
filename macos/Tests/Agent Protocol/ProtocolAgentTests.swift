import Foundation
import Testing
@testable import Ghostty

/// The agents, what they ask, and whole turns with a small program in an agent's place.
struct ProtocolAgentTests {
    private func ask(_ kind: String, _ paths: [String] = [], input: [String: Any] = [:], options: [[String: Any]]? = nil) throws -> ProtocolAsk {
        try #require(ProtocolAsk(id: 1, call: ["kind": kind, "title": "t", "locations": paths.map { ["path": $0] }, "rawInput": input],
                                 options: options ?? [["optionId": "y", "kind": "allow_once"], ["optionId": "a", "kind": "allow_always"], ["optionId": "n", "kind": "reject_once"]]))
    }

    private func withFolder(_ work: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("acp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("p/.git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder)
    }

    // MARK: What is let through

    @Test func onlyWhatStaysInTheFolderIsCovered() throws {
        try withFolder { home in
            let p = home.path + "/p"
            try "x".write(toFile: home.path + "/secret", atomically: true, encoding: .utf8)
            try FileManager.default.createSymbolicLink(atPath: p + "/link", withDestinationPath: home.path)
            try FileManager.default.createSymbolicLink(atPath: p + "/dangling", withDestinationPath: home.path + "/new")
            func covered(_ kind: String, _ paths: [String], _ access: AgentChatEngine.Access = .edits) throws -> Bool { try ask(kind, paths).isCovered(by: access, folder: p) }
            #expect(try covered("edit", [p + "/a/new.txt"]) && covered("edit", ["b.txt"]) && covered("read", [p]))
            for path in [home.path + "/secret", p + "/../secret", p + "/link/secret", p + "/dangling", p + "/.git/hooks/pre-commit", p + "/.GIT/config", "/etc/hosts", p + "x/a"] {
                #expect(try !covered("edit", [path]), "\(path)")
            }
            #expect(try !covered("edit", [p + "/a", "/etc/hosts"]) && !covered("edit", []))
            #expect(try !covered("edit", [p + "/a"], .looks) && covered("read", [p + "/a"], .looks) && !covered("read", ["/etc/hosts"], .looks))
            for kind in ["execute", "delete", "move", "fetch", "other", "nonsense"] { #expect(try !covered(kind, [p + "/a"])) }
            #expect(try covered("execute", [], .full))
            #expect(try ask("read", [home.path + "/secret"]).isCovered(by: .looks, folder: p, readable: [home.path]))
            // Only an "always" to say yes with: that is yours to give, and never given for you.
            #expect(try !ask("edit", [p + "/a"], options: [["optionId": "a", "kind": "allow_always"]]).isCovered(by: .full, folder: p))
        }
    }

    @Test func aQuestionShowsWhatItIsFor() throws {
        #expect(try ask("execute", input: ["command": "rm -rf build"]).detail == "rm -rf build")
        #expect(try ask("execute", input: ["command": ["git", "push"]]).detail == "git push")
        #expect(try ask("execute", input: ["command": "echo \u{202E}hi"]).detail == "echo hi", "nothing hidden in it")
        let long = try #require(try ask("execute", input: ["command": String(repeating: "a", count: 5000) + "; rm x"]).detail)
        #expect(long.hasSuffix("and 1006 more characters"))
        #expect(try ask("other").detail == "t", "with nothing else to go by, its own words")
        func goose(_ tool: String, from: String = "developer", _ input: [String: Any]) -> [String: Any] {
            ["kind": "other", "title": "t", "rawInput": input, "_meta": ["goose": ["toolCall": ["toolName": tool, "extensionName": from]]]]
        }
        #expect(ProtocolAsk.kind(of: goose("shell", ["command": "ls"])) == .execute && AgentChatTurn.describe(call: goose("shell", ["command": "ls"])) == "Ran ls")
        #expect(ProtocolAsk.kind(of: goose("write", ["path": "a"])) == .edit && ProtocolAsk.kind(of: goose("write", from: "other", ["path": "a"])) == .other)
        let edit = try #require(ProtocolAsk(id: 1, call: ["kind": "edit", "content": [["type": "diff", "path": "/p/a.txt", "oldText": "one\ntwo\nthree", "newText": "one\n2\nthree"]]], options: []))
        #expect(edit.title == "Change a.txt" && edit.detail == "/p/a.txt\n- two\n+ 2" && edit.allow == nil)
    }

    @Test func eachAgentSaysWhatItsAccessMeans() throws {
        let opencode = try #require(ProtocolAgent.named("opencode")), gemini = try #require(ProtocolAgent.named("gemini"))
        #expect(opencode.environment(.looks)["OPENCODE_CONFIG_CONTENT"]?.contains(#""edit":"ask""#) == true && opencode.environment(.full).isEmpty)
        for access in [AgentChatEngine.Access.looks, .edits] {
            for (name, value) in opencode.environment(access) { #expect((try? JSONSerialization.jsonObject(with: Data(value.utf8))) != nil, "\(name)") }
        }
        #expect(gemini.detail(.looks).contains("can't make it ask") && opencode.detail(.looks).contains("Asks you here before"))
        #expect(Set(ProtocolAgent.all.map(\.id)).count == ProtocolAgent.all.count)
        for agent in ProtocolAgent.all { #expect(AgentChatEngine(rawValue: agent.id)?.rawValue == agent.id) }
        #expect(AgentChatEngine(rawValue: "codex") == nil)
    }

    @Test func anAgentThatOnlyChatsCantRunByItself() throws {
        var agent = ScheduledTask(name: "Scout", folder: "", prompt: "")
        agent.character = "scout"
        agent.agent = "gemini"
        #expect(agent.problem == nil)
        func again(_ task: ScheduledTask) throws -> String { try JSONDecoder().decode(ScheduledTask.self, from: JSONEncoder().encode(task)).agent }
        #expect(try again(agent) == "gemini", "still what you picked after a restart")
        var plain = agent
        plain.character = nil
        #expect(try again(plain) == "claude")
        agent.prompt = "Look around"
        agent.folder = "/p"
        #expect(agent.problem?.contains("Gemini CLI can chat") == true)
        agent.character = nil
        #expect(agent.problem == "Choose an agent.")
    }

    // MARK: Whole turns

    /// Speaks the agent's side. `plan` picks what it does.
    private static let script = #"""
    import json, sys, os
    plan = sys.argv[1]
    def send(o): sys.stdout.write(json.dumps({"jsonrpc": "2.0", **o}) + "\n"); sys.stdout.flush()
    def note(line): open(os.path.join(os.getcwd(), "log"), "a").write(line + "\n")
    def update(u, s="s1"): send({"method": "session/update", "params": {"sessionId": s, "update": u}})
    def say(t, m="m1", s="s1"): update({"sessionUpdate": "agent_message_chunk", "messageId": m, "content": {"type": "text", "text": t}}, s)
    def read():
        line = sys.stdin.readline()
        if not line: sys.exit(0)
        return json.loads(line)
    if plan == "quits": sys.stderr.write("no key found\n"); sys.exit(3)
    print("a line that is no message")
    while True:
        m = read(); k = m.get("method"); i = m.get("id"); note(k or "reply")
        if k == "initialize":
            send({"id": i, "result": {"protocolVersion": 9 if plan == "new" else 1, "agentCapabilities": {"loadSession": True}}})
        elif k in ("session/new", "session/load"):
            if plan == "signedout": send({"id": i, "error": {"code": -32000, "message": "Authentication required"}}); continue
            if k == "session/load":
                if m["params"]["sessionId"] == "gone": send({"id": i, "error": {"code": -32002, "message": "not found"}}); continue
                say("an old answer", "old", m["params"]["sessionId"]); update({"sessionUpdate": "tool_call", "toolCallId": "c1", "kind": "execute", "status": "failed"}, m["params"]["sessionId"])
            r = {"modes": {"currentModeId": "auto", "availableModes": [{"id": "auto", "name": "a"}] + ([] if plan == "nomode" else [{"id": "approve", "name": "b"}])},
                 "configOptions": [{"id": "model", "category": "model", "type": "select", "currentValue": "x", "options": [{"value": "x", "name": "X"}, {"name": "G", "options": [{"value": "y", "name": "Y"}]}]}]}
            if k == "session/new": r["sessionId"] = "s1"
            send({"id": i, "result": r})
        elif k in ("session/set_mode", "session/set_config_option"):
            note(str(m["params"].get("modeId") or m["params"].get("value"))); send({"id": i, "result": {}})
        elif k == "session/prompt":
            note(m["params"]["prompt"][0]["text"])
            say("Let me "); say("look."); say("not ours", "m1", "other")
            update({"sessionUpdate": "tool_call", "toolCallId": "c1", "title": "shell", "kind": "execute", "status": "pending", "rawInput": {}})
            update({"sessionUpdate": "tool_call_update", "toolCallId": "c1", "rawInput": {"command": "make all"}})
            if plan != "plain":
                send({"id": "fs", "method": "fs/read_text_file", "params": {}}); note("fs " + str(read()["error"]["code"]))
                send({"id": "q", "method": "session/request_permission", "params": {"sessionId": "s1", "toolCall": {"toolCallId": "c1"},
                      "options": [{"optionId": "y", "kind": "allow_once", "name": "Yes"}, {"optionId": "n", "kind": "reject_once", "name": "No"}]}})
                r = read()
                while "method" in r: note(r["method"]); r = read()
                o = r["result"]["outcome"]; note("answer " + o.get("optionId", o["outcome"]))
                if plan == "stubborn":
                    import time; time.sleep(600)
                if o["outcome"] == "cancelled": send({"id": i, "result": {"stopReason": "cancelled"}}); continue
                update({"sessionUpdate": "tool_call_update", "toolCallId": "c1", "status": "completed" if o["optionId"] == "y" else "failed"})
            say("Done.", "m2")
            update({"sessionUpdate": "usage_update", "used": 1, "size": 2, "cost": {"amount": 0.5, "currency": "USD"}})
            send({"id": i, "result": {"stopReason": "end_turn"}})
    """#

    private struct Went {
        var turn: AgentChatTurn
        var error: String?
        var log: [String]
        var models: [AgentChatModel]
        var asks: [ProtocolAsk]
    }

    private func go(_ plan: String, asking: ProtocolAgent.Asking = .itsOwn, session: String? = nil, access: AgentChatEngine.Access = .looks, model: String? = nil,
                    spent: Double = 0, answer: @escaping (ProtocolConnection, ProtocolAsk) -> Void = { $0.answer($1.id, allow: true) }) throws -> Went {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("acp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("agent.py")
        try Self.script.write(to: script, atomically: true, encoding: .utf8)
        let agent = ProtocolAgent(id: "t", title: "Tester", binary: "t", arguments: ["-u", script.path, plan], asking: asking, signIn: "tester login")
        var connection: ProtocolConnection?
        var went = Went(turn: AgentChatTurn(), log: [], models: [], asks: [])
        let result = ProtocolTurn.run(agent, tool: "/usr/bin/python3", ask: .init(text: "Hello", intro: "You are T.", session: session, access: access, model: model, folder: folder.path, spent: spent),
                                      events: .init(started: { connection = $0 }, models: { went.models = $0 }, asked: { ask in
                                          went.asks.append(ask)
                                          if let connection { answer(connection, ask) }
                                      }))
        went.turn = result.turn
        went.error = result.error
        went.log = ((try? String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        return went
    }

    @Test func aTurnIsReadAndItsQuestionAnswered() throws {
        let went = try go("asks", spent: 0.2)
        #expect(went.error == nil && went.turn.text == "Let me look.\n\nDone." && went.turn.session == "s1" && went.turn.finished)
        #expect(went.turn.work.map(\.text) == ["Ran make all"] && !went.turn.work[0].failed)
        #expect(went.asks.map(\.title) == ["Run a command"] && went.asks[0].detail == "make all", "what was said of the call before the question")
        #expect(went.log.contains("answer y") && went.log.contains("fs -32601") && went.log.contains("You are T."))
        #expect(went.models.map(\.id) == ["x", "y"] && abs((went.turn.dollars ?? 0) - 0.3) < 0.0001)
    }

    @Test func aNoIsANo() throws {
        let went = try go("asks") { $0.answer($1.id, allow: false) }
        #expect(went.log.contains("answer n") && went.turn.work[0].failed && went.error == nil && went.turn.failure == nil)
        // One that ends the turn over it says why it is silent.
        var turn = AgentChatTurn()
        turn.end("cancelled", agent: "Tester", refused: true)
        #expect(turn.failure?.contains("didn't allow") == true)
        turn = AgentChatTurn()
        turn.end("cancelled", agent: "Tester")
        #expect(turn.failure == nil)
    }

    @Test func stoppingCancelsWhatItAsked() throws {
        let went = try go("asks") { connection, _ in connection.cancel() }
        #expect(went.log.contains("answer cancelled") && went.turn.finished)
        // One that won't stop is stopped, long before it would have ended (a busy machine takes its time).
        let begun = Date()
        let stubborn = try go("stubborn") { connection, _ in connection.cancel() }
        #expect(Date().timeIntervalSince(begun) < 120 && stubborn.error != nil)
    }

    @Test func fullAccessNeverAsks() throws {
        let went = try go("asks", asking: .mode("approve"), access: .full)
        #expect(went.asks.isEmpty && went.log.contains("answer y") && !went.log.contains("approve"))
    }

    @Test func itIsPutInItsAskingModeOrDoesntRun() throws {
        #expect(try go("plain", asking: .mode("approve")).log.contains("approve"))
        let went = try go("nomode", asking: .mode("approve"))
        #expect(went.error?.contains("can't be made to ask") == true && !went.log.contains("session/prompt"))
    }

    @Test func aConversationIsPickedUpWithoutBeingToldAgain() throws {
        let went = try go("plain", session: "s1")
        #expect(went.turn.text == "Let me look.\n\nDone." && went.log.contains("Hello") && !went.log.contains("You are T."))
        #expect(!went.turn.work[0].failed, "an id used again isn't the old call")
        let gone = try go("plain", session: "gone")
        #expect(gone.turn.forgot && gone.turn.session == "s1" && gone.error == nil && gone.log.contains("You are T."))
    }

    @Test func aModelIsChosenFromWhatItOffers() throws {
        #expect(try go("plain", model: "y").log.contains("y"))
        #expect(try !go("plain", model: "x").log.contains("session/set_config_option"))
        #expect(try go("plain", model: "z").error?.contains("no longer offers z") == true)
    }

    @Test func whatGoesWrongIsSaid() throws {
        #expect(try go("signedout").error == "Tester isn't signed in. Run `tester login` in a terminal, then try again.")
        #expect(try go("quits").error == "Tester: no key found")
        #expect(try go("new").error?.contains("newer protocol") == true)
    }
}
