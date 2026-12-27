import Foundation
import Testing
@testable import Ghostty

/// Going from one chat to another when the disk won't take it: nothing that was said is lost.
/// It writes to the test home, so it only runs where one is set.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil))
struct AgentChatKeepingTests {
    /// An agent with a chat open and `earlier` others put away.
    @MainActor
    private struct Stage {
        let chat: AgentChat
        let store: URL
        var shelf: URL { store.appendingPathComponent("chats") }
        var file: URL { store.appendingPathComponent("chat.json") }

        init(earlier: Int) throws {
            let task = ScheduledTask(name: "Scout", folder: "", prompt: "")
            store = AgentChat.store(for: task.id)
            let shelf = store.appendingPathComponent("chats")
            try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
            func stored(_ name: String, day: Int) throws -> Data {
                let said = AgentChatMessage(role: .you, text: name, date: Date(timeIntervalSinceReferenceDate: Double(day) * 86400))
                return try JSONEncoder().encode(AgentChat.Stored(session: name, messages: [said]))
            }
            for day in 0..<earlier { try stored("old \(day)", day: day).write(to: shelf.appendingPathComponent("\(day).json")) }
            try stored("open", day: 1000).write(to: store.appendingPathComponent("chat.json"))
            chat = AgentChat(task)
            chat.loadEarlier()
        }

        func allow(_ folder: URL, writing: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: writing ? 0o755 : 0o555], ofItemAtPath: folder.path)
        }

        /// What the chat's own file says was said.
        func kept() throws -> [String] {
            try JSONDecoder().decode(AgentChat.Stored.self, from: Data(contentsOf: file)).messages.map(\.text)
        }

        func end() {
            for folder in [store, shelf] { try? allow(folder, writing: true) }
            try? FileManager.default.removeItem(at: store)
        }
    }

    @Test func aChatThatCantBePutAwayStaysOpen() throws {
        let stage = try Stage(earlier: 1)
        defer { stage.end() }
        let chat = stage.chat, old = try #require(chat.earlier.first)
        try stage.allow(stage.shelf, writing: false)

        chat.clear()
        #expect(chat.messages.map(\.text) == ["open"])
        #expect(try stage.kept() == ["open"])
        #expect(chat.problem?.isEmpty == false)

        chat.problem = nil
        chat.resume(old)
        #expect(chat.messages.map(\.text) == ["open"])
        #expect(try stage.kept() == ["open"])
        #expect(FileManager.default.fileExists(atPath: old.url.path))
        #expect(chat.problem?.isEmpty == false)

        // Once there's room again both go through, and the message goes.
        try stage.allow(stage.shelf, writing: true)
        chat.resume(old)
        #expect(chat.messages.map(\.text) == ["old 0"] && chat.problem == nil)
        #expect(try stage.kept() == ["old 0"])
        #expect(chat.earlier.map(\.title) == ["open"])
    }

    @Test func anEarlierChatIsKeptUntilItIsTheOpenOne() throws {
        // A full shelf: making room on it mustn't cost a chat either.
        let stage = try Stage(earlier: AgentChat.shelved)
        defer { stage.end() }
        let chat = stage.chat, oldest = try #require(chat.earlier.last)
        try stage.allow(stage.store, writing: false)

        chat.resume(oldest)
        #expect(chat.messages.map(\.text) == ["open"])
        #expect(try stage.kept() == ["open"])
        #expect(FileManager.default.fileExists(atPath: oldest.url.path))
        #expect(AgentChat.earlier(in: stage.shelf).count == AgentChat.shelved)
        #expect(chat.problem?.isEmpty == false)

        chat.clear()
        #expect(chat.messages.map(\.text) == ["open"])
        #expect(AgentChat.earlier(in: stage.shelf).count == AgentChat.shelved)
    }

    @Test func anUnsentMessageThatWasntWrittenIsTriedAgain() throws {
        let stage = try Stage(earlier: 0)
        defer { stage.end() }
        stage.chat.draft = "Before you push"
        try stage.allow(stage.store, writing: false)
        stage.chat.keepDraft()
        #expect(stage.chat.problem?.isEmpty == false)
        try stage.allow(stage.store, writing: true)
        stage.chat.keepDraft()
        #expect(try JSONDecoder().decode(AgentChat.Stored.self, from: Data(contentsOf: stage.file)).draft == "Before you push")
        #expect(stage.chat.problem == nil)
    }
}
