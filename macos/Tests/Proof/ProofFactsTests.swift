import Foundation
import Testing
@testable import Ghostty

struct ProofFactsTests {
    private func file(_ path: String, _ status: ReviewFile.Status = .modified, added: [String] = [], removed: [String] = []) -> ReviewFile {
        let lines = removed.map { ($0, ReviewLine.Kind.removed) } + added.map { ($0, .added) }
        return ReviewFile(path: path, oldPath: nil, status: status, hunks: [ReviewHunk(id: 0, header: "@@", lines: lines.enumerated().map {
            ReviewLine(id: $0.offset, kind: $0.element.1, oldNumber: 1, newNumber: 1, text: $0.element.0)
        })], isBinary: false)
    }

    private func ids(_ files: [ReviewFile]) -> [String] {
        ProofFacts.read(files, check: .none).filter(\.needsLooking).map(\.id)
    }

    @Test func codeWithoutATestIsWorthALook() {
        #expect(ids([file("src/a.ts", added: ["let a = 1"])]) == ["tests"])
        #expect(ids([file("src/a.ts", added: ["let a = 1"]), file("src/a.test.ts", added: ["expect(a).toBe(1)"])]).isEmpty)
        #expect(ids([file("README.md", added: ["Hello"])]).isEmpty)
    }

    @Test func testsMadeWeakerAreFound() {
        #expect(ids([file("tests/a.py", .deleted, removed: ["assert a == 1"])]).contains("tests-deleted"))
        #expect(ids([file("a.test.js", added: ["it.skip('adds', () => {"], removed: ["it('adds', () => {"])]).contains("tests-skipped"))
        #expect(ids([file("ATests.swift", removed: ["    #expect(a == 1)"])]).contains("tests-weaker"))
        // Reworded, not removed; and one switched back on.
        #expect(ids([file("ATests.swift", added: ["#expect(a == 2)"], removed: ["#expect(a == 1)"])]).isEmpty)
        #expect(ids([file("a.test.js", added: ["it('adds')"], removed: ["it.skip('adds')"])]).isEmpty)
    }

    @Test func whatReachesBeyondTheCodeIsFound() {
        #expect(ids([file(".env")]) == ["secrets"])
        #expect(ids([file(".env.example")]).isEmpty)
        #expect(ids([file("db/migrations/001_init.sql", .added)]) == ["migrations"])
        #expect(ids([file("web/package.json")]) == ["dependencies"])
        #expect(ids([file(".github/workflows/ci.yml")]) == ["ci"])
    }

    @Test func testFilesAreToldFromTheRest() {
        for path in ["src/__tests__/a.ts", "a_test.go", "test_a.py", "Tests/FooTests.swift", "a.spec.tsx"] { #expect(ProofFacts.isTest(path)) }
        for path in ["src/latest.ts", "contest.py", "tests/data.json", "src/attest.go"] { #expect(!ProofFacts.isTest(path)) }
    }

    @Test func theHeadlineNeverSaysMoreThanIsKnown() {
        let code = [file("a.ts", added: ["let a = 1"])]
        #expect(ProofFacts.headline(ProofFacts.read(code, check: .none)) == "Not checked · 1 thing to look at")
        #expect(ProofFacts.headline(ProofFacts.read(code, check: .running("npm test"))) == "Not checked · 1 thing to look at")
        #expect(ProofFacts.headline(ProofFacts.read([file("README.md")], check: .passed("npm test"))) == "The check passed")
        #expect(ProofFacts.headline(ProofFacts.read(code, check: .failed("npm test", summary: "1 failed"))) == "The check failed · 1 thing to look at")
    }

    @Test func theQuestionToTheAgentHoldsOnlyWhatIsFlagged() {
        let facts = ProofFacts.read([file(".env")], check: .passed("npm test"))
        let question = ProofOfWork.question(facts)
        #expect(question.contains(".env") && !question.contains("npm test"))
    }
}
