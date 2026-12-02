import Foundation
import Testing
@testable import Ghostty

/// The lab against the real thing: its own Python made from scratch, a real model trained
/// for a few steps, and the trained model asked a question. Needs Apple silicon, a network
/// for the first install, and a small MLX model already downloaded, so it only runs when
/// asked for: `TEST_RUNNER_TELLURION_LAB_LIVE=1`.
struct ModelLabLiveTests {
    static var isAsked: Bool { ProcessInfo.processInfo.environment["TELLURION_LAB_LIVE"] == "1" }

    /// Runs the runner and collects what it says, until it says how it ended.
    @MainActor
    private func collect(_ arguments: [String]) async -> [LabEvent] {
        final class Box { var events: [LabEvent] = []; var process: LabProcess?; var finished = false }
        let box = Box()
        return await withCheckedContinuation { continuation in
            let process = LabProcess(arguments: arguments) { event in
                guard !box.finished else { return }
                box.events.append(event)
                switch event {
                case .done, .stopped, .failed, .fetched:
                    box.finished = true
                    box.process = nil
                    continuation.resume(returning: box.events)
                default: break
                }
            }
            box.process = process
            process.start()
        }
    }

    @MainActor
    @Test(.enabled(if: ModelLabLiveTests.isAsked))
    func aModelIsTrainedAndAnswersDifferently() async throws {
        let model = try #require(LabModelReader.downloaded().min { $0.bytes < $1.bytes }, "no MLX model is downloaded")
        #expect(model.parameters > 1_000_000 && !model.blocks.isEmpty)

        // Its own Python, from nothing.
        let state: LabEnvironment.State = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: LabEnvironment.setUp { _ in }) }
        }
        guard case .ready(let python, let mlx, _) = state else {
            Issue.record("the lab didn't set up: \(state)")
            return
        }
        #expect(python.hasPrefix("3.") && !mlx.isEmpty)

        // Examples with a manner no model has by itself.
        let things = ["the build", "the tests", "the deploy", "the cache", "the login page", "the invoice job", "the search index", "the backup"]
        let examples = (0..<48).map { index in
            LabExample(prompt: "Status of \(things[index % things.count]) number \(index)?",
                       answer: "Ahoy! \(things[index % things.count].capitalized) be shipshape, captain. \(index % 7 + 2) barnacles scraped, arr.")
        }
        let run = LabRun(name: "pirate", model: model.name, modelFolder: model.folder, dataset: "pirate")
        defer { LabStore.remove(run.id) }
        let written = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: LabDataset(name: "pirate", examples: examples).write(to: LabStore.data(of: run.id))) }
        }
        #expect(written)

        var settings = LabSettings()
        settings.steps = 40
        settings.layers = 8
        var record = run
        record.settings = settings
        let trained = await collect(settings.arguments(model: model.folder, data: LabStore.data(of: run.id).path, out: LabStore.adapter(of: run.id).path))
        for event in trained { record.apply(event) }
        #expect(record.state == .done, "\(trained.last.map { "\($0)" } ?? "nothing was said")")
        #expect(record.step == 40 && record.saved == 40 && record.trainable > 0)
        let first = try #require(record.points.first), last = try #require(record.points.last)
        #expect(last.loss < first.loss * 0.5, "the error fell from \(first.loss) to \(last.loss)")
        #expect(LabStore.checkpoint(of: run.id) != nil)

        // The same question, before and after.
        func answer(tuned: Bool) async -> String {
            var arguments = ["answer", "--model", model.folder, "--prompt", "Status of the payments page?", "--max-tokens", "40"]
            if tuned { arguments += ["--adapter", LabStore.adapter(of: run.id).path] }
            return await collect(arguments).reduce(into: "") { text, event in
                if case .text(let part) = event { text += part }
            }
        }
        let before = await answer(tuned: false), after = await answer(tuned: true)
        #expect(!before.isEmpty && !after.isEmpty)
        #expect(after.lowercased().contains("barnacles") || after.lowercased().contains("ahoy"), "after: \(after)")
        #expect(!before.lowercased().contains("barnacles"), "before: \(before)")
    }

    @MainActor
    @Test(.enabled(if: ModelLabLiveTests.isAsked))
    func aModelIsMadeFromNothingAndWrites() async throws {
        let model = try #require(LabModelReader.downloaded().min { $0.bytes < $1.bytes }, "no MLX model is downloaded")
        try #require(LabSize.canResize(model))
        let state: LabEnvironment.State = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: LabEnvironment.setUp { _ in }) }
        }
        guard case .ready = state else {
            Issue.record("the lab didn't set up: \(state)")
            return
        }

        // Something to read with a manner of its own.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lab-reading-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let things = ["ships", "gulls", "waves", "lanterns", "ropes", "barrels"]
        let text = (0..<1200).map { "The lighthouse keeper counts \($0 % 9 + 2) \(things[$0 % things.count]) at dawn and writes it in the log." }
            .joined(separator: "\n")
        try Data(text.utf8).write(to: folder.appendingPathComponent("log.txt"))
        try Data("TOKEN=never-read".utf8).write(to: folder.appendingPathComponent(".env"))
        let source = try #require(LabTextReader.scan(folder))
        #expect(source.files == 1)
        let dataset = LabDataset(name: "lighthouse", texts: [source])
        #expect(dataset.readingProblem == nil)

        var run = LabRun(name: "lighthouse", model: model.name, modelFolder: model.folder, dataset: "lighthouse")
        run.scratch = LabShape(size: .tiny, raw: true)
        var settings = LabPreset.quick.scratchSettings(tokens: dataset.readingTokens, size: .tiny)
        settings.steps = 80
        run.settings = settings
        defer { LabStore.remove(run.id) }
        let written = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: dataset.writeReading(to: LabStore.data(of: run.id), length: settings.length))
            }
        }
        #expect(written)

        let out = LabStore.model(of: run.id)
        var record = run
        let trained = await collect(settings.arguments(model: model.folder, data: LabStore.data(of: run.id).path, out: out.path, scratch: run.scratch))
        for event in trained { record.apply(event) }
        #expect(record.state == .done, "\(trained.last.map { "\($0)" } ?? "nothing was said")")
        #expect(record.step == 80 && record.saved == 80)
        // Every number in it is its own, and learning.
        #expect(record.parameters > 1_000_000 && record.trainable == record.parameters)
        #expect(abs(Double(record.parameters) - Double(LabSize.tiny.parameters(of: model))) < Double(record.parameters) * 0.1,
                "made \(record.parameters), expected about \(LabSize.tiny.parameters(of: model))")
        let first = try #require(record.checks.first), last = try #require(record.checks.last)
        #expect(first.loss > 9 && last.loss < first.loss * 0.6, "the error went from \(first.loss) to \(last.loss)")

        // What it left is a whole model the lab reads like any other, with nothing of the trainer's lying about.
        let made = try #require(LabModelReader.read(folder: out.path))
        #expect(made.width == 128 && made.layers == 4 && made.bits == nil && made.vocabulary == model.vocabulary)
        #expect(LabStore.checkpoint(of: run.id)?.lastPathComponent == "model.safetensors")
        let left = try FileManager.default.contentsOfDirectory(atPath: out.path)
        #expect(!left.contains { $0.hasSuffix("_adapters.safetensors") } && left.contains("config.json") && left.contains("tokenizer.json"))

        // Carried on from its checkpoint, it starts where it stopped, not from guessing.
        var more = settings
        more.steps = 20
        let carried = await collect(more.arguments(model: model.folder, data: LabStore.data(of: run.id).path, out: out.path,
                                                   resume: out.appendingPathComponent("model.safetensors").path, scratch: run.scratch))
        var again = run
        for event in carried { again.apply(event) }
        #expect(again.state == .done, "\(carried.last.map { "\($0)" } ?? "nothing was said")")
        #expect((again.checks.first?.loss ?? 99) < first.loss * 0.7)

        // It writes, in words it read.
        let wrote = await collect(ModelLab.answerArguments("The lighthouse keeper", run: record, tuned: true)).reduce(into: "") { text, event in
            if case .text(let part) = event { text += part }
        }
        #expect(!wrote.isEmpty)
        #expect(["counts", "dawn", "log", "writes"].contains { wrote.contains($0) }, "it wrote: \(wrote)")
    }
}
