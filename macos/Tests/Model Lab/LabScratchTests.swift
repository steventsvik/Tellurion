import Foundation
import Testing
@testable import Ghostty

/// A model made from nothing: how big it is, what it reads, and how its run is started
/// and used. Nothing here starts Python or trains anything.
struct LabScratchTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lab-scratch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    /// A model the size and shape of a small real one: a token table and 24 alike layers.
    private func qwen(tied: Bool = true) -> LabModel {
        var model = LabModel(folder: "/models/qwen", name: "mlx-community/Qwen2.5-0.5B-Instruct-4bit")
        model.width = 896
        model.layers = 24
        model.heads = 14
        model.vocabulary = 151_936
        model.tensors = [LabTensor(name: "model.embed_tokens.weight", shape: [151_936, 896], dtype: "F32")]
            + (tied ? [] : [LabTensor(name: "lm_head.weight", shape: [151_936, 896], dtype: "F32")])
            + (0..<24).map { LabTensor(name: "model.layers.\($0).mlp.weight", shape: [14_912, 1000], dtype: "F32") }
        return model
    }

    // MARK: How big

    @Test func aBlankModelsSizeIsWorkedOutFromTheOneItCopies() {
        let model = qwen()
        #expect(LabSize.canResize(model))
        // The token table at the new width, and layers that shrink with its square.
        let tiny = LabSize.tiny.parameters(of: model)
        #expect(tiny == 151_936 * 128 + Int(Double(14_912_000) * (128.0 / 896) * (128.0 / 896) * 4))
        #expect(LabSize.small.parameters(of: model) > tiny && LabSize.medium.parameters(of: model) > LabSize.small.parameters(of: model))
        #expect(LabSize.own.parameters(of: model) == model.parameters)
        // Two tables where the model keeps two.
        #expect(LabSize.tiny.parameters(of: qwen(tied: false)) - tiny == 151_936 * 128)
    }

    @Test func aModelThatDoesntDescribeItsDesignIsOnlyMadeAtItsOwnSize() {
        var model = qwen()
        model.heads = nil
        #expect(!LabSize.canResize(model))
        #expect(LabSize.tiny.parameters(of: model) == model.parameters)
    }

    @Test func aModelThatLiesAboutItsSizeIsStillCounted() {
        // As many arrays as are kept, each as big as one may say it is, in a model that
        // says it's one number wide: every sum on the way to "does it fit" has to hold.
        var model = qwen()
        model.width = 1
        model.layers = 1
        model.bits = 1
        model.tensors = (0..<LabModelReader.mostTensors).map {
            LabTensor(name: "model.layers.\($0).mlp.weight", shape: [LabModelReader.mostNumbers], dtype: "U32")
        }
        #expect(model.parameters == LabModelReader.mostTensors * LabModelReader.mostNumbers * 32)
        for size in LabSize.allCases {
            let count = size.parameters(of: model)
            #expect(count > 0)
            #expect(LabFit.of(blankParameters: count, memory: 16_000_000_000) == .tooBig)
        }
    }

    @Test func fitCountsWhatLearningKeepsBesideEachNumber() {
        let memory: UInt64 = 16_000_000_000
        #expect(LabFit.needed(blankParameters: 20_000_000) == 2_320_000_000)
        #expect(LabFit.of(blankParameters: 20_000_000, memory: memory) == .comfortable)
        #expect(LabFit.of(blankParameters: 500_000_000, memory: memory) == .tight)
        #expect(LabFit.of(blankParameters: 7_000_000_000, memory: memory) == .tooBig)
    }

    @Test func aShapeFromAFileIsBroughtIntoRange() {
        var shape = LabShape(size: .small, raw: true)
        #expect(shape.width == 256 && shape.depth == 6 && shape.heads == 8)
        shape.width = 9_999_999
        shape.depth = -3
        shape.heads = 100_000
        #expect(shape.checked.width == 8192 && shape.checked.depth == 0 && shape.checked.heads == 256)
        let own = LabShape(size: .own, raw: false)
        #expect(own.width == 0 && own.depth == 0 && own.heads == 0)
    }

    // MARK: How hard

    @Test func presetsScaleWithWhatThereIsToRead() {
        let little = LabPreset.balanced.scratchSettings(tokens: 10_000, size: .tiny)
        #expect(little.steps == 600 && little.batch == 16 && little.length == 256 && little.rate == 1e-3)
        #expect(little.layers == -1 && !little.answersOnly)
        let more = LabPreset.balanced.scratchSettings(tokens: 2_000_000, size: .small)
        #expect(more.steps == 2_000_000 / 512 * 6 / 8 && more.batch == 8 && more.length == 512)
        #expect(LabPreset.quick.scratchSettings(tokens: 2_000_000, size: .small).steps < more.steps)
        #expect(LabPreset.thorough.scratchSettings(tokens: 500_000_000, size: .own).steps == 20_000)
        #expect(LabPreset.thorough.scratchSettings(tokens: 500_000_000, size: .own).batch == 2)
    }

    @Test func theRunnersArgumentsAskForABlankModel() {
        var settings = LabSettings()
        settings.steps = 800
        settings.rate = 6e-4
        let arguments = settings.arguments(model: "/models/a b", data: "/d", out: "/o/model", resume: "/o/model/model.safetensors",
                                           scratch: LabShape(size: .small, raw: true))
        func value(_ flag: String) -> String? { arguments.firstIndex(of: flag).map { arguments[$0 + 1] } }
        #expect(arguments.first == "train" && value("--kind") == "scratch")
        #expect(value("--model") == "/models/a b" && value("--out") == "/o/model" && value("--iters") == "800")
        #expect(value("--width") == "256" && value("--depth") == "6" && value("--heads") == "8")
        #expect(value("--resume") == "/o/model/model.safetensors" && value("--save") == "80")
        // Nothing of an adapter's: it learns from everything it reads.
        #expect(!arguments.contains("--mask-prompt") && !arguments.contains("--rank") && !arguments.contains("--layers"))
    }

    // MARK: What it reads

    @Test func aFolderGivesItsTextAndNothingElse() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let outside = try scratch()
        defer { try? FileManager.default.removeItem(at: outside) }
        func write(_ name: String, _ data: Data) throws {
            let file = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        try write("notes.md", Data(String(repeating: "A line of notes.\n", count: 10).utf8))
        try write("src/main.swift", Data("print(\"hello\")\n".utf8))
        try write("picture.png", Data("not really a picture".utf8))
        try write("data.blob", Data([0x41, 0x00, 0x42, 0x00]))
        try write(".env", Data("TOKEN=abc\n".utf8))
        try write("keys/server.pem", Data("-----BEGIN-----\n".utf8))
        try write(".hidden/secret.txt", Data("hidden\n".utf8))
        try write("node_modules/pkg/index.js", Data("module.exports = 1\n".utf8))
        try write("empty.txt", Data())
        try Data("somewhere else entirely\n".utf8).write(to: outside.appendingPathComponent("far.txt"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.txt"),
                                                   withDestinationURL: outside.appendingPathComponent("far.txt"))

        let found = LabTextReader.files(in: folder).map(\.file.lastPathComponent)
        #expect(found == ["notes.md", "main.swift"])
        let source = try #require(LabTextReader.scan(folder))
        #expect(source.files == 2 && source.bytes == 170 + 15 && source.path == folder.path)
        // One file is a source too; a folder with no text is none.
        #expect(LabTextReader.scan(folder.appendingPathComponent("notes.md"))?.files == 1)
        #expect(LabTextReader.scan(folder.appendingPathComponent("keys")) == nil)
        #expect(LabTextReader.scan(folder.appendingPathComponent(".env")) == nil)
        #expect(LabTextReader.scan(folder.appendingPathComponent("gone")) == nil)

        let pieces = LabTextReader.pieces(from: [source], length: 30)
        #expect(pieces.joined(separator: "\n").contains("A line of notes.") && !pieces.joined().contains("TOKEN"))
        #expect(!pieces.joined().contains("somewhere else") && !pieces.joined().contains("module.exports"))
    }

    @Test func textIsCutAtLineEndsAndNeverThroughACharacter() {
        let lines = (0..<40).map { "Line number \($0) of the text." }.joined(separator: "\n")
        let pieces = LabTextReader.pieces(of: lines, bytes: 200)
        #expect(pieces.count > 3 && pieces.allSatisfy { $0.utf8.count <= 200 && $0.hasPrefix("Line number") && $0.hasSuffix("text.") })
        #expect(pieces.joined(separator: "\n") == lines)
        // No line ends to cut at: still whole characters, and nothing lost.
        let accents = String(repeating: "é", count: 490)
        let cut = LabTextReader.pieces(of: accents, bytes: 99)
        #expect(cut.joined() == accents && cut.allSatisfy { $0.utf8.count <= 99 && !$0.contains("\u{FFFD}") })
        #expect(LabTextReader.pieces(of: "short", bytes: 400) == ["short"])
        #expect(LabTextReader.pieces(of: "  \n ", bytes: 400).isEmpty)
    }

    @Test func tooLittleToReadIsSaidPlainly() {
        var dataset = LabDataset(name: "t")
        #expect(dataset.readingProblem == "Add something for it to read first.")
        dataset.texts = [LabTextSource(path: "/notes", files: 1, bytes: 4000)]
        #expect(dataset.readingTokens == 1000 && dataset.readingProblem?.contains("too little") == true)
        // Text is no examples: teaching a model still asks for those.
        #expect(dataset.problem == "Add some examples first.")
        dataset.texts = [LabTextSource(path: "/notes", files: 3, bytes: 400_000)]
        #expect(dataset.readingProblem == nil && dataset.readingNotes.count == 1)
        dataset.examples = [LabExample(prompt: "a", answer: "b")]
        #expect(dataset.readingNotes.count == 2)
        dataset.texts = [LabTextSource(path: "/books", files: 90, bytes: 40_000_000)]
        #expect(dataset.readingNotes.count == 1)
    }

    @Test func sourcesFromAFileAreKeptWithinReason() {
        let many = (0..<60).map { LabTextSource(path: "/texts/\($0)", files: -4, bytes: 10) }
        let cleaned = LabDataset.cleaned(many + [LabTextSource(path: "relative/path", files: 1, bytes: 1), many[0]])
        #expect(cleaned.count == LabDataset.mostTexts && cleaned.allSatisfy { $0.path.hasPrefix("/") && $0.files == 0 })
    }

    @Test func whatItReadsIsWrittenAsTextAndConversationsWithSomeHeldBack() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = (0..<200).map { "Sentence \($0) of a long text that goes on and on." }.joined(separator: "\n")
        try Data(text.utf8).write(to: folder.appendingPathComponent("book.txt"))
        let source = try #require(LabTextReader.scan(folder.appendingPathComponent("book.txt")))
        let dataset = LabDataset(name: "book", examples: [LabExample(prompt: "Who?", answer: "Me.")], texts: [source])
        let out = folder.appendingPathComponent("data")
        #expect(dataset.writeReading(to: out, length: 64))
        func lines(_ name: String) throws -> [[String: Any]] {
            try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8).split(separator: "\n")
                .map { try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
        }
        let train = try lines("train.jsonl"), held = try lines("valid.jsonl")
        let all = train + held
        #expect(held.count == max(all.count / 10, 1) && train.count > held.count)
        #expect(all.filter { $0["messages"] != nil }.count == 1 && all.filter { $0["text"] != nil }.count == all.count - 1)
        #expect(all.compactMap { $0["text"] as? String }.allSatisfy { $0.utf8.count <= 64 * 3 })
        // The same again gives the same split.
        let again = folder.appendingPathComponent("again")
        #expect(dataset.writeReading(to: again, length: 64))
        #expect(try Data(contentsOf: again.appendingPathComponent("valid.jsonl")) == Data(contentsOf: out.appendingPathComponent("valid.jsonl")))
        // Nothing to read is nothing written.
        #expect(!LabDataset(name: "empty").writeReading(to: folder.appendingPathComponent("none"), length: 64))
    }

    // MARK: Files from before

    @Test func aDraftAndARunFromBeforeStillOpen() throws {
        let draft = Data(#"{"name":"old","examples":[{"prompt":"a","answer":"b"}],"source":"pasted"}"#.utf8)
        let dataset = try JSONDecoder().decode(LabDataset.self, from: draft)
        #expect(dataset.examples.count == 1 && dataset.texts.isEmpty && dataset.source == "pasted")

        var run = LabRun(name: "r", model: "m", modelFolder: "/m", dataset: "d")
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as? [String: Any])
        #expect(json["scratch"] == nil)
        json.removeValue(forKey: "scratch")
        #expect(try JSONDecoder().decode(LabRun.self, from: JSONSerialization.data(withJSONObject: json)).scratch == nil)
        run.scratch = LabShape(size: .medium, raw: false)
        let back = try JSONDecoder().decode(LabRun.self, from: JSONEncoder().encode(run))
        #expect(back.scratch?.width == 512 && back.scratch?.raw == false && back.scratch?.size == .medium)
    }

    // MARK: Using what it made

    @Test func aBlankModelsRunSaysWhatItIsDoing() {
        var run = LabRun(name: "r", model: "m", modelFolder: "/m", dataset: "d")
        run.scratch = LabShape(size: .tiny, raw: true)
        run.apply(.loading("design"))
        #expect(run.phase == "Laying out a blank model")
        run.apply(.loading("data"))
        #expect(run.phase == "Reading what you gave it")
        run.apply(.check(step: 0, loss: 11.9))
        run.apply(.check(step: 400, loss: 4.1))
        #expect(run.verdict?.hasPrefix("It learned: its error on text it never read fell by 66%") == true)
    }

    @Test func aBlankModelIsAskedByItselfAndCarriesTextOn() {
        var run = LabRun(name: "r", model: "m", modelFolder: "/Users/x/my models/base", dataset: "d")
        run.scratch = LabShape(size: .tiny, raw: true)
        let made = LabStore.model(of: run.id).path
        var arguments = ModelLab.answerArguments("Once upon", run: run, tuned: true)
        #expect(arguments.contains("--raw") && !arguments.contains("--adapter"))
        #expect(arguments.firstIndex(of: "--model").map { arguments[$0 + 1] } == made)
        // One that was shown conversations is asked as a chat.
        run.scratch?.raw = false
        arguments = ModelLab.answerArguments("Who?", run: run, tuned: true)
        #expect(!arguments.contains("--raw"))
        let command = ModelLab.chatCommand(run)
        #expect(command.contains("--model '\(made)'") && !command.contains("--adapter-path") && !command.contains("my models"))
        // A taught model is asked as it always was.
        run.scratch = nil
        arguments = ModelLab.answerArguments("Who?", run: run, tuned: true)
        #expect(arguments.contains("--adapter") && arguments.contains("/Users/x/my models/base") && !arguments.contains("--raw"))
        #expect(!ModelLab.answerArguments("Who?", run: run, tuned: false).contains("--adapter"))
    }

    @Test func learningRatesOnOfferAlwaysHoldTheOneInUse() {
        #expect(LabTrainPage.rates(blank: true, with: 6e-4).contains(1e-3))
        #expect(LabTrainPage.rates(blank: false, with: 1e-4).count == 6)
        #expect(LabTrainPage.rates(blank: true, with: 5e-5).first == 5e-5)
    }
}
