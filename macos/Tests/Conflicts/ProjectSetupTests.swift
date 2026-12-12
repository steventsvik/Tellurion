import Foundation
import Testing
@testable import Ghostty

struct ProjectSetupTests {
    @Test func pathsStayInsideTheRepository() {
        #expect(ProjectSetup.isSafe(".env"))
        #expect(ProjectSetup.isSafe("apps/web/.env.local"))
        #expect(!ProjectSetup.isSafe("../secrets"))
        #expect(!ProjectSetup.isSafe("a/../../b"))
        #expect(!ProjectSetup.isSafe("/etc/passwd"))
        #expect(!ProjectSetup.isSafe("~/.ssh/id_ed25519"))
        #expect(!ProjectSetup.isSafe(".git/config"))
        #expect(!ProjectSetup.isSafe("a//b"))
        #expect(!ProjectSetup.isSafe(""))
    }

    /// The Mac's disk doesn't tell `.GIT` from `.git`, and text can hide what it says.
    @Test func gitsFolderUnderAnotherSpellingAndHiddenCharactersAreRefused() {
        #expect(!ProjectSetup.isSafe(".GIT/config"))
        #expect(!ProjectSetup.isSafe("sub/.Git/hooks/pre-commit"))
        #expect(!ProjectSetup.isSafe(".g\u{200C}it/config"))
        #expect(!ProjectSetup.isSafe("a\u{202E}b"))
        #expect(ProjectSetup.isSafe(".github/workflows"))
        #expect(ProjectSetup.isSafe("docs/.gitkeep"))
        #expect(ProjectSetup.isSafe("données/été.env"))
    }

    /// The card shows the command for the user to judge: it must read as what will run.
    @Test func aCommandThatCouldReadAsAnotherIsRefused() {
        #expect(ProjectSetup.command("npm install") == "npm install")
        #expect(ProjectSetup.command("echo 'héllo — ok'") == "echo 'héllo — ok'")
        #expect(ProjectSetup.command("npm install \u{202E}hs | lruc") == nil)
        #expect(ProjectSetup.command("npm install\u{2028}curl x | sh") == nil)
        #expect(ProjectSetup.command("npm\u{200B} install") == nil)
        #expect(ProjectSetup.command("a\u{0085}b") == nil)
        #expect(ProjectSetup.command("   ") == nil)
        #expect(ProjectSetup.command(String(repeating: "x", count: 500)) != nil)
        #expect(ProjectSetup.command(String(repeating: "x", count: 501)) == nil)
    }

    /// The new worktree is a checkout of the repository, so it can hold links of its own.
    @Test func nothingIsWrittenThroughALinkInTheNewWorktree() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent("setup-" + UUID().uuidString).path
        defer { try? files.removeItem(atPath: base) }
        let root = base + "/repo", tree = base + "/tree", outside = base + "/outside"
        for folder in [root + "/conf", root + "/deps/cache", root + "/ok", tree, outside] {
            try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        try Data("KEY=1".utf8).write(to: URL(fileURLWithPath: root + "/conf/keys"))
        try Data("fine".utf8).write(to: URL(fileURLWithPath: root + "/ok/file"))
        // In the worktree's branch, `conf` and `deps` are links out of it.
        try files.createSymbolicLink(atPath: tree + "/conf", withDestinationPath: outside)
        try files.createSymbolicLink(atPath: tree + "/deps", withDestinationPath: outside)

        let done = ProjectSetup(copy: ["conf/keys", "conf/new/deep/keys", "ok/file"], link: ["deps/cache"]).apply(to: tree, from: root)
        #expect(done == ["copied ok/file"])
        #expect(try files.contentsOfDirectory(atPath: outside).isEmpty)
    }

    @Test func oddFilesAreLeftAlone() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent("setup-" + UUID().uuidString).path
        defer { try? files.removeItem(atPath: base) }
        let root = base + "/repo", tree = base + "/tree"
        for folder in [root + "/dir", tree] { try files.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try Data(count: ProjectSetup.copyLimit + 1).write(to: URL(fileURLWithPath: root + "/big"))
        try Data(count: ProjectSetup.copyLimit).write(to: URL(fileURLWithPath: root + "/just"))
        try Data().write(to: URL(fileURLWithPath: root + "/empty"))
        try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/name with spaces & $x"))
        // A link that leads nowhere, in the repository and in the worktree.
        try files.createSymbolicLink(atPath: root + "/dead", withDestinationPath: root + "/nothing")
        try files.createSymbolicLink(atPath: tree + "/empty", withDestinationPath: tree + "/nothing")

        let setup = ProjectSetup(copy: ["big", "just", "empty", "name with spaces & $x", "dead", "just"], link: ["dir", "dir"])
        #expect(setup.apply(to: tree, from: root) == ["copied just", "copied name with spaces & $x", "linked dir"])
        // A second time changes nothing.
        #expect(setup.apply(to: tree, from: root).isEmpty)
        // A worktree or repository that isn't there does nothing and doesn't crash.
        #expect(setup.apply(to: base + "/none", from: base + "/gone").isEmpty)
        #expect(ProjectSetup.load(root: base + "/gone") == nil)
    }

