import Foundation
import Testing
@testable import Ghostty

/// The Model Lab's own logic: reading a model's files, examples, a run's progress, and how
/// its Python is set up. Nothing here starts Python or trains anything.
struct ModelLabTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lab-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A safetensors file with this description and no weights after it.
    private func weights(_ tensors: [String: (dtype: String, shape: [Int])], metadata: [String: String] = [:]) throws -> Data {
        var header: [String: Any] = ["__metadata__": metadata]
        for (name, tensor) in tensors { header[name] = ["dtype": tensor.dtype, "shape": tensor.shape, "data_offsets": [0, 0]] }
        let json = try JSONSerialization.data(withJSONObject: header)
        var data = Data()
        var length = UInt64(json.count).littleEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(json)
        return data
    }

    private func model(in folder: URL, layers: Int = 3, bits: Int? = nil) throws {
        var config: [String: Any] = ["model_type": "qwen2", "num_hidden_layers": layers, "hidden_size": 8, "num_attention_heads": 2, "vocab_size": 100]
        if let bits { config["quantization"] = ["bits": bits, "group_size": 64] }
        try JSONSerialization.data(withJSONObject: config).write(to: folder.appendingPathComponent("config.json"))
        var tensors: [String: (dtype: String, shape: [Int])] = ["model.embed_tokens.weight": ("F16", [100, 8]), "lm_head.weight": ("F16", [100, 8]),
                                                                "model.norm.weight": ("F16", [8])]
        for layer in 0..<layers {
            tensors["model.layers.\(layer).self_attn.q_proj.weight"] = (bits == nil ? "F16" : "U32", [8, bits == nil ? 8 : 1])
            tensors["model.layers.\(layer).mlp.down_proj.weight"] = ("F16", [8, 16])
        }
        try weights(tensors, metadata: ["format": "mlx"]).write(to: folder.appendingPathComponent("model.safetensors"))
    }

    // MARK: A model's files

    @Test func aModelIsReadFromItsDescriptionAlone() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        try model(in: folder)
        let read = try #require(LabModelReader.read(folder: folder.path, name: "org/tiny"))
        #expect(read.name == "org/tiny" && read.kind == "qwen2" && read.layers == 3 && read.width == 8 && read.vocabulary == 100)
        #expect(read.tensors.count == 9)
        #expect(read.parameters == 800 + 800 + 8 + 3 * (64 + 128))
        #expect(read.bits == nil)
        #expect(LabModelReader.isMLX(folder, name: "org/tiny"))
    }

    @Test func alikeLayersAreOneBlockRepeated() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        try model(in: folder, layers: 12)
        let blocks = try #require(LabModelReader.read(folder: folder.path)).blocks
        #expect(blocks.map(\.title) == ["Embedding", "Layers 0–11", "Output"])
        #expect(blocks[1].times == 12)
        #expect(blocks[1].parts.map(\.name) == ["mlp.down_proj.weight", "self_attn.q_proj.weight"])
        #expect(blocks[1].total == 12 * (64 + 128))
        #expect(blocks[1].note.contains("Attention"))
        // The output head sorts before "model.layers" by name, and still comes last.
        #expect(blocks[2].parts.map(\.name).contains("lm_head.weight"))
    }

    @Test func aLayerThatDiffersIsItsOwnBlock() {
        let tensors = [LabTensor(name: "layers.0.a.weight", shape: [4, 4], dtype: "F16"), LabTensor(name: "layers.1.a.weight", shape: [4, 4], dtype: "F16"),
                       LabTensor(name: "layers.2.a.weight", shape: [8, 4], dtype: "F16")]
        #expect(LabModelReader.blocks(of: tensors).map(\.title) == ["Layers 0–1", "Layer 2"])
        #expect(LabModelReader.layer(of: "model.layers.10.self_attn.q_proj.weight")?.index == 10)
        #expect(LabModelReader.layer(of: "transformer.h.3.attn.c_attn.weight")?.part == "attn.c_attn.weight")
        #expect(LabModelReader.layer(of: "lm_head.weight") == nil)
        #expect(LabModelReader.natural("layers.2.x", "layers.10.x"))
    }

    @Test func packedWeightsAreCountedBackToFullSize() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        try model(in: folder, layers: 2, bits: 4)
        let read = try #require(LabModelReader.read(folder: folder.path))
        #expect(read.bits == 4)
        // Each packed 32-bit number holds eight 4-bit weights.
        #expect(read.parameters == 800 + 800 + 8 + 2 * (8 * 8 + 128))
        #expect(read.stored < read.parameters)
    }

    @Test func aFileThatIsntWeightsIsNothing() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("model.safetensors")
        // A length that runs far past the file, then one that's absurd.
        var long = UInt64(1_000_000).littleEndian
        try (withUnsafeBytes(of: &long) { Data($0) } + Data("{}".utf8)).write(to: file)
        #expect(LabModelReader.tensors(in: file).isEmpty)
        var huge = UInt64.max.littleEndian
        try withUnsafeBytes(of: &huge) { Data($0) }.write(to: file)
        #expect(LabModelReader.tensors(in: file).isEmpty)
        try Data("not weights".utf8).write(to: file)
        #expect(LabModelReader.tensors(in: file).isEmpty)
        #expect(LabModelReader.read(folder: folder.path) == nil, "no config.json")
        #expect(LabModelReader.tensors(header: Data(#"{"a":{"dtype":"F16","shape":[-1,4]},"b":{"dtype":"F16","shape":"x"}}"#.utf8)).isEmpty)
    }

    @Test func aShapeNoArrayCouldHaveIsLeftOut() throws {
        // Sizes that overflow when multiplied or added, one too big for any number, and
        // one past the most an array may say it holds; the honest ones beside them stay.
        let header = #"""
        {"a.weight":{"dtype":"F32","shape":[4611686018427387904]},"b.weight":{"dtype":"F32","shape":[4611686018427387904]},
         "c.weight":{"dtype":"F32","shape":[3037000500,3037000500]},"d.weight":{"dtype":"F32","shape":[9223372036854775807]},
         "e.weight":{"dtype":"F32","shape":[100000000001]},"f.weight":{"dtype":"F32","shape":[1000000,1000000]},
         "g.weight":{"dtype":"F32","shape":[2,2,2,2,2,2,2,4611686018427387904]},
         "most.weight":{"dtype":"U32","shape":[100000000000]},"none.weight":{"dtype":"F32","shape":[0,8]},"small.weight":{"dtype":"F32","shape":[4,8]}}
        """#
        let kept = LabModelReader.tensors(header: Data(header.utf8))
        #expect(kept.map(\.name) == ["most.weight", "none.weight", "small.weight"])
        #expect(LabModelReader.fits([]) && LabModelReader.fits([0, .max]) && !LabModelReader.fits([.max, 0]) && !LabModelReader.fits([-1]))

        // A whole model of them is read and counted.
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONSerialization.data(withJSONObject: ["model_type": "qwen2", "quantization": ["bits": 4]])
            .write(to: folder.appendingPathComponent("config.json"))
        var length = UInt64(header.utf8.count).littleEndian
        try (withUnsafeBytes(of: &length) { Data($0) } + Data(header.utf8)).write(to: folder.appendingPathComponent("model.safetensors"))
        let read = try #require(LabModelReader.read(folder: folder.path))
        #expect(read.stored == 100_000_000_000 + 32)
        // Each packed number is counted as the eight weights it holds.
        #expect(read.parameters == 800_000_000_000 + 32)
        #expect(read.blocks.map(\.total).reduce(0, +) == read.stored)
        #expect(LabFormat.count(read.parameters) == "800B")
    }

    @Test func aModelThatBringsItsOwnPythonIsNotAModelHere() throws {
        let cache = try scratch()
        defer { try? FileManager.default.removeItem(at: cache) }
        func snapshot(_ name: String) throws -> URL {
            let url = cache.appendingPathComponent("models--mlx-community--\(name)/snapshots/abc", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try model(in: url)
            return url
        }
        func set(_ folder: URL, _ file: String, _ change: (inout [String: Any]) -> Void) throws {
            let url = folder.appendingPathComponent(file)
            var json = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any]) ?? [:]
            change(&json)
            try JSONSerialization.data(withJSONObject: json).write(to: url)
        }
        let plain = try snapshot("Plain")
        try set(plain, "tokenizer_config.json") { $0["tokenizer_class"] = "Qwen2Tokenizer" }
        // What other libraries read for their own loading doesn't count against a model.
        try set(plain, "config.json") { $0["auto_map"] = ["AutoConfig": "configuration.Config"] }
        let namedModel = try snapshot("Named")
        try set(namedModel, "config.json") { $0["model_file"] = "model.py" }
        let empty = try snapshot("Empty")
        try set(empty, "config.json") { $0["model_file"] = NSNull() }
        let mappedModel = try snapshot("Mapped")
        try set(mappedModel, "tokenizer_config.json") { $0["auto_map"] = ["AutoTokenizer": ["tokenization.Mine", NSNull()] as [Any]] }
        let broken = try snapshot("Broken")
        try Data("not json".utf8).write(to: broken.appendingPathComponent("tokenizer_config.json"))

        #expect(LabModelReader.read(folder: plain.path) != nil)
        #expect(LabModelReader.refusal(folder: plain.path) == nil)
        let named = "Python of its own (model_file in its config.json)", mapped = "Python of its own (auto_map in its tokenizer_config.json)"
        for (folder, why) in [(namedModel, named), (empty, named), (mappedModel, mapped), (broken, "its tokenizer_config.json can't be read")] {
            #expect(LabModelReader.read(folder: folder.path) == nil, "\(why)")
            let refusal = try #require(LabModelReader.refusal(folder: folder.path))
            #expect(refusal.contains(why) && refusal.hasPrefix("The lab won't load abc: "))
        }
        // None of them is offered among the downloaded models.
        #expect(LabModelReader.downloaded(in: cache).map(\.name) == ["mlx-community/Plain"])
        // Settings that can't be read can't be checked, so the chat doesn't load them either.
        try Data("not json".utf8).write(to: plain.appendingPathComponent("config.json"))
        #expect(LabModelReader.refusal(folder: plain.path)?.contains("its config.json can't be read") == true)
        #expect(LabModelReader.refusal(folder: cache.appendingPathComponent("nowhere").path) != nil)
    }

    @Test func theChatIsCheckedWhereItLoadsFrom() {
        var taught = run()
        taught.modelFolder = "/models/tiny"
        #expect(ModelLab.chatFolder(taught) == "/models/tiny")
        #expect(ModelLab.chatCommand(taught).contains("--model '\(ModelLab.chatFolder(taught))'"))
    }

    @Test func downloadedModelsAreFoundInTheCache() throws {
        let cache = try scratch()
        defer { try? FileManager.default.removeItem(at: cache) }
        let snapshot = cache.appendingPathComponent("models--mlx-community--Tiny-4bit/snapshots/abc", isDirectory: true)
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try model(in: snapshot)
        // One that isn't MLX's (no mark in its weights, not from the community's conversions).
        let other = cache.appendingPathComponent("models--someone--bert/snapshots/abc", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["model_type": "bert"]).write(to: other.appendingPathComponent("config.json"))
        try weights(["a.weight": ("F32", [2, 2])]).write(to: other.appendingPathComponent("model.safetensors"))
        let found = LabModelReader.downloaded(in: cache)
        #expect(found.map(\.name) == ["mlx-community/Tiny-4bit"])
    }

    @Test func aModelIsListedOnceWithYourOwnFoldersFirst() {
        let mine = LabModel(folder: "/models/mine", name: "mine"), cached = LabModel(folder: "/cache/a", name: "org/a")
        #expect(ModelLab.merged([mine], [cached, mine]).map(\.folder) == ["/models/mine", "/cache/a"])
        #expect(ModelLab.merged([], [cached]).map(\.name) == ["org/a"])
    }

    @Test func fitIsJudgedAgainstThisMacsMemory() {
        let gigabyte: Int64 = 1_000_000_000
        #expect(LabFit.of(modelBytes: 300_000_000, memory: 16 * 1_000_000_000) == .comfortable)
        #expect(LabFit.of(modelBytes: 5 * gigabyte, memory: 16 * 1_000_000_000) == .tight)
        #expect(LabFit.of(modelBytes: 20 * gigabyte, memory: 16 * 1_000_000_000) == .tooBig)
        #expect(LabFormat.count(494_032_768) == "494M" && LabFormat.count(3_100_000_000) == "3.1B" && LabFormat.count(950) == "950")
        #expect(LabFormat.size(290_000_000) == "290 MB" && LabFormat.size(4_300_000_000) == "4.3 GB")
        #expect(LabFormat.time(45) == "45s" && LabFormat.time(200) == "3m 20s" && LabFormat.time(3900) == "1h 05m")
        #expect(LabFormat.shape([896, 4096]) == "896 × 4096")
    }

    // MARK: Examples

    @Test func examplesAreReadFromTheUsualShapes() {
        let lines = """
        {"messages":[{"role":"system","content":"Be brief."},{"role":"user","content":"Hi"},{"role":"assistant","content":"Hello."}]}
        {"prompt":"2+2?","completion":"4"}
        {"instruction":"Translate","input":"chat","output":"cat"}
        not json
        {"something":"else"}
        """
        let read = LabImport.json(lines)
        #expect(read.examples.map(\.prompt) == ["Hi", "2+2?", "Translate\n\nchat"])
        #expect(read.examples.map(\.answer) == ["Hello.", "4", "cat"])
        #expect(read.examples[0].system == "Be brief.")
        #expect(read.skipped == 2)
        #expect(read.problem == nil)
        // One list instead of lines.
        #expect(LabImport.json(#"[{"question":"a","answer":"b"}]"#).examples.count == 1)
        #expect(LabImport.json("nothing here").problem != nil)
    }

    @Test func aLongConversationGivesOneExamplePerAnswer() {
        let messages: [[String: Any]] = [["role": "user", "content": "one"], ["role": "user", "content": "more"],
                                         ["role": "assistant", "content": [["type": "text", "text": "first"]]],
                                         ["role": "assistant", "content": "stray"], ["role": "user", "content": "two"],
                                         ["role": "assistant", "content": "second"]]
        let found = LabImport.conversation(messages)
        #expect(found.map(\.prompt) == ["one\n\nmore", "two"])
        #expect(found.map(\.answer) == ["first", "second"])
    }

    @Test func aTableIsItsFirstTwoColumns() {
        let csv = "prompt,answer\n\"Hello, there\",\"Hi \"\"friend\"\"\"\nline two,\"spans\nlines\"\nonly one column\n"
        let read = LabImport.table(csv, separator: ",")
        #expect(read.examples.map(\.prompt) == ["Hello, there", "line two"])
        #expect(read.examples.map(\.answer) == ["Hi \"friend\"", "spans\nlines"])
        #expect(read.skipped == 1)
        #expect(LabImport.table("a\tb\n", separator: "\t").examples.count == 1)
    }

    @Test func pastedTextIsBlocksOrArrows() {
        let blocks = LabImport.pasted("Q: Status?\nA: All good.\nNothing to report.\n\nSecond one\nIts answer")
        #expect(blocks.examples.map(\.prompt) == ["Status?", "Second one"])
        #expect(blocks.examples[0].answer == "All good.\nNothing to report.")
        let arrows = LabImport.pasted("hi => hello\nbye => goodbye")
        #expect(arrows.examples.map(\.answer.trimmed) == ["hello", "goodbye"])
        #expect(LabImport.pasted(#"{"prompt":"a","completion":"b"}"#).examples.count == 1)
        #expect(LabImport.pasted("just one line").problem != nil)
    }

    @Test func aSessionGivesWhatWasAskedAndTheLastAnswer() {
        func line(_ type: String, _ content: Any, more: [String: Any] = [:]) -> String {
            var entry: [String: Any] = ["type": type, "message": ["role": type, "content": content]]
            entry.merge(more) { $1 }
            return String(decoding: (try? JSONSerialization.data(withJSONObject: entry)) ?? Data(), as: UTF8.self)
        }
        let text = [
            line("user", "Fix the login bug"),
            line("assistant", [["type": "text", "text": "Looking."], ["type": "tool_use", "id": "t", "name": "Read", "input": [:] as [String: Any]]]),
            line("user", [["type": "tool_result", "tool_use_id": "t", "content": "secret file contents"]]),
            line("assistant", [["type": "text", "text": "Fixed: the token check was inverted."]]),
            line("user", "<command-name>/clear</command-name>"),
            line("user", "side question", more: ["isSidechain": true]),
            line("user", "Thanks, now add a test"),
            line("assistant", "Added."),
            line("user", "asked but never answered"),
        ].joined(separator: "\n")
        let found = LabImport.transcript(text)
        #expect(found.map(\.prompt) == ["Fix the login bug", "Thanks, now add a test"])
        #expect(found.map(\.answer) == ["Fixed: the token check was inverted.", "Added."])
        // What a tool printed is never part of an example.
        #expect(!found.contains { $0.prompt.contains("secret") || $0.answer.contains("secret") })
    }

    @Test func examplesAreCleanedAndSplitTheSameWayEachTime() throws {
        let raw = [LabExample(prompt: " a ", answer: " b "), LabExample(prompt: "a", answer: "b"), LabExample(prompt: "", answer: "x"),
                   LabExample(prompt: "long", answer: String(repeating: "z", count: LabDataset.longest + 1)), LabExample(prompt: "c", answer: "d")]
        let (kept, dropped) = LabDataset.cleaned(raw)
        #expect(kept.map(\.prompt) == ["a", "c"] && dropped == 3)

        let many = (0..<45).map { LabExample(prompt: "q\($0)", answer: "a\($0)") }
        let first = LabDataset.split(many, seed: 7), again = LabDataset.split(many, seed: 7), other = LabDataset.split(many, seed: 8)
        #expect(first.held.count == 4 && first.train.count == 41)
        #expect(first.train.map(\.prompt) == again.train.map(\.prompt))
        #expect(first.train.map(\.prompt) != other.train.map(\.prompt))
        #expect(Set(first.train.map(\.prompt)).isDisjoint(with: first.held.map(\.prompt)))

        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(LabDataset(name: "t", examples: many).write(to: folder))
        let lines = try String(contentsOf: folder.appendingPathComponent("train.jsonl"), encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 41)
        let object = try #require(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        let messages = try #require(object["messages"] as? [[String: String]])
        #expect(messages.map { $0["role"] } == ["user", "assistant"])
        #expect(try String(contentsOf: folder.appendingPathComponent("valid.jsonl"), encoding: .utf8).split(separator: "\n").count == 4)
    }

    @Test func tooFewExamplesIsSaidPlainly() {
        var dataset = LabDataset(name: "t")
        #expect(dataset.problem != nil)
        dataset.examples = (0..<9).map { LabExample(prompt: "q\($0)", answer: "a\($0)") }
        #expect(dataset.problem?.contains("too few") == true)
        dataset.examples.append(LabExample(prompt: "q9", answer: "a9"))
        #expect(dataset.problem == nil)
        #expect(dataset.notes.contains { $0.contains("fewer than 50") })
        dataset.examples = (0..<40).map { LabExample(prompt: "q\($0)", answer: "same") }
        #expect(dataset.notes.contains { $0.contains("share the same answer") })
    }

    // MARK: A run

    /// Lines as the runner really printed them, in a run on this Mac.
    private let printed = [
        #"{"event": "hello", "python": "3.12.13", "mlx": "0.32.5", "mlx_lm": "0.32.2"}"#,
        #"{"event": "loading", "what": "model"}"#,
        #"{"event": "started", "examples": 50, "held_back": 10, "steps": 40, "resumed": false}"#,
        #"{"event": "check", "step": 0, "loss": 5.6982808113098145, "seconds": 1.54}"#,
        #"{"event": "model", "layers": 24, "training_layers": 8, "parameters": 77252992, "trainable": 1466368}"#,
        #"{"event": "train", "step": 5, "of": 40, "loss": 2.151169204711914, "rate": 9.99e-05, "steps_per_second": 1.40, "tokens_per_second": 158.7, "tokens": 566, "memory": 0.622, "seconds": 5.8}"#,
        #"{"event": "train", "step": 20, "of": 40, "loss": 0.133, "rate": 9.99e-05, "steps_per_second": 25.3, "tokens_per_second": 2823.5, "tokens": 2246, "memory": 0.622, "seconds": 6.6}"#,
        #"{"event": "saved", "step": 20, "file": "/x/adapters.safetensors"}"#,
        #"{"event": "check", "step": 39, "loss": 0.0934, "seconds": 0.12}"#,
        #"{"event": "train", "step": 40, "of": 40, "loss": 0.0835, "rate": 9.99e-05, "steps_per_second": 24.9, "tokens_per_second": 2807.6, "tokens": 4500, "memory": 0.622, "seconds": 7.5}"#,
        #"{"event": "done", "adapter": "/x", "seconds": 7.5, "memory": 0.622}"#,
    ]

    private func run(steps: Int = 40) -> LabRun {
        var run = LabRun(name: "pirate", model: "org/tiny", modelFolder: "/m", dataset: "pirate")
        run.settings.steps = steps
        return run
    }

    @Test func aRunFollowsWhatTheRunnerPrints() {
        var run = run()
        for line in printed.dropLast() {
            if let event = LabEvent.parse(line) { run.apply(event) }
        }
        #expect(run.state == .running && run.step == 40 && run.saved == 20)
        #expect(run.points.map(\.step) == [5, 20, 40] && run.checks.map(\.step) == [0, 39])
        #expect(run.parameters == 77_252_992 && run.trainable == 1_466_368)
        #expect(run.memory == 0.622 && run.fraction == 1)
        run.apply(LabEvent.parse(printed.last ?? "") ?? .stopped)
        #expect(run.state == .done && run.saved == 40 && run.hasResult)
        #expect(run.verdict?.contains("learned your examples well") == true)
    }

    @Test func oddLinesAreNotEvents() {
        #expect(LabEvent.parse("Fetching 9 files: 100%") == nil)
        #expect(LabEvent.parse(#"{"event":"mystery"}"#) == nil)
        #expect(LabEvent.parse(#"{"no":"event"}"#) == nil)
        #expect(LabEvent.parse(#"{"event":"error"}"#) == .failed("It stopped without saying why."))
        #expect(LabEvent.parse(#"{"event":"train","step":"x","loss":null}"#) == .train(.init(step: 0, of: 0, loss: 0, stepsPerSecond: 0, tokensPerSecond: 0, tokens: 0, memory: 0, seconds: 0)))
        #expect(LabEvent.parse(#"{"event":"text","text":" arr"}"#) == .text(" arr"))
    }

    @Test func timeLeftAndStatesReadSensibly() {
        var run = run(steps: 300)
        #expect(run.remaining == nil)
        run.apply(.train(.init(step: 100, of: 300, loss: 1, stepsPerSecond: 4, tokensPerSecond: 500, tokens: 1, memory: 2, seconds: 30)))
        #expect(run.remaining == 50)
        run.state = .paused
        run.apply(.train(.init(step: 105, of: 300, loss: 0.9, stepsPerSecond: 4, tokensPerSecond: 500, tokens: 1, memory: 2, seconds: 31)))
        #expect(run.state == .paused, "a line that was already on its way doesn't un-pause it")
        run.apply(.stopped)
        #expect(run.state == .stopped && !run.hasResult)
        run.apply(.failed("out of memory"))
        #expect(run.state == .failed && run.problem == "out of memory")
    }

    @Test func aRunThatWasCutShortSaysSo() {
        var early = run()
        early.state = .running
        early.interrupted()
        #expect(early.state == .failed && early.problem != nil)
        var later = run()
        later.state = .running
        later.saved = 20
        later.interrupted()
        #expect(later.state == .stopped && later.problem == nil && later.hasResult)
        var finished = run()
        finished.state = .done
        finished.interrupted()
        #expect(finished.state == .done)
    }

    @Test func memorisingIsNoticed() {
        var run = run(steps: 400)
        for (step, loss) in [(10, 2.0), (100, 0.8), (200, 0.3), (300, 0.1)] { run.apply(.train(.init(step: step, of: 400, loss: loss, stepsPerSecond: 1, tokensPerSecond: 1, tokens: 1, memory: 1, seconds: 1))) }
        for (step, loss) in [(0, 2.1), (100, 0.9), (200, 1.0), (300, 1.4)] { run.apply(.check(step: step, loss: loss)) }
        #expect(run.isMemorising)
        #expect(run.verdict?.contains("memorise") == true)
    }

    @Test func aLongRunsChartStaysSmall() {
        var run = run(steps: 20_000)
        for step in stride(from: 5, through: 20_000, by: 5) {
            run.apply(.train(.init(step: step, of: 20_000, loss: 1, stepsPerSecond: 1, tokensPerSecond: 1, tokens: 1, memory: 1, seconds: 1)))
        }
        #expect(run.points.count <= LabRun.mostPoints)
        #expect(run.points.last?.step == 20_000 && run.points.first?.step == 5)
        #expect(zip(run.points, run.points.dropFirst()).allSatisfy { $0.step < $1.step })
    }

    @Test func aCarriedOnRunCountsOnFromWhereItWas() {
        let event = ModelLab.shifted(.train(.init(step: 5, of: 100, loss: 1, stepsPerSecond: 1, tokensPerSecond: 1, tokens: 1, memory: 1, seconds: 1)), by: 200, of: 300)
        #expect(event == .train(.init(step: 205, of: 300, loss: 1, stepsPerSecond: 1, tokensPerSecond: 1, tokens: 1, memory: 1, seconds: 1)))
        #expect(ModelLab.shifted(.saved(step: 50), by: 200, of: 300) == .saved(step: 250))
        #expect(ModelLab.shifted(.check(step: 0, loss: 2), by: 200, of: 300) == .check(step: 200, loss: 2))
        #expect(ModelLab.shifted(.saved(step: 50), by: 0, of: 300) == .saved(step: 50))
    }

    // MARK: Settings

    @Test func presetsScaleWithTheExamples() {
        let few = LabPreset.balanced.settings(examples: 20, longest: 100, modelBytes: 300_000_000)
        #expect(few.steps == 150 && few.batch == 4 && few.layers == 16 && few.length == 256)
        let many = LabPreset.balanced.settings(examples: 5000, longest: 900, modelBytes: 4_000_000_000)
        #expect(many.steps == 1000 && many.batch == 2 && many.length == 1024)
        let quick = LabPreset.quick.settings(examples: 200, longest: 3000, modelBytes: 300_000_000)
        #expect(quick.steps == 90 && quick.layers == 8 && quick.length == 2048)
        let thorough = LabPreset.thorough.settings(examples: 200, longest: 100, modelBytes: 300_000_000)
        #expect(thorough.layers == -1 && thorough.rank == 16 && thorough.rate == 5e-5 && thorough.steps == 300)
    }

    @Test func settingsFromAFileAreBroughtIntoRange() {
        var settings = LabSettings()
        settings.steps = 9_999_999
        settings.rank = -4
        settings.rate = .nan
        settings.batch = 0
        settings.length = 1
        settings.layers = -9
        let checked = settings.checked
        #expect(checked.steps == 20_000 && checked.rank == 1 && checked.rate == 1e-4 && checked.batch == 1 && checked.length == 64 && checked.layers == -1)
    }

    @Test func theRunnersArgumentsCarryEverySetting() {
        var settings = LabSettings()
        settings.steps = 200
        let arguments = settings.arguments(model: "/models/a b", data: "/d", out: "/o", resume: "/o/adapters.safetensors")
        #expect(arguments.first == "train")
        func value(_ flag: String) -> String? { arguments.firstIndex(of: flag).map { arguments[$0 + 1] } }
        #expect(value("--model") == "/models/a b" && value("--iters") == "200" && value("--layers") == "16" && value("--rank") == "8")
        #expect(value("--evaluate") == "20" && value("--save") == "20" && value("--report") == "5")
        #expect(value("--resume") == "/o/adapters.safetensors")
        #expect(arguments.contains("--mask-prompt"))
        settings.answersOnly = false
        #expect(!settings.arguments(model: "m", data: "d", out: "o").contains("--mask-prompt"))
    }

    // MARK: Its own Python

    @Test func theEnvironmentIsMadeWithWhatIsThere() throws {
        let withUV = try #require(LabEnvironment.steps(uv: "/opt/homebrew/bin/uv", python: nil, folder: "/lab/env"))
        #expect(withUV.map(\.tool) == ["/opt/homebrew/bin/uv", "/opt/homebrew/bin/uv"])
        #expect(withUV[0].arguments.prefix(2) == ["venv", "/lab/env"])
        #expect(withUV[1].arguments.contains("/lab/env/bin/python") && withUV[1].arguments.last == LabEnvironment.package)
        let withPython = try #require(LabEnvironment.steps(uv: nil, python: "/opt/homebrew/bin/python3", folder: "/lab/env"))
        #expect(withPython.first?.arguments == ["-m", "venv", "/lab/env"])
        #expect(withPython.last?.tool == "/lab/env/bin/python")
        #expect(LabEnvironment.steps(uv: nil, python: nil) == nil)
    }

    @Test func aRunsProcessGetsOnlyWhatItNeeds() {
        let own = ["PATH": "/opt/anaconda3/bin:/usr/bin", "PYTHONPATH": "/somewhere", "CONDA_PREFIX": "/opt/anaconda3", "HF_HOME": "/Volumes/big/hf",
                   "GHOSTTY_EXTREME_EVENT_TOKEN": "secret", "ANTHROPIC_API_KEY": "sk-secret", "HTTPS_PROXY": "http://proxy:8080"]
        let environment = LabEnvironment.processEnvironment(own)
        #expect(environment["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(environment["HF_HOME"] == "/Volumes/big/hf" && environment["HTTPS_PROXY"] == "http://proxy:8080")
        #expect(environment["PYTHONPATH"] == nil && environment["CONDA_PREFIX"] == nil)
        #expect(!environment.values.contains { $0.contains("secret") })
    }

    @Test func aSilentCrashIsExplained() {
        #expect(LabProcess.explain(status: 9, errors: "").contains("out of memory"))
        #expect(LabProcess.explain(status: 1, errors: "Traceback…\n[METAL] Command buffer execution failed: Insufficient Memory").contains("out of memory"))
        let other = LabProcess.explain(status: 1, errors: "train: 40%|████ | 4/10 [00:01<00:02, 3.1it/s]\nValueError: bad shape\n")
        #expect(other.contains("ValueError: bad shape"))
    }

    @Test func chattingWithAResultQuotesItsPaths() {
        var run = run()
        run.modelFolder = "/Users/x/my models/tiny"
        let command = ModelLab.chatCommand(run)
        #expect(command.contains("--model '/Users/x/my models/tiny'"))
        #expect(command.contains("--adapter-path '"))
        #expect(command.hasPrefix("env -u PYTHONPATH -u PYTHONHOME '"))
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
