import Foundation
import Testing
@testable import Ghostty

/// Going from one search to another while answers are still on their way. A stand-in takes
/// Hugging Face's place, and answers when the test says so.
@MainActor
struct HuggingFaceCatalogTests {
    /// Holds every question until it's let go. A search is held under what it searches for,
    /// a model's files under the model's name.
    private actor Service {
        private var waiting: [String: [CheckedContinuation<(Data, Int)?, Never>]] = [:]
        private var open: Set<String> = []
        private(set) var asked: [String] = []

        static func name(_ url: URL) -> String {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return items.first { $0.name == "search" }?.value ?? url.lastPathComponent
        }

        /// A search for "a" finds the one model "org/a-model"; its only file is Q4_K_M.
        static func answer(_ name: String) -> (Data, Int)? {
            if name == "broken" { return nil }
            let body = name.hasSuffix("-model")
                ? #"{"siblings":[{"rfilename":"\#(name)-Q4_K_M.gguf","size":7}]}"#
                : #"[{"id":"org/\#(name)-model","downloads":1,"likes":1}]"#
            return (Data(body.utf8), 200)
        }

        func ask(_ url: URL) async -> (Data, Int)? {
            let name = Self.name(url)
            asked.append(name)
            if open.contains(name) { return Self.answer(name) }
            return await withCheckedContinuation { waiting[name, default: []].append($0) }
        }

        /// Answers what's waiting under `name`, and from now on at once.
        func release(_ name: String) {
            open.insert(name)
            for held in waiting.removeValue(forKey: name) ?? [] { held.resume(returning: Self.answer(name)) }
        }

        func isWaiting(_ name: String) -> Bool { waiting[name] != nil }
    }

    private func until(_ what: String, _ done: () async -> Bool) async throws {
        for _ in 0..<1200 {
            if await done() { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        Issue.record("Waited too long: \(what)")
        throw CancellationError()
    }

    /// Long enough for an answer that was just let go to do any harm it's going to do.
    private func settle() async throws { try await Task.sleep(nanoseconds: 300_000_000) }

    @Test func sizesThatComeLateStayWithTheirOwnSearch() async throws {
        let service = Service()
        let catalog = HuggingFaceCatalog { await service.ask($0) }
        catalog.load(text: "a")
        await service.release("a")
        try await until("a's files are asked for") { await service.isWaiting("a-model") }
        catalog.load(text: "b")
        await service.release("b")
        await service.release("b-model")
        try await until("b is shown") { catalog.models.first?.checked == true }
        #expect(catalog.models.map(\.repo) == ["org/b-model"])
        await service.release("a-model")
        try await settle()
        #expect(catalog.models.map(\.repo) == ["org/b-model"])

        catalog.load(text: "a")
        #expect(catalog.models.map(\.repo) == ["org/a-model"])
        // Its files were never read while b was shown: they are now, so its row doesn't wait for good.
        try await until("a's size is known") { catalog.models.first?.checked == true }
        #expect(catalog.models.first?.bytes == 7)
        #expect(!catalog.loading)
    }

    @Test func goingBackToAListThatIsKeptEndsTheWait() async throws {
        let service = Service()
        let catalog = HuggingFaceCatalog { await service.ask($0) }
        catalog.load(text: "a")
        await service.release("a")
        await service.release("a-model")
        try await until("a is shown") { catalog.models.first?.checked == true }
        catalog.load(text: "b")
        #expect(catalog.loading)
        try await until("b is asked for") { await service.isWaiting("b") }
        catalog.load(text: "a")
        #expect(!catalog.loading)
        await service.release("b")
        try await settle()
        #expect(!catalog.loading && catalog.models.map(\.repo) == ["org/a-model"])

        // A search that failed says so, and not over the next list.
        catalog.load(text: "broken")
        await service.release("broken")
        try await until("it fails") { catalog.error != nil }
        catalog.load(text: "a")
        #expect(catalog.error == nil && !catalog.loading && catalog.models.map(\.repo) == ["org/a-model"])
    }
}
