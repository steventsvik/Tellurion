import Foundation
import Testing
@testable import Ghostty

/// The other end misbehaving: what it writes, what it never reads, and how it goes.
@Suite(.ownThreads) struct ProtocolConnectionTests {
    // MARK: Lines

    @Test func linesAreCutHoweverTheyCome() {
        var lines = ProtocolLines(limit: 10)
        func all() -> [String] {
            var found: [String] = []
            while let line = lines.next() { found.append(String(decoding: line, as: UTF8.self)) }
            return found
        }
        #expect(all().isEmpty)
        lines.add(Array("one\ntwo\n\nthr".utf8))
        #expect(all() == ["one", "two", ""] && lines.held == 3)
        for byte in "ee\n".utf8 { lines.add([byte]) }
        #expect(all() == ["three"] && lines.held == 0)
        lines.add(Array("0123456789\n".utf8))
        #expect(all() == ["0123456789"], "as long as it may be")
        lines.add([0xFF, 0xFE, 0x0A])
        #expect(all().count == 1, "what isn't text is still a line")
    }

    @Test func aLineTooLongIsPassedOverWhole() {
        var lines = ProtocolLines(limit: 10)
        for _ in 0..<100 {
            lines.add(Array("xxxxxxx".utf8))
            #expect(lines.next() == nil && lines.held <= 17)
        }
        // Its end isn't a message of its own.
        lines.add(Array("{\"id\":1}\nnext\n".utf8))
        #expect(lines.next() == Data("next".utf8) && lines.next() == nil)
        lines.add(Array("0123456789a\nb\n".utf8))
        #expect(lines.next() == Data("b".utf8))
    }

    // MARK: Whole programs

    private static let start = #"""
    import json, sys, os, time
    def send(o): sys.stdout.write(json.dumps({"jsonrpc": "2.0", **o}) + "\n"); sys.stdout.flush()
    def read(): return json.loads(sys.stdin.readline() or sys.exit(0))
    def ask(i, call): send({"id": i, "method": "session/request_permission", "params": {"sessionId": "s", "toolCall": call,
        "options": [{"optionId": "y", "kind": "allow_once"}, {"optionId": "n", "kind": "reject_once"}]}})

