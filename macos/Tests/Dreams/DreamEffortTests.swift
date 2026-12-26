import Foundation
import Testing
@testable import Ghostty

/// Dream Mode does its work once, only on what changed, and stops when nobody wants it.
@MainActor
struct DreamEffortTests {
    private let start = Date(timeIntervalSince1970: 1_797_000_000)

    private func line(_ value: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys)) ?? Data(), as: UTF8.self)
    }

    private func you(_ text: String) -> String {
        line(["type": "user", "timestamp": start.formatted(.iso8601), "cwd": "/work/shop", "message": ["content": text]])
    }

    /// Codex writes the time and the type first.
    private func codex(_ type: String, _ payload: [String: Any]) -> String {
        #"{"timestamp":"\#(start.formatted(.iso8601))","type":"\#(type)","payload":\#(line(payload))}"#
    }

    private func withFolder(_ work: (URL) async throws -> Void) async throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("dream-\(UUID().uuidString)")
        for folder in ["claude/p", "codex"] { try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: home) }
        try await work(home)
    }

    private nonisolated func library(_ home: URL) -> DreamLibrary {
        DreamLibrary(file: home.appendingPathComponent("store/v2.json"),
                     roots: SessionSearchRoots(claude: home.appendingPathComponent("claude"), codex: home.appendingPathComponent("codex")))
    }

    private func write(_ text: String, _ file: URL, modified: Date) throws {
        try text.write(to: file, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
    }

    // MARK: Grouping

    @Test func groupingBySharedTermsFindsWhatComparingAllDoes() {
        func terms(_ text: String) -> Set<String> { Set(SkillAdvisor.terms(text).map(\.term)) }
        var seed: UInt64 = 7
        func roll(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % limit
        }
        let bases = (0..<12).map { _ in (0..<9).map { _ in "word\(roll(40))" } }
        let texts = (0..<300).map { _ -> String in
            var words = bases[roll(12)]
            for _ in 0..<roll(4) { words[roll(words.count)] = "word\(roll(40))" }
            return words.prefix(roll(8) + 2).joined(separator: " ")
        } + ["", "one", "🙂"]
        var naive: [(terms: Set<String>, members: [Int])] = []
        for (number, text) in texts.enumerated() {
            let terms = terms(text)
            guard terms.count >= 4 else { continue }
            if let index = naive.firstIndex(where: { DreamMoments.alike($0.terms, terms) }) { naive[index].members.append(number) } else { naive.append((terms, [number])) }
        }
        let found = DreamMoments.grouped(texts)
        #expect(found == naive.map(\.members) && found.contains { $0.count > 1 } && DreamMoments.grouped([]).isEmpty)
    }

    @Test func alikeIsAboutHowMuchIsShared() {
        let four: Set = ["a", "b", "c", "d"]
        #expect(DreamMoments.alike(four, four) && !DreamMoments.alike(["a", "b", "c"], ["a", "b", "c"]) && !DreamMoments.alike(four, []))
        #expect(DreamMoments.alike(four, four.union(["e", "f"])) && !DreamMoments.alike(four, four.union(["e", "f", "g"])))
        #expect(!DreamMoments.alike(four, ["a", "b", "x", "y"]))
    }

    @Test func aReportFromWhatWasFoundIsTheSameReport() {
        let works = (1...4).map { day -> DreamWork in
            let date = start.addingTimeInterval(Double(-day) * 86_400)
            return DreamWork(session: "\(day)", agent: "claude", folder: "/work/shop", last: date, prompts: [
                .init(text: "write the release notes from merged pull requests", date: date), .init(text: "no, stop", before: "Done", date: date)])
        }
        let found = DreamMoments.find(works, since: start.addingTimeInterval(-3 * 86_400), now: start)
        #expect(found.contains { $0.kind == .correction } && found.contains { $0.kind == .repeated })
        #expect(DreamReport.make(works, root: "/work/shop", now: start, found: found) == DreamReport.make(works, root: "/work/shop", now: start))
    }

    // MARK: Reading

    @Test func whetherItCorrectsIsWorkedOutOnce() throws {
        let work = try #require(DreamReader.read(Data([you("Go"), you("From now on, use tabs")].joined(separator: "\n").utf8), agent: "claude", session: "s"))
        #expect(work.prompts.map(\.corrects) == [false, true])
        #expect(DreamMoments.isCorrection(.init(text: "never do that", date: start)) && !DreamMoments.isCorrection(.init(text: "never do that", date: start, corrects: false)))
    }

    @Test func whatCodexWasSentIsPassedOver() throws {
        let quoted = #"Why does the log say "type":"response_item"?"#
        let lines = [codex("session_meta", ["cwd": "/work/shop"]), codex("response_item", ["type": "message", "role": "user", "content": [["text": "injected"]]]),
                     codex("event_msg", ["type": "user_message", "message": quoted])]
        #expect(DreamReader.read(Data(lines.joined(separator: "\n").utf8), agent: "codex", session: "s")?.prompts.map(\.text) == [quoted])
    }

    @Test func onlyWhatChangedIsReadAgain() async throws {
        try await withFolder { home in
            let file = home.appendingPathComponent("claude/p/a.jsonl"), old = home.appendingPathComponent("claude/p/old.jsonl")
            try write(you("Aaaa"), file, modified: start)
            try write(you("Too old"), old, modified: start.addingTimeInterval(-30 * 86_400))
            func texts() -> [String] { library(home).sessions(now: start.addingTimeInterval(60)).flatMap(\.prompts).map(\.text) }
            #expect(texts() == ["Aaaa"])
            try write(you("Bbbb"), file, modified: start)
            #expect(texts() == ["Aaaa"], "the same size and time: it isn't opened")
            try write(you("Bbbb"), file, modified: start.addingTimeInterval(5))
            #expect(texts() == ["Bbbb"])
            try "damaged".write(to: home.appendingPathComponent("store/v2.json"), atomically: true, encoding: .utf8)
            #expect(texts() == ["Bbbb"], "what was kept can always be made again")
            try FileManager.default.removeItem(at: file)
            #expect(texts().isEmpty)
        }
    }

    @Test func aStoppedReadingOpensNothingAndKeepsWhatItHad() async throws {
        try await withFolder { home in
            let first = home.appendingPathComponent("claude/p/a.jsonl"), second = home.appendingPathComponent("claude/p/b.jsonl")
            try write(you("Aaaa"), first, modified: start)
            let now = start.addingTimeInterval(60)
            #expect(library(home).sessions(now: now).count == 1)
            try write(you("Bbbb"), second, modified: start.addingTimeInterval(1))
            #expect(library(home).sessions(now: now) { true }.flatMap(\.prompts).map(\.text) == ["Aaaa"])
            #expect(library(home).sessions(now: now).count == 2)
        }
    }

    @Test func ofAHugeTranscriptOnlyTheEndIsRead() async throws {
        try await withFolder { home in
            let file = home.appendingPathComponent("codex/rollout.jsonl")
            let head = [codex("session_meta", ["cwd": "/work/shop"]), codex("event_msg", ["type": "user_message", "message": "At the start"])].joined(separator: "\n") + "\n"
            var data = Data(head.utf8)
            data.append(Data(repeating: UInt8(ascii: "x"), count: DreamLibrary.mostBytes))
            data.append(Data(("\n" + codex("event_msg", ["type": "user_message", "message": "At the end"])).utf8))
            try data.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: start], ofItemAtPath: file.path)
            let work = try #require(library(home).sessions(now: start.addingTimeInterval(60)).first)
            #expect(work.prompts.map(\.text) == ["At the end"] && work.folder == "/work/shop")
        }
    }

    // MARK: Stopping

    private func lab(_ home: URL, _ think: @escaping DreamMode.Think = { _, _, _ in .init(problem: "Not asked") }) -> DreamMode {
        DreamMode(store: home.appendingPathComponent("store"), roots: SessionSearchRoots(claude: home.appendingPathComponent("claude"), codex: nil), think: think)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<4800 where !done() { try await Task.sleep(nanoseconds: 25_000_000) }
        try #require(done())
    }

    @Test func leavingThePageEndsTheReading() async throws {
        try await withFolder { home in
            let lab = lab(home), now = Date()
            lab.look("/work/shop", now: now)
            #expect(lab.looking == "/work/shop")
            lab.stopLooking()
            #expect(lab.looking == nil)
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(lab.reports.isEmpty)
            lab.look("/work/shop", now: now)
            try await wait { lab.reports["/work/shop"] != nil }
            lab.look("/work/shop", now: now.addingTimeInterval(60))
            #expect(lab.looking == nil, "a minute old is new enough")
            lab.look("/work/shop", now: now.addingTimeInterval(-86_400))
            #expect(lab.looking != nil, "a clock that was set back doesn't keep it from looking")
            lab.stopLooking()
        }
    }

    @Test func stoppingADreamEndsItsThinking() async throws {
        final class Seen: @unchecked Sendable { var started = false, cancelled = false }
        try await withFolder { home in
            let seen = Seen(), stamp = Date().formatted(.iso8601)
            let said = #"{"type":"user","cwd":"/work/shop","timestamp":"\#(stamp)","message":{"content":"From now on, use tabs"}}"#
            try said.write(to: home.appendingPathComponent("claude/p/a.jsonl"), atomically: true, encoding: .utf8)
            let lab = lab(home) { _, _, _ in
                seen.started = true
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                seen.cancelled = Task.isCancelled
                return .init(problem: "Late")
            }
            lab.dream("/work/shop")
            try await wait { seen.started }
            lab.stop()
            try await wait { seen.cancelled }
            #expect(lab.problem == "Stopped." && lab.project("/work/shop")?.dreams.count == 1)
        }
    }
}
