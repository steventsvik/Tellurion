import Foundation
import Testing
@testable import Ghostty

/// The description is written on this Mac or not at all.
struct ProofWriterTests {
    private func item(lines: Int) -> ReviewItem {
        let lines = (0..<lines).map { ReviewLine(id: $0, kind: .added, oldNumber: nil, newNumber: $0, text: String(repeating: "x", count: 80)) }
        let file = ReviewFile(path: "a.swift", oldPath: nil, status: .modified, hunks: [ReviewHunk(id: 0, header: "@@", lines: lines)], isBinary: false)
        return ReviewItem(id: UUID(), repoRoot: "/tmp/a", agent: .claude, task: "Add a thing", baseline: "0", files: [file])
    }

    private func jobs(context: Int, answer: String) -> SmallJobs {
        let client = SmallJobClient(transport: { request in
            let body: [String: Any]
            switch request.url!.path {
            case "/api/tags": body = ["models": [["name": "small", "size": 1000]]]
            case "/api/ps": body = ["models": [["name": "small", "context_length": context]]]
            case "/api/chat": body = ["message": ["content": answer], "done_reason": "stop"]
            default: throw URLError(.cannotConnectToHost)
            }
            return (try JSONSerialization.data(withJSONObject: body),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, ollamaBase: URL(string: "http://127.0.0.1:11434")!, lmStudioBase: URL(string: "http://127.0.0.1:1234")!, configuredHosts: [])
        return SmallJobs(client: client, isOn: { true }, chosen: { nil }, record: { _ in })
    }

    @Test func aLocalModelWritesIt() async throws {
        let note = try await ProofWriter.write(item(lines: 400), facts: [], apple: nil, jobs: jobs(context: 8192, answer: "- Adds a thing\n- Drops b.swift")).get()
        #expect(note == .init(text: "- Adds a thing\n- Drops b.swift", model: "small"))
    }

    @Test func aModelWithLittleRoomGetsAShorterPrompt() async throws {
        let note = try await ProofWriter.write(item(lines: 400), facts: [], apple: nil, jobs: jobs(context: 2048, answer: "- Adds a thing")).get()
        #expect(note.model == "small")
    }

    @Test func aBadAnswerIsAFailureAndGoesNowhereElse() async {
        let result = await ProofWriter.write(item(lines: 3), facts: [], apple: nil, jobs: jobs(context: 8192, answer: "```swift\nx\n``` and ```y```"))
        #expect(throws: ProofWriter.Unwritten.self) { try result.get() }
    }

    @Test func applesModelGoesFirstAndTheOthersFollow() async throws {
        let others = jobs(context: 8192, answer: "- From Ollama")
        let first = try await ProofWriter.write(item(lines: 3), facts: [], apple: { _, _ in "- From Apple" }, jobs: others).get()
        #expect(first == .init(text: "- From Apple", model: "Apple's model"))
        let second = try await ProofWriter.write(item(lines: 3), facts: [], apple: { _, _ in throw URLError(.unknown) }, jobs: others).get()
        #expect(second.model == "small")
    }

    @Test func aSecretFilesContentsAreLeftOut() {
        let line = ReviewLine(id: 0, kind: .added, oldNumber: nil, newNumber: 1, text: "KEY=hidden-value")
        let hunk = ReviewHunk(id: 0, header: "@@", lines: [line])
        let files = [".env", "a.js"].map { ReviewFile(path: $0, oldPath: nil, status: .added, hunks: [hunk], isBinary: false) }
        func prompt(_ file: ReviewFile) -> String {
            ProofWriter.prompt(ReviewItem(id: UUID(), repoRoot: "/tmp/a", agent: .claude, baseline: "0", files: [file]), facts: [], budget: 1000)
        }
        #expect(!prompt(files[0]).contains("hidden-value") && prompt(files[0]).contains(".env"))
        #expect(prompt(files[1]).contains("hidden-value"))
    }

    @Test func homeworkForTheReaderIsLeftOut() {
        let answer = "- The heading is now Simple pricing\n- Look at the heading text\n- Verify the font size\n- Checkout has a new button"
        guard case .ok(let text) = ProofWriter.check(answer) else { return #expect(Bool(false)) }
        #expect(text == "- The heading is now Simple pricing\n- Checkout has a new button")
        guard case .rejected = ProofWriter.check("- Check the button") else { return #expect(Bool(false)) }
    }

    @Test func dashesAreTidied() {
        #expect(ProofWriter.check("- - Adds a thing\n* Drops b.swift") == .ok("- Adds a thing\n- Drops b.swift"))
    }

    @Test func ollamasCloudIsNotThisMac() {
        let models = SmallJobModels.ollama(tags: ["models": [
            ["name": "gpt-oss:120b-cloud"], ["name": "kimi:cloud"], ["name": "mine", "remote_host": "https://ollama.com"], ["name": "cloudy:7b"],
        ]], running: nil)
        #expect(models.map(\.name) == ["cloudy:7b"])
    }
}
