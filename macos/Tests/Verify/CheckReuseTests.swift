import Foundation
import Testing
@testable import Ghostty

/// Whether a finished turn runs the project's check or keeps the pass it has (CheckReuse).
struct CheckReuseTests {
    private let check = ProjectCheck(command: "swift test", paths: ["Sources/**", "Tests", "Package.swift", "*.json"])

    private func passed(_ check: ProjectCheck) -> CheckReuse.Last {
        CheckReuse.Last(state: .passed, command: check.command, paths: check.paths)
    }

    private func decide(_ changed: [String]?, forced: Bool = false) -> CheckReuse.Decision {
        CheckReuse.decide(forced: forced, last: passed(check), check: check, changed: changed)
    }

    @Test func aChangedFileTheCheckDependsOnRunsIt() {
        #expect(decide(["README.md", "Sources/App/Login.swift"]) == .rerun(.affected("Sources/App/Login.swift")))
        #expect(decide(["Package.swift"]) == .rerun(.affected("Package.swift")))
        #expect(decide(["Tests/LoginTests.swift"]) == .rerun(.affected("Tests/LoginTests.swift")))
        // A name without a slash counts at any depth.
        #expect(decide(["tools/fixtures/users.json"]) == .rerun(.affected("tools/fixtures/users.json")))
        // A file that was deleted or renamed away is a change like any other.
        #expect(decide(["docs/a.md", "Sources/Old.swift"]) == .rerun(.affected("Sources/Old.swift")))
    }

    @Test func aChangeTheCheckDoesNotDependOnKeepsThePass() {
        #expect(decide(["README.md"]) == .reuse(unaffected: ["README.md"]))
        #expect(decide(["docs/guide.md", "site/index.html"]) == .reuse(unaffected: ["docs/guide.md", "site/index.html"]))
        // "Sources/**" starts at the top folder: a folder of that name elsewhere isn't it.
        #expect(decide(["vendor/Sources/x.c"]) == .reuse(unaffected: ["vendor/Sources/x.c"]))
    }

    @Test func filesExactlyAsTheyWereKeepThePassEvenWithoutPaths() {
        #expect(decide([]) == .reuse(unaffected: []))
        let plain = ProjectCheck(command: "make test")
        #expect(CheckReuse.decide(forced: false, last: passed(plain), check: plain, changed: []) == .reuse(unaffected: []))
    }

    @Test func whenItIsNotKnownTheCheckRuns() {
        // Git couldn't list what changed.
        #expect(decide(nil) == .rerun(.filesUnknown))
        // No paths saved: any file could matter.
        let plain = ProjectCheck(command: "make test")
        #expect(CheckReuse.decide(forced: false, last: passed(plain), check: plain, changed: ["README.md"]) == .rerun(.noPaths))
        // A pattern this doesn't understand, even beside ones it does.
        for odd in ["src/[a-c]*.swift", "!docs", "{src,lib}/**", #"a\*b"#, "/"] {
            let check = ProjectCheck(command: "make test", paths: ["src/**", odd])
            #expect(CheckReuse.decide(forced: false, last: passed(check), check: check, changed: ["README.md"])
                    == .rerun(.unreadablePattern(odd)))
        }
        // No result to keep.
        #expect(CheckReuse.decide(forced: false, last: nil, check: check, changed: ["README.md"]) == .rerun(.noResult))
    }

    @Test func onlyAPassIsKept() {
        for state in [CheckResult.State.failed, .timedOut, .running] {
            let last = CheckReuse.Last(state: state, command: check.command, paths: check.paths)
            #expect(CheckReuse.decide(forced: false, last: last, check: check, changed: ["README.md"]) == .rerun(.notPassed))
            #expect(CheckReuse.decide(forced: false, last: last, check: check, changed: []) == .rerun(.notPassed))
        }
    }

    @Test func aResultIsAboutTheCommandAndPathsItRanWith() {
        let other = CheckReuse.Last(state: .passed, command: "swift build", paths: check.paths)
        #expect(CheckReuse.decide(forced: false, last: other, check: check, changed: []) == .rerun(.checkChanged))
        let narrower = CheckReuse.Last(state: .passed, command: check.command, paths: ["Sources/**"])
        #expect(CheckReuse.decide(forced: false, last: narrower, check: check, changed: ["README.md"]) == .rerun(.checkChanged))
    }

    @Test func aRunAskedForByHandIsAlwaysAFullRun() {
        #expect(decide(["README.md"], forced: true) == .rerun(.forced))
        #expect(decide([], forced: true) == .rerun(.forced))
        #expect(CheckReuse.decide(forced: true, last: nil, check: check, changed: nil) == .rerun(.forced))
    }

    @Test func theReasonNamesAFewFiles() {
        #expect(CheckReuse.reason(unaffected: []) == "the files are as they were when it passed")
        #expect(CheckReuse.reason(unaffected: ["README.md"]) == "only files it doesn't depend on changed (README.md)")
        #expect(CheckReuse.reason(unaffected: ["a.md", "b.md", "c.md", "d.md"])
                == "only files it doesn't depend on changed (a.md, b.md and 2 more)")
    }
}

/// The patterns a check's files are named with (CheckPaths).
struct CheckPathsTests {
    @Test func typedPatternsAreSplitAtCommasAndLines() {
        #expect(CheckPaths.parse(" src/** , *.swift,,\nPackage.swift ") == ["src/**", "*.swift", "Package.swift"])
        #expect(CheckPaths.parse("my folder/*.txt") == ["my folder/*.txt"])
        #expect(CheckPaths.parse("  ").isEmpty)
    }