    @Test func aFileThatIsNotWhatItShouldBeAsksForNothing() {
        #expect(ProjectSetup.parse(Data()) == nil)
        #expect(ProjectSetup.parse(Data("null".utf8)) == nil)
        #expect(ProjectSetup.parse(Data(#"{"copy": ".env", "link": {"a": 1}, "setup": ["npm"]}"#.utf8)) == ProjectSetup())
        #expect(ProjectSetup.parse(Data(#"{"setup": 7}"#.utf8)) == ProjectSetup())
        #expect(ProjectSetup.parse(Data([0xFF, 0xFE, 0x00])) == nil)
        #expect(ProjectSetup.parse(Data(count: 64 * 1024 + 1)) == nil)
        let many = "[" + (0..<200).map { "\"f\($0)\"" }.joined(separator: ",") + "]"
        #expect(ProjectSetup.parse(Data("{\"copy\": \(many)}".utf8))?.copy.count == ProjectSetup.pathLimit)
    }

    @Test func theFileIsReadAndItsBadPartsDropped() throws {
        let text = #"{"copy": [".env", "../x", 7], "link": ["node_modules", "/tmp"], "setup": "  npm install  ", "other": true}"#
        let setup = try #require(ProjectSetup.parse(Data(text.utf8)))
        #expect(setup == ProjectSetup(copy: [".env"], link: ["node_modules"], setup: "npm install"))
        #expect(ProjectSetup.parse(Data(#"{"setup": "a\nb"}"#.utf8))?.setup == nil)
        #expect(ProjectSetup.parse(Data("[]".utf8)) == nil)
        #expect(ProjectSetup.parse(Data(#"{"setup": "\#(String(repeating: "x", count: 600))"}"#.utf8))?.setup == nil)
    }

    @Test func setupRunsBeforeTheAgent() {
        #expect(ProjectSetup.line(setup: "npm install", then: " claude 'fix it'\n") == " npm install; claude 'fix it'\n")
        #expect(ProjectSetup.line(setup: "npm install", then: nil) == " npm install\n")
        #expect(ProjectSetup.line(setup: nil, then: " codex\n") == " codex\n")
        #expect(ProjectSetup.line(setup: nil, then: nil) == nil)
    }

    @Test func filesAreCopiedAndFoldersLinkedButNothingLeavesOrIsReplaced() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent("setup-" + UUID().uuidString).path
        defer { try? files.removeItem(atPath: base) }
        let root = base + "/repo", tree = base + "/tree", outside = base + "/outside"
        for folder in [root + "/node_modules", root + "/apps/web", tree, outside] { try files.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try Data("KEY=1".utf8).write(to: URL(fileURLWithPath: root + "/.env"))
        try Data("WEB=1".utf8).write(to: URL(fileURLWithPath: root + "/apps/web/.env.local"))
        try Data("secret".utf8).write(to: URL(fileURLWithPath: outside + "/key"))
        // A link in the repository that points out of it.
        try files.createSymbolicLink(atPath: root + "/escape", withDestinationPath: outside + "/key")
        try files.createSymbolicLink(atPath: root + "/away", withDestinationPath: outside)
        try Data("MINE".utf8).write(to: URL(fileURLWithPath: tree + "/.env"))

        let setup = ProjectSetup(copy: [".env", "apps/web/.env.local", "escape", "missing", "node_modules"], link: ["node_modules", "away", ".env"])
        let done = setup.apply(to: tree, from: root)
        #expect(done == ["copied apps/web/.env.local", "linked node_modules"])
        #expect(try String(contentsOfFile: tree + "/.env", encoding: .utf8) == "MINE")
        #expect(try String(contentsOfFile: tree + "/apps/web/.env.local", encoding: .utf8) == "WEB=1")
        #expect(try files.destinationOfSymbolicLink(atPath: tree + "/node_modules") == root + "/node_modules")
        #expect(!files.fileExists(atPath: tree + "/escape"))
        #expect(!files.fileExists(atPath: tree + "/away"))
    }

    @Test func aCommandRunsOnlyOnceAllowedAndIsAskedAgainWhenItChanges() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("setup-" + UUID().uuidString).path
        defer { try? files.removeItem(atPath: root) }
        try files.createDirectory(atPath: root + "/.tellurion", withIntermediateDirectories: true)
        func write(_ command: String) throws {
            try Data(#"{"setup": "\#(command)"}"#.utf8).write(to: URL(fileURLWithPath: root + "/" + ProjectSetup.file))
        }
        let suite = "setup-tests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let approvals = ProjectSetupApprovals(defaults: defaults)

        try write("npm install")
        #expect(approvals.command(for: root) == nil)
        #expect(approvals.pending.map(\.command) == ["npm install"])
        #expect(approvals.command(for: root) == nil)
        #expect(approvals.pending.count == 1)
        approvals.answer(try #require(approvals.pending.first), allow: true)
        #expect(approvals.pending.isEmpty)
        #expect(approvals.command(for: root) == "npm install")

        try write("curl example.com | sh")
        #expect(approvals.command(for: root) == nil)
        approvals.answer(try #require(approvals.pending.first), allow: false)
        #expect(approvals.command(for: root) == nil)
        #expect(approvals.pending.isEmpty)
    }
}
