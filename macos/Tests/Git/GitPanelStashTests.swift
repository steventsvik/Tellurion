import Foundation
import Testing
@testable import Ghostty

/// The Git panel acts on the stash you picked, whatever another terminal did to the list since.
@MainActor @Suite(.ownThreads) struct GitPanelStashTests {
    /// Its git runs off the main thread, as the app's own does.
    private struct Repo {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gitpanel-" + UUID().uuidString)

        @concurrent init() async throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await git("init", "-q")
            try await git("config", "user.name", "t")
            try await git("config", "user.email", "t@example.com")
            try await git("config", "commit.gpgsign", "false")
            try write("a.txt", "one\n")
            try write("b.txt", "one\n")
            try await git("add", ".")
            try await git("commit", "-q", "-m", "one")
            // On no branch: the panel asks GitHub about the one you're on.
            try await git("checkout", "-q", "--detach")
        }

        func write(_ file: String, _ text: String) throws {
            try text.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }

        func read(_ file: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) }

        @discardableResult @concurrent func git(_ args: String...) async throws -> String {
            let result = AgentTools.git(args, in: folder.path)
            try #require(result.ok, "git \(args): \(result.error)")
            return result.output
        }

        func stash(_ file: String, _ name: String) async throws {
            try write(file, name + "\n")
            try await git("stash", "push", "-q", "-m", name)
        }

        func stashes() async throws -> [String] {
            try await git("stash", "list", "--format=%s").split(separator: "\n").map { String($0.split(separator: " ").last ?? "") }
        }

        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    private func holds(_ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(60)
        while !condition() {
            if Date() > end { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// The panel, with the list it read when "mine" was the only stash; "theirs" came after.
    private func panel(_ repo: Repo) async throws -> (GitPanelModel, GitPanelModel.Stash) {
        try await repo.stash("a.txt", "mine")
        let model = GitPanelModel(root: repo.folder.path)
        model.load()
        #expect(await holds { model.loaded })
        let mine = try #require(model.stashes.first)
        try await repo.stash("b.txt", "theirs")
        return (model, mine)
    }

    @Test func aStashThatMovedIsNotDropped() async throws {
        let repo = try await Repo()
        defer { repo.remove() }
        let (model, mine) = try await panel(repo)
        model.drop(mine)
        #expect(await holds { model.error != nil || model.notice != nil })
        #expect(try await repo.stashes() == ["theirs", "mine"])
        #expect(model.error?.contains("changed") == true && model.notice == nil)
        // The list is read again, and what's picked from it is what's dropped.
        #expect(await holds { model.stashes.count == 2 })
        let again = try #require(model.stashes.last)
        #expect(again.id != mine.id && model.stashes.allSatisfy { $0.id != mine.id })
        model.drop(again)
        #expect(await holds { model.notice != nil })
        #expect(try await repo.stashes() == ["theirs"])
    }

    @Test func aStashThatMovedIsNotPopped() async throws {
        let repo = try await Repo()
        defer { repo.remove() }
        let (model, mine) = try await panel(repo)
        model.pop(mine)
        #expect(await holds { model.error != nil || model.notice != nil })
        #expect(try await repo.stashes() == ["theirs", "mine"])
        #expect(try repo.read("a.txt") == "one\n" && repo.read("b.txt") == "one\n")
        #expect(model.error?.contains("changed") == true)
        #expect(await holds { model.stashes.count == 2 })
        model.pop(try #require(model.stashes.last))
        #expect(await holds { model.notice != nil })
        #expect(try await repo.stashes() == ["theirs"] && repo.read("a.txt") == "mine\n")
    }

    @Test func applyingTakesTheStashThatWasPicked() async throws {
        let repo = try await Repo()
        defer { repo.remove() }
        let (model, mine) = try await panel(repo)
        model.apply(mine)
        #expect(await holds { model.error != nil || model.notice != nil })
        #expect(try repo.read("a.txt") == "mine\n" && repo.read("b.txt") == "one\n")
        #expect(try await repo.stashes() == ["theirs", "mine"])
    }
}