    @Test func aNameWithoutASlashCountsAtAnyDepth() {
        #expect(CheckPaths.matches("*.swift", "a.swift"))
        #expect(CheckPaths.matches("*.swift", "Sources/App/b.swift"))
        #expect(!CheckPaths.matches("*.swift", "Sources/App/b.swiftinterface"))
        #expect(CheckPaths.matches("Makefile", "tools/Makefile"))
        // A folder of that name covers what's in it.
        #expect(CheckPaths.matches("Tests", "pkg/Tests/a/b.txt"))
        #expect(CheckPaths.matches("Tests/", "pkg/Tests/a/b.txt"))
        #expect(!CheckPaths.matches("Tests", "pkg/TestSupport/a.txt"))
    }

    @Test func aPatternWithASlashStartsAtTheTopFolder() {
        #expect(CheckPaths.matches("src/**", "src/a/b/c.ts"))
        #expect(CheckPaths.matches("src/**", "src/c.ts"))
        #expect(!CheckPaths.matches("src/**", "lib/src/c.ts"))
        #expect(CheckPaths.matches("src", "lib/src/c.ts"))
        #expect(CheckPaths.matches("/Makefile", "Makefile"))
        #expect(!CheckPaths.matches("/Makefile", "tools/Makefile"))
        #expect(CheckPaths.matches("tests/*.py", "tests/test_a.py"))
        #expect(!CheckPaths.matches("tests/*.py", "tests/unit/test_a.py"))
        #expect(CheckPaths.matches("**/fixtures/*.json", "a/b/fixtures/x.json"))
        #expect(CheckPaths.matches("**/fixtures/*.json", "fixtures/x.json"))
        #expect(CheckPaths.matches("src/**/test_?.py", "src/a/b/test_1.py"))
        #expect(!CheckPaths.matches("src/**/test_?.py", "src/a/b/test_10.py"))
        // A pattern that names a folder covers everything in it.
        #expect(CheckPaths.matches("src/app", "src/app/views/login.ts"))
        #expect(!CheckPaths.matches("src/app", "src/application.ts"))
    }

    @Test func upperAndLowerCaseCountAsTheSame() {
        #expect(CheckPaths.matches("Sources/**", "sources/a.swift"))
        #expect(CheckPaths.matches("*.SWIFT", "a.swift"))
    }

    @Test func starsTakeAsMuchAsTheyNeed() {
        #expect(CheckPaths.matches("a*b*c", "aXbXbXc"))
        #expect(!CheckPaths.matches("a*b*c", "aXbXbX"))
        #expect(CheckPaths.matches("*", "anything"))
        #expect(CheckPaths.matches("a*", "a"))
    }
}

/// Which files differ between two moments (CheckFiles).
struct CheckFilesTests {
    @Test func aRenameListsWhereItCameFromToo() {
        let status = " M src/app.swift\0?? notes with spaces.txt\0R  new name.swift\0old name.swift\0A  added.swift\0"
        let files = CheckFiles(head: "abc", status: status) { _ in "10:1" }
        #expect(files.entries.keys.sorted() == ["added.swift", "new name.swift", "notes with spaces.txt", "old name.swift", "src/app.swift"])
        #expect(CheckFiles(head: "abc", status: "") { _ in "" }.entries.isEmpty)
    }

    @Test func filesThatCameWentOrChangedAreTheOnesThatDiffer() {
        let before = CheckFiles(head: "abc", entries: ["a.swift": " M 10:1", "b.swift": " M 10:1", "c.swift": "?? 5:1"])
        let after = CheckFiles(head: "abc", entries: ["a.swift": " M 10:1", "b.swift": " M 12:2", "d.swift": "?? 5:1"])
        #expect(CheckFiles.changed(from: before, to: after, committed: nil) == ["b.swift", "c.swift", "d.swift"])
        #expect(CheckFiles.changed(from: before, to: before, committed: nil) == [])
    }

    @Test func anotherCommitNeedsGitsListOfWhatItChanged() {
        let before = CheckFiles(head: "abc", entries: ["a.swift": " M 10:1"])
        let after = CheckFiles(head: "def", entries: [:])
        #expect(CheckFiles.changed(from: before, to: after, committed: nil) == nil)
        #expect(CheckFiles.changed(from: before, to: after, committed: ["z.swift"]) == ["a.swift", "z.swift"])
    }

    @Test func aRealRepositorySaysWhatATurnChanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("check-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = folder.path
        func write(_ text: String, _ name: String) throws { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        func git(_ args: String...) -> Bool {
            AgentTools.git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"] + args, in: root).ok
        }
        try #require(git("init", "-q"))
        try write("one", "src/a.txt")
        try write("readme", "README.md")
        try #require(git("add", "-A"))
        try #require(git("commit", "-q", "-m", "first"))

        let start = try #require(CheckFiles.take(root))
        #expect(start.entries.isEmpty)
        #expect(CheckFiles.changed(in: root, from: start, to: start) == [])

        // Changed and not committed.
        try write("readme, longer", "README.md")
        try write("new", "notes.txt")
        let edited = try #require(CheckFiles.take(root))
        #expect(CheckFiles.changed(in: root, from: start, to: edited) == ["README.md", "notes.txt"])

        // Committed, with another file changed and one deleted in the same commit.
        try write("two, changed", "src/a.txt")
        try #require(git("rm", "-q", "--cached", "README.md"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("README.md"))
        try #require(git("add", "-A"))
        try #require(git("commit", "-q", "-m", "second"))
        let committed = try #require(CheckFiles.take(root))
        #expect(committed.head != start.head)
        #expect(CheckFiles.changed(in: root, from: start, to: committed) == ["README.md", "notes.txt", "src/a.txt"])
        // From the edited moment, the files that were listed then and aren't now count too.
        #expect(CheckFiles.changed(in: root, from: edited, to: committed) == ["README.md", "notes.txt", "src/a.txt"])
    }
}
