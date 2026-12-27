import Foundation
import Testing

@testable import Ghostty

struct OrchestratorLiveTests {
    private func event(_ json: String) -> Data { Data(#"{"type":"stream_event","event":\#(json)}"#.utf8) }

    private func delta(_ partial: String) -> Data {
        let quoted = String(decoding: (try? JSONEncoder().encode(partial)) ?? Data(), as: UTF8.self)
        return event(#"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":\#(quoted)}}"#)
    }

    @Test func claudesReasoningShowsAsItIsWritten() {
        var live = OrchestratorLive()
        #expect(live.phase == .starting)
        live.take(event(#"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#), engine: .claude)
        #expect(live.phase == .thinking && live.text.isEmpty)
        live.take(event(#"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","name":"StructuredOutput","input":{}}}"#), engine: .claude)
        live.take(delta(#"{"thinking": "A is idle, so A gets the "#), engine: .claude)
        #expect(live.phase == .writing)
        #expect(live.text == "A is idle, so A gets the ")
        // An escape cut in two waits for its other half.
        live.take(delta(#"work.\"#), engine: .claude)
        #expect(live.text == "A is idle, so A gets the work.")
        live.take(delta(#"nB \"waits\".", "say": "Sent"#), engine: .claude)
        #expect(live.text == "A is idle, so A gets the work.\nB \"waits\".")
        #expect(live.phase == .deciding)
    }

    @Test func whatItSaysOnTheWayShowsUntilItsReasoningDoes() {
        var live = OrchestratorLive()
        live.take(event(#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#), engine: .claude)
        let changed = live.take(event(#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Looking at the tabs."}}"#), engine: .claude)
        #expect(changed && live.text == "Looking at the tabs." && live.phase == .writing)
        // Another tool's input isn't the answer.
        live.take(event(#"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","name":"send","input":{}}}"#), engine: .claude)
        let other = live.take(delta(#"{"thinking": "not this"#), engine: .claude)
        let noise = live.take(Data("not json".utf8), engine: .claude)
        let system = live.take(Data(#"{"type":"system"}"#.utf8), engine: .claude)
        #expect(!other && !noise && !system)
        #expect(live.text == "Looking at the tabs.")
    }

    @Test func codexGivesItsReasoningInPiecesAndItsAnswerWhole() {
        var live = OrchestratorLive()
        live.take(Data(#"{"type":"item.completed","item":{"type":"reasoning","text":"Checking who is free"}}"#.utf8), engine: .codex)
        #expect(live.phase == .thinking && live.text == "Checking who is free")
        live.take(Data(#"{"type":"item.completed","item":{"type":"agent_message","text":"{\"thinking\":\"A is free.\",\"say\":\"Sent\"}"}}"#.utf8), engine: .codex)
        #expect(live.phase == .deciding && live.text == "A is free.")
    }

    @Test func aHalfWrittenStringIsReadAsFarAsItGoes() {
        #expect(OrchestratorLive.partial("thinking", in: #"{"say": "x""#) == nil)
        let open = OrchestratorLive.partial("thinking", in: #"{"thinking":"café \u00"#)
        #expect(open?.text == "café " && open?.closed == false)
        let closed = OrchestratorLive.partial("thinking", in: #"{ "thinking" : "a\tb\\c", "say": "y"}"#)
        #expect(closed?.text == "a\tb\\c" && closed?.closed == true)
    }

    @Test func aLiveTurnAsksClaudeForAStreamOfWhatItWrites() {
        let live = HeadlessAgent.arguments(.claude, instructions: "i", schema: "{}", session: nil, live: true)
        #expect(live.contains("stream-json") && live.contains("--verbose") && live.contains("--include-partial-messages"))
        // The prompt still goes in as plain text unless there are pictures.
        #expect(!live.contains("--input-format"))
        let plain = HeadlessAgent.arguments(.claude, instructions: "i", schema: "{}", session: nil)
        #expect(!plain.contains("--include-partial-messages") && !plain.contains("--verbose"))
        let both = HeadlessAgent.arguments(.claude, instructions: "i", schema: "{}", session: nil, images: [URL(fileURLWithPath: "/tmp/a.png")], live: true)
        #expect(both.contains("--input-format") && both.filter { $0 == "--verbose" }.count == 1)
    }

    @Test func theAnswerOpensWithItsReasoningAndItIsKeptAsALine() throws {
        let schema = try #require(JSONSerialization.jsonObject(with: Data(OrchestratorPrompt.schema.utf8)) as? [String: Any])
        #expect((schema["required"] as? [String])?.first == "thinking")
        #expect(OrchestratorPrompt.instructions(for: .tabs).contains(#"Write "thinking" first"#))
        // An answer without it (an older conversation picked up again) still reads.
        let reply = try JSONDecoder().decode(OrchestratorReply.self, from: Data(#"{"say":"ok","actions":[],"done":true}"#.utf8))
        #expect(reply.thinking == nil)
        #expect(OrchestratorBrain.kind(named: OrchestratorBrain.name(of: .thought)) == .thought)
    }

    @Test func aWatchedRunGetsEachLineAndTheWholeOutput() async {
        let lines = OSAllocatedUnfairLockBox()
        let result = await withCheckedContinuation { (done: CheckedContinuation<AgentTools.Result, Never>) in
            DispatchQueue.global().async {
                done.resume(returning: HeadlessAgent.run(HeadlessAgent.Run(), tool: "/bin/sh", arguments: ["-c", "printf 'one\\ntwo\\nthree'"],
                                                         input: Data(), watch: { lines.add(String(decoding: $0, as: UTF8.self)) }))
            }
        }
        #expect(result.output == "one\ntwo\nthree")
        #expect(lines.all == ["one", "two"])
    }
}

private final class OSAllocatedUnfairLockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