    """#

    /// Runs `script` in an agent's place and hands over the connection and its folder.
    private func with(_ script: String, _ work: (ProtocolConnection, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("acp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let connection = try ProtocolConnection(tool: "/usr/bin/python3", arguments: ["-u", "-c", Self.start + script], folder: folder.path,
                                                environment: ["PATH": "/usr/bin:/bin"])
        defer { connection.end() }
        try work(connection, folder)
    }

    private func isGone(_ pid: pid_t, within seconds: TimeInterval = 20) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while kill(pid, 0) == 0 {
            if Date() > until { return false }
            usleep(20_000)
        }
        return true
    }

    private func pid(in folder: URL) -> pid_t? {
        (try? String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    @Test func whatIsNoMessageIsPassedOver() throws {
        try with(#"""
        read()
        sys.stdout.buffer.write(b'\xff\xfe\n[1,2]\n"x"\n{\n\n{"id":77,"result":{}}\n{"method":3}\n{"method":"session/update","params":[]}\n'); sys.stdout.flush()
        send({"id": 1, "result": {"ok": 1}})
        """#) { connection, _ in
            let reply = try connection.call("a", [:])
            #expect(reply["ok"] as? Int == 1)
        }
    }

    @Test func aLastMessageWithoutItsLinesEndCounts() throws {
        try with(#"read(); sys.stdout.write('{"id":1,"result":{"ok":1}}')"#) { connection, _ in
            let reply = try connection.call("a", [:])
            #expect(reply["ok"] as? Int == 1)
            #expect(throws: ProtocolConnection.Failure.self) { try connection.call("b", [:]) }
        }
    }

    @Test func oneThatNeverAnswersIsGivenUpOn() throws {
        try with("time.sleep(600)") { connection, _ in
            let failure = #expect(throws: ProtocolConnection.Failure.self) { try connection.call("a", [:], limit: 0.3) }
            #expect(failure?.message == "It took too long to start.")
        }
        // Not even when it never stops talking.
        try with(#"while True: send({"method": "session/update", "params": {"update": {}}})"#) { connection, _ in
            #expect(throws: ProtocolConnection.Failure.self) { try connection.call("a", [:], limit: 0.3) }
        }
    }

    @Test func oneThatNeverReadsHoldsNobodyUp() throws {
        try with("time.sleep(600)") { connection, _ in
            connection.works(on: "s")
            let begun = Date()
            let long = String(repeating: "x", count: 4_000_000)
            #expect(throws: ProtocolConnection.Failure.self) { try connection.call("a", ["text": long], limit: 0.2) }
            _ = connection.wasRefused
            connection.answer(1, allow: true)
            connection.cancel()
            connection.end()
            #expect(Date().timeIntervalSince(begun) < 5)
        }
    }

    @Test func aHelperHoldingTheOutputOpenIsntWaitedFor() throws {
        try with(#"""
        import subprocess
        p = subprocess.Popen(["/bin/sleep", "600"]); open("pid", "w").write(str(p.pid))
        read(); sys.exit(0)
        """#) { connection, folder in
            #expect(throws: ProtocolConnection.Failure.self) { try connection.call("a", [:], limit: nil) }
            if let helper = pid(in: folder) { kill(helper, SIGKILL) }
        }
    }

    @Test func stoppingEndsTheCommandsItRuns() throws {
        for atOnce in [true, false] {
            try with(#"""
            import subprocess, signal
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            p = subprocess.Popen(["/bin/sleep", "600"]); open("pid", "w").write(str(p.pid))
            read(); send({"id": 1, "result": {}}); time.sleep(600)
            """#) { connection, folder in
                _ = try connection.call("a", [:])
                let command = try #require(pid(in: folder))
                if !atOnce { connection.works(on: "s") }
                connection.cancel(atOnce: atOnce)
                #expect(isGone(command))
                #expect(throws: ProtocolConnection.Failure.self) { try connection.call("b", [:], limit: nil) }
            }
        }
    }

    @Test func everyQuestionGetsOneAnswerAndNoneIsYesByItself() throws {
        // The same id twice, a list for an id, no id at all, and a request it can't know.
        try with(#"""
        read()
        ask("q", {"kind": "execute"}); ask("q", {"kind": "execute"}); ask([1], {"kind": "execute"})
        send({"method": "session/request_permission", "params": {}})
        send({"id": "t", "method": "terminal/create", "params": {"command": "ls"}})
        send({"id": "w", "method": "fs/write_text_file", "params": {"path": "/tmp/x", "content": "x"}})
        got = [read() for _ in range(5)]
        send({"id": 1, "result": {"got": [[str(g["id"]), g["result"]["outcome"].get("optionId", "cancelled") if "result" in g else g["error"]["code"]] for g in got]}})
        """#) { connection, _ in
            var seen: [Int] = []
            connection.asked = { ask in
                seen.append(ask.id)
                connection.answer(ask.id, allow: ask.id == 1)
                // A second answer, and one to nothing, say nothing.
                connection.answer(ask.id, allow: true)
                connection.answer(99, allow: true)
            }
            let got = try connection.call("a", [:])["got"] as? [[Any]] ?? []
            #expect(seen == [1, 2, 3])
            #expect(got.map { "\($0[0]) \($0[1])" } == ["q y", "q n", "[1] n", "t -32601", "w -32601"])
        }
    }

    @Test func moreQuestionsThanAnyoneCouldReadAreTurnedDown() throws {
        try with(#"""
        read()
        for i in range(60): ask(i, {"kind": "execute"})
        got = [read() for _ in range(10)]
        send({"id": 1, "result": {"no": all(g["result"]["outcome"]["outcome"] == "cancelled" for g in got)}})
        """#) { connection, _ in
            var asked = 0
            connection.asked = { _ in asked += 1 }
            let reply = try connection.call("a", [:])
            #expect(reply["no"] as? Bool == true && asked == ProtocolConnection.mostWaiting)
        }
        // One after another there is no end to them: a long turn isn't cut off.
        try with(#"""
        read(); yes = 0
        for i in range(300): ask(i, {"kind": "execute"}); yes += read()["result"]["outcome"].get("optionId") == "y"
        send({"id": 1, "result": {"yes": yes}})
        """#) { connection, _ in
            connection.asked = { connection.answer($0.id, allow: true) }
            let reply = try connection.call("a", [:])
            #expect(reply["yes"] as? Int == 300)
        }
    }

    @Test func aQuestionAfterStoppingIsTurnedDown() throws {
        try with(#"""
        read(); read(); ask("q", {"kind": "execute"})
        send({"id": 1, "result": read()["result"]["outcome"]})
        """#) { connection, _ in
            connection.asked = { _ in Issue.record("asked after it was stopped") }
            connection.works(on: "s")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { connection.cancel() }
            let reply = try connection.call("a", [:])
            #expect(reply["outcome"] as? String == "cancelled")
        }
    }

    @Test func whatCallsGaveBackIsntKept() throws {
        try with(#"""
        read()
        def up(u): send({"method": "session/update", "params": {"sessionId": "s", "update": u}})
        up({"sessionUpdate": "tool_call", "toolCallId": "c", "kind": "read", "rawInput": {"path": "a"}})
        up({"sessionUpdate": "tool_call_update", "toolCallId": "c", "title": None, "rawOutput": "x" * 1000, "content": [{"type": "content", "content": {"type": "text", "text": "x"}}, {"type": "diff", "path": "b", "newText": "n"}]})
        for i in range(2100): up({"sessionUpdate": "tool_call", "toolCallId": "n" + str(i), "kind": "other"})
        send({"id": 1, "result": {}})
        """#) { connection, _ in
            var kept: [String: Any] = [:]
            var most = 0
            connection.updated = { _, update in
                if update["toolCallId"] as? String == "c" { kept = connection.calls["c"] ?? [:] }
                most = max(most, connection.calls.count)
            }
            _ = try connection.call("a", [:])
            #expect(kept["rawOutput"] == nil && kept["title"] == nil && (kept["content"] as? [Any])?.count == 1 && kept["rawInput"] != nil)
            #expect(most == 2000 && connection.calls["n2099"] != nil)
        }
    }

    @Test func aProgramThatIsntThereIsSaid() {
        #expect(throws: (any Error).self) {
            try ProtocolConnection(tool: "/nowhere/agent", arguments: [], folder: "/tmp", environment: [:])
        }
        let agent = ProtocolAgent(id: "t", title: "Tester", binary: "t", arguments: [])
        func error(_ tool: String, in folder: String) -> String? {
            ProtocolTurn.run(agent, tool: tool, ask: .init(text: "x", intro: "", access: .looks, folder: folder), events: .init()).error
        }
        #expect(error("/usr/bin/true", in: "/nowhere") == "The agent's folder is gone.")
        #expect(error("bin/agent", in: "/tmp") == "Tester isn't installed.", "never looked for in the project")
        #expect(error("/nowhere/agent", in: "/tmp")?.contains("couldn't be started") == true)
        #expect(error("/usr/bin/true", in: "/tmp") == "Tester: It stopped without an answer.")
    }

    /// What was written just before a long silence is shown during it.
    @Test func theLastWordsBeforeASilenceAreShown() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("acp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = Self.start + #"""
        send({"id": read()["id"], "result": {"protocolVersion": 1}}); send({"id": read()["id"], "result": {"sessionId": "s"}})
        i = read()["id"]
        for word in ["a", "b", "c", "d"]: send({"method": "session/update", "params": {"sessionId": "s", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": word}}}})
        time.sleep(2)
        send({"id": i, "result": {"stopReason": "end_turn"}})
        """#
        let agent = ProtocolAgent(id: "t", title: "Tester", binary: "t", arguments: ["-u", "-c", script])
        var shown: [String] = []
        let result = ProtocolTurn.run(agent, tool: "/usr/bin/python3", ask: .init(text: "x", intro: "", access: .looks, folder: folder.path),
                                      events: .init(progress: { shown.append($0.text) }))
        #expect(result.error == nil && shown.last == "abcd" && shown.count <= 3)
    }

    @Test func aLongReplyIsShownLessOftenAndHasAnEnd() {
        #expect(AgentChatTurn.pause(size: 0) < AgentChatTurn.pause(size: 50_000) && AgentChatTurn.pause(size: 50_000) < AgentChatTurn.pause(size: 200_000))
        var turn = AgentChatTurn()
        func chunk(_ text: String) { turn.take(["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": text]], call: [:], spent: 0) }
        chunk(String(repeating: "x", count: AgentChatTurn.textLimit * 2))
        chunk("more")
        #expect(turn.size == AgentChatTurn.textLimit)
        let before = turn.revision
        turn.take(["sessionUpdate": "tool_call", "toolCallId": String(repeating: "c", count: 501)], call: [:], spent: 0)
        turn.take(["sessionUpdate": "usage_update", "cost": ["amount": 1e300, "currency": "USD"]], call: [:], spent: 0)
        turn.take(["sessionUpdate": 4], call: [:], spent: 0)
        #expect(turn.revision == before && turn.work.isEmpty && turn.dollars == nil)
    }
}
