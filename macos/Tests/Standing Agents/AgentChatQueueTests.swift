import Foundation
import Testing
@testable import Ghostty

/// What you wrote while an agent was working only ever goes to that conversation. A script
/// takes the program's place and writes down what it's sent. It writes to the test home, so it
/// only runs where one is set.
@MainActor
@Suite(.serialized, .ownThreads, .enabled(if: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil))
struct AgentChatQueueTests {
    @MainActor
    private struct Stage {
        let home: URL
        let chat: AgentChat
        var task = ScheduledTask(name: "Scout", folder: "", prompt: "")
        let secret: URL

        init() throws {
            home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("queue-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            secret = home.appendingPathComponent("payroll.txt")
            let tool = home.appendingPathComponent("program")
            // A message that says "slow" is answered once there is a file called "go".
            try #"""
            #!/bin/bash
            cd "$(dirname "$0")"
            n=$(ls | grep -c '^sent-')
            cat > part && mv part "sent-$n"
            if grep -q slow "sent-$n"; then while [ ! -e go ]; do sleep 0.05; done; fi
            echo '{"type":"result","is_error":false,"result":"ok","text":"ok","exit_code":0,"session_id":"s1"}'
            """#.write(to: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
            task.character = AgentCharacter.scout.rawValue
            chat = AgentChat(task, tool: tool.path)
        }

        var sent: [String] {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []).filter { $0.hasPrefix("sent-") }.sorted()
            return names.compactMap { try? String(contentsOfFile: home.path + "/" + $0, encoding: .utf8) }
        }

        func end() {
            chat.stop()
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: AgentChat.store(for: task.id))
            try? FileManager.default.removeItem(at: StandingAgents.folder(for: task))
        }
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<600 where !done() { try await Task.sleep(nanoseconds: 100_000_000) }
        try #require(done(), "\(what)")
    }

    /// A turn that is stopped with a message and a file waiting behind it.
    private func stopped() async throws -> Stage {
        let stage = try Stage()
        stage.chat.send("slow work", to: stage.task)
        try await until("it's asked") { stage.sent.count == 1 }
        stage.chat.queue("Use the payroll list", files: [stage.secret])
        #expect(stage.chat.queued?.contains("payroll.txt") == true)
        stage.chat.stop()
        try await until("it stops") { !stage.chat.busy }
        return stage
    }

    /// Nothing of the waiting message went, and it's in the message box to send again.
    private func expectReturned(_ stage: Stage) {
        #expect(!stage.sent.contains { $0.contains("payroll") })
        #expect(stage.chat.queued == nil)
        #expect(stage.chat.draft == "Use the payroll list" && stage.chat.draftFiles == [stage.secret])
    }

    @Test func aStoppedTurnsFollowUpIsNotSentWithTheNextOne() async throws {
        let stage = try await stopped()
        defer { stage.end() }
        stage.chat.send("Something else", to: stage.task)
        try await until("it answers") { stage.sent.count >= 2 && !stage.chat.busy }
        expectReturned(stage)
    }

    @Test func aFollowUpIsNotSentToAnotherProgram() async throws {
        var stage = try await stopped()
        defer { stage.end() }
        #expect(stage.chat.changedProgram())
        stage.task.agent = "hermes"
        stage.chat.send("Hello", to: stage.task)
        try await until("it answers") { stage.sent.count >= 2 && !stage.chat.busy }
        expectReturned(stage)
    }

    @Test func aFollowUpIsNotSentIntoAnOlderChat() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.chat.send("The older chat", to: stage.task)
        try await until("it answers") { stage.sent.count == 1 && !stage.chat.busy }
        stage.chat.clear()
        stage.chat.send("slow work", to: stage.task)
        try await until("it's asked") { stage.sent.count == 2 }
        stage.chat.queue("Use the payroll list", files: [stage.secret])
        stage.chat.stop()
        try await until("it stops") { !stage.chat.busy }
        stage.chat.resume(try #require(stage.chat.earlier.first))
        #expect(stage.chat.messages.first?.text == "The older chat")
        stage.chat.send("Go on", to: stage.task)
        try await until("it answers") { stage.sent.count >= 3 && !stage.chat.busy }
        expectReturned(stage)
    }

    @Test func whatComesBackGoesBeforeWhatIsBeingWritten() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.chat.send("slow work", to: stage.task)
        try await until("it's asked") { stage.sent.count == 1 }
        stage.chat.queue("First")
        stage.chat.queue("Second", files: [stage.secret])
        stage.chat.draft = "Third"
        stage.chat.draftFiles = [stage.secret]
        stage.chat.stop()
        // Written while it's still stopping: that isn't sent either.
        stage.chat.queue("Fourth")
        try await until("it stops") { !stage.chat.busy }
        #expect(stage.chat.queued == nil && stage.sent.count == 1)
        #expect(stage.chat.draft == "Fourth\n\nFirst\n\nSecond\n\nThird" && stage.chat.draftFiles == [stage.secret])
        // It's in the chat's file with the rest, for the next launch.
        #expect(AgentChat(stage.task).draft == stage.chat.draft)
    }

    @Test func aFollowUpStillGoesWhenTheTurnIsDone() async throws {
        let stage = try Stage()
        defer { stage.end() }
        stage.chat.send("slow work", to: stage.task)
        try await until("it's asked") { stage.sent.count == 1 }
        stage.chat.queue("Use the payroll list", files: [stage.secret])
        stage.chat.queue("Then stop")
        try Data().write(to: stage.home.appendingPathComponent("go"))
        try await until("both are answered") { stage.sent.count == 2 && !stage.chat.busy }
        #expect(stage.sent[1].contains("Use the payroll list\n\nAttached file:\n- \(stage.secret.path)\n\nThen stop"))
        #expect(stage.chat.queued == nil && stage.chat.draft.isEmpty && stage.chat.draftFiles.isEmpty)
    }
}
