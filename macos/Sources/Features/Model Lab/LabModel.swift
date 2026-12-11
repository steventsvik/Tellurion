#if os(macOS)
import Foundation

/// One array of numbers in a model's weights, as its file describes it.
struct LabTensor: Equatable {
    let name: String
    let shape: [Int]
    let dtype: String

    /// How many numbers it holds.
    var count: Int { shape.reduce(1) { $0.multipliedReportingOverflow(by: max($1, 0)).partialValue } }
}

/// A part of a model you can point at: its embedding, one kind of layer, its output head.
struct LabBlock: Identifiable, Equatable {
    struct Part: Identifiable, Equatable {
        /// "self_attn.q_proj.weight"
        let name: String
        let shape: [Int]
        let count: Int

        var id: String { name }
    }

    let id: String
    let title: String
    /// What it does, in a line.
    let note: String
    /// How many times it's repeated (a model's layers are mostly the same block over and over).
    let times: Int
    let parts: [Part]

    /// The numbers in one copy of it.
    var count: Int { parts.reduce(0) { $0 + $1.count } }
    var total: Int { count * times }
}

/// What a model's own files say about it, read without loading its weights.
struct LabModel: Identifiable, Equatable {
    /// Its folder.
    let folder: String
    /// "mlx-community/Qwen2.5-0.5B-Instruct-4bit", or the folder's name.
    let name: String
    /// The architecture's name ("qwen2", "llama").
    var kind: String?
    var layers: Int?
    var width: Int?
    var heads: Int?
    var vocabulary: Int?
    var context: Int?
    /// Bits per weight when the weights are packed smaller (4-bit, 8-bit); nil at full size.
    var bits: Int?
    /// Every array in its weight files.
    var tensors: [LabTensor] = []
    /// Its weight files' size.
    var bytes: Int64 = 0

    var id: String { folder }

    /// The numbers stored in its files. For packed weights that's fewer than the model's
    /// real parameters (several fit in each stored number); see `parameters`.
    var stored: Int { tensors.reduce(0) { $0 + $1.count } }

    /// Roughly how many parameters it has. Packed weights are counted back to full size:
    /// a 4-bit model keeps eight weights in each 32-bit number.
    var parameters: Int {
        guard let bits, bits > 0, bits < 32 else { return stored }
        return tensors.reduce(0) { sum, tensor in
            sum + (tensor.dtype == "U32" && tensor.name.hasSuffix(".weight") ? tensor.count * 32 / bits : tensor.count)
        }
    }

    /// Its parts, top to bottom: what comes before the layers, the layers (alike ones as
    /// one block, repeated), what comes after.
    var blocks: [LabBlock] { LabModelReader.blocks(of: tensors) }
}

/// How well a model fits in this Mac's memory while it's being trained.
enum LabFit: Equatable {
    case comfortable, tight, tooBig

    /// A guess at the memory training takes: the weights, the same again for what's worked
    /// out along the way at a small batch, and room for the rest of the process. Measured
    /// runs land near it; it's a guide, not a promise.
    static func needed(modelBytes: Int64) -> Int64 {
        modelBytes * 2 + 1_500_000_000
    }

    static func of(modelBytes: Int64, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> LabFit {
        let needed = Double(self.needed(modelBytes: modelBytes)), all = Double(memory)
        if needed <= all * 0.5 { return .comfortable }
        return needed <= all * 0.8 ? .tight : .tooBig
    }

    var line: String {
        switch self {
        case .comfortable: return "Fits comfortably on this Mac"
        case .tight: return "Fits, but close other heavy apps first"
        case .tooBig: return "Too big to train on this Mac"
        }
    }
}

enum LabModelReader {
    /// The most of a weight file's description that's read: it lists every array, and a
    /// file is somebody else's until it's been read.
    static let largestHeader = 64 * 1024 * 1024
    /// The most arrays kept from one model.
    static let mostTensors = 20_000
    /// The most numbers one array may say it holds. No real model comes near it, and with
    /// it every sum made of these counts stays far inside what an Int can hold.
    static let mostNumbers = 100_000_000_000

    /// The arrays a safetensors file says it holds. The file starts with the length of a
    /// JSON description, then the description; the weights after it are never read.
    static func tensors(in file: URL) -> [LabTensor] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: 8), prefix.count == 8 else { return [] }
        let length = prefix.enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        guard length > 1, length <= UInt64(largestHeader), let header = try? handle.read(upToCount: Int(length)),
              header.count == Int(length) else { return [] }
        return tensors(header: header)
    }

    static func tensors(header: Data) -> [LabTensor] {
        guard let json = try? JSONSerialization.jsonObject(with: header) as? [String: Any] else { return [] }
        var found: [LabTensor] = []
        for (name, value) in json where name != "__metadata__" {
            guard let entry = value as? [String: Any], let dtype = entry["dtype"] as? String,
                  let shape = entry["shape"] as? [Any], shape.count <= 8 else { continue }
            let sizes = shape.compactMap { ($0 as? NSNumber)?.intValue }
            guard sizes.count == shape.count, fits(sizes) else { continue }
            found.append(LabTensor(name: String(name.prefix(300)), shape: sizes, dtype: String(dtype.prefix(12))))
            if found.count >= mostTensors { break }
        }
        return found.sorted { natural($0.name, $1.name) }
    }

    /// Whether a shape is one an array could have: no size below zero, and no more numbers
    /// in all than `mostNumbers`. The file says what it likes and nothing checks it against
    /// the weights, so an array with a shape past this is left out, not counted.
    static func fits(_ sizes: [Int]) -> Bool {
        var count = 1
        for size in sizes {
            guard size >= 0, size == 0 || count <= mostNumbers / size else { return false }
            count *= size
        }
        return true
    }

    /// Names in order, with the numbers in them compared as numbers ("layers.2" before "layers.10").
    static func natural(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.numeric]) == .orderedAscending
    }

    /// Reads a model's folder: `config.json` and the description at the top of each
    /// safetensors file. Nil when it isn't a model's folder. Call off the main thread.
    static func read(folder: String, name: String? = nil) -> LabModel? {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        guard let config = small(url.appendingPathComponent("config.json")),
              let json = try? JSONSerialization.jsonObject(with: config) as? [String: Any],
              ownCode(in: url, config: json) == nil else { return nil }
        let files = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "safetensors" && !$0.lastPathComponent.hasPrefix("adapter") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return nil }
        var model = LabModel(folder: folder, name: name ?? url.lastPathComponent)
        model.kind = (json["model_type"] as? String).map { String($0.prefix(40)) }
        model.layers = number(json, "num_hidden_layers", "n_layer", "num_layers")
        model.width = number(json, "hidden_size", "n_embd", "d_model")
        model.heads = number(json, "num_attention_heads", "n_head")
        model.vocabulary = number(json, "vocab_size")
        model.context = number(json, "max_position_embeddings", "n_positions", "max_seq_len")
        if let packed = json["quantization"] as? [String: Any] { model.bits = number(packed, "bits") }
        for file in files {
            // A snapshot's files are links into the cache: the size is the file's they lead to.
            let real = file.resolvingSymlinksInPath()
            model.bytes += Int64((try? real.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            model.tensors += tensors(in: real)
            if model.tensors.count >= mostTensors { break }
        }
        model.tensors = Array(model.tensors.prefix(mostTensors)).sorted { natural($0.name, $1.name) }
        return model
    }

    /// What's in a model's folder that would run Python from that folder when the model is
    /// loaded, or nil for a model that's only settings and weights. MLX runs the file a
    /// config.json names as its "model_file", and a tokenizer's "auto_map" names code the
    /// same way. The runner looks for the same things before it loads anything (`only_data`
    /// in lab_run.py); keep the two alike.
    static func ownCode(in folder: URL, config: [String: Any]) -> String? {
        if config["model_file"] != nil { return "it asks to run Python of its own (model_file in its config.json)" }
        let file = folder.appendingPathComponent("tokenizer_config.json")
        // Asked of the name itself, so a link that leads nowhere counts as being there.
        guard (try? FileManager.default.attributesOfItem(atPath: file.path)) != nil else { return nil }
        // Settings that can't be read here can't be called safe either.
        guard let data = small(file, limit: 16 * 1024 * 1024),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "its tokenizer_config.json can't be read"
        }
        return json["auto_map"] != nil ? "it asks to run Python of its own (auto_map in its tokenizer_config.json)" : nil
    }

    /// Why the lab won't load the model in a folder, in words, or nil when it will. A folder
    /// whose config.json can't be read is refused too: what can't be read can't be checked.
    static func refusal(folder: String) -> String? {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        guard let config = small(url.appendingPathComponent("config.json")),
              let json = try? JSONSerialization.jsonObject(with: config) as? [String: Any] else {
            return "The lab won't load \(url.lastPathComponent): its config.json can't be read."
        }
        guard let why = ownCode(in: url, config: json) else { return nil }
        return "The lab won't load \(url.lastPathComponent): \(why). It only loads models that are plain data."
    }

    private static func number(_ json: [String: Any], _ keys: String...) -> Int? {
        for key in keys {
            if let value = (json[key] as? NSNumber)?.intValue, value > 0, value < 100_000_000 { return value }
        }
        return nil
    }

    /// A small settings file, or nil for one that's missing, huge or not an ordinary file.
    static func small(_ url: URL, limit: Int = 4 * 1024 * 1024) -> Data? {
        let real = url.resolvingSymlinksInPath()
        guard let values = try? real.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size <= limit else { return nil }
        return try? Data(contentsOf: real)
    }

    // MARK: Blocks

    /// Where in a name the layer's number is: "model.layers.12.self_attn.q_proj.weight" is
    /// layer 12's "self_attn.q_proj.weight". Nil for an array that isn't in a layer.
    static func layer(of name: String) -> (index: Int, part: String)? {
        let pieces = name.split(separator: ".").map(String.init)
        for (at, piece) in pieces.enumerated() where at > 0 && at < pieces.count - 1 {
            guard let index = Int(piece), ["layers", "h", "blocks", "layer", "block"].contains(pieces[at - 1]) else { continue }
            return (index, pieces[(at + 1)...].joined(separator: "."))
        }
        return nil
    }

    static func blocks(of tensors: [LabTensor]) -> [LabBlock] {
        var before: [LabTensor] = [], after: [LabTensor] = []
        var layers: [Int: [LabBlock.Part]] = [:]
        for tensor in tensors {
            if let (index, part) = layer(of: tensor.name) {
                layers[index, default: []].append(.init(name: part, shape: tensor.shape, count: tensor.count))
            } else if layers.isEmpty {
                before.append(tensor)
            } else {
                after.append(tensor)
            }
        }
        // Names sort by letter, so "embed" can come after "layers": what a part is decides
        // where it goes, not where its name fell.
        let loose = before + after
        let first = loose.filter { isEmbedding($0.name) }
        let last = loose.filter { !isEmbedding($0.name) }

        var blocks: [LabBlock] = []
        if !first.isEmpty {
            blocks.append(LabBlock(id: "embedding", title: "Embedding", note: "Turns each token into a list of numbers the layers work on",
                                   times: 1, parts: first.map(part)))
        }
        // Layers that hold the same parts in the same shapes are one block, repeated.
        var run: (from: Int, to: Int, parts: [LabBlock.Part])?
        func close() {
            guard let done = run else { return }
            let times = done.to - done.from + 1
            let title = times == 1 ? "Layer \(done.from)" : "Layers \(done.from)–\(done.to)"
            blocks.append(LabBlock(id: "layers-\(done.from)", title: title, note: note(for: done.parts), times: times, parts: done.parts))
            run = nil
        }
        for index in layers.keys.sorted() {
            let parts = (layers[index] ?? []).sorted { natural($0.name, $1.name) }
            if let current = run, current.to == index - 1, current.parts == parts {
                run = (current.from, index, parts)
            } else {
                close()
                run = (index, index, parts)
            }
        }
        close()
        if !last.isEmpty {
            blocks.append(LabBlock(id: "head", title: "Output", note: "Turns the last layer's numbers back into a choice of next token",
                                   times: 1, parts: last.map(part)))
        }
        return blocks
    }

    private static func part(_ tensor: LabTensor) -> LabBlock.Part {
        .init(name: tensor.name, shape: tensor.shape, count: tensor.count)
    }

    private static func isEmbedding(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("embed") || lower.contains("wte") || lower.contains("wpe")
    }

    private static func note(for parts: [LabBlock.Part]) -> String {
        let names = parts.map { $0.name.lowercased() }
        let attention = names.contains { $0.contains("attn") || $0.contains("attention") }
        let network = names.contains { $0.contains("mlp") || $0.contains("fc") || $0.contains("ffn") || $0.contains("feed_forward") }
        switch (attention, network) {
        case (true, true): return "Attention looks back over the text so far; a small network then works on each position"
        case (true, false): return "Attention looks back over the text so far"
        case (false, true): return "A small network works on each position"
        default: return "One step of the model's thinking"
        }
    }

    // MARK: The models on this Mac

    /// Where Hugging Face's tools keep downloaded models.
    static var cache: URL {
        let environment = ProcessInfo.processInfo.environment
        if let hub = environment["HF_HUB_CACHE"], hub.hasPrefix("/") { return URL(fileURLWithPath: hub, isDirectory: true) }
        if let home = environment["HF_HOME"], home.hasPrefix("/") { return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("hub") }
        return URL(fileURLWithPath: NSHomeDirectory() + "/.cache/huggingface/hub", isDirectory: true)
    }

    /// The models already downloaded that are in MLX's own format, newest first. Call off
    /// the main thread.
    static func downloaded(in cache: URL = LabModelReader.cache) -> [LabModel] {
        let fm = FileManager.default
        let repos = ((try? fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("models--") }
        var found: [(LabModel, Date)] = []
        for repo in repos.prefix(500) {
            let snapshots = ((try? fm.contentsOfDirectory(at: repo.appendingPathComponent("snapshots"),
                                                          includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            guard let newest = snapshots.max(by: { modified($0) < modified($1) }) else { continue }
            let name = repo.lastPathComponent.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
            // Only MLX's own layout can be trained here: its files say so in their description,
            // or come from the community's MLX conversions.
            guard isMLX(newest, name: name), let model = read(folder: newest.path, name: name) else { continue }
            found.append((model, modified(newest)))
        }
        return found.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Whether a model's folder is in MLX's format: converted models say "mlx" in the
    /// description at the top of their weights, and nearly all of them live under mlx-community.
    static func isMLX(_ folder: URL, name: String) -> Bool {
        if name.lowercased().hasPrefix("mlx-community/") { return true }
        guard let file = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .first(where: { $0.pathExtension == "safetensors" }),
              let handle = try? FileHandle(forReadingFrom: file.resolvingSymlinksInPath()) else { return false }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 4096) else { return false }
        return String(decoding: start, as: UTF8.self).contains("\"format\":\"mlx\"")
            || String(decoding: start, as: UTF8.self).contains("\"format\": \"mlx\"")
    }
}

/// Models worth starting with: small enough to train in minutes, good at following
/// instructions, and already converted for MLX. Sizes are their downloads.
struct LabStarter: Identifiable, Equatable {
    let repo: String
    let title: String
    let note: String
    let bytes: Int64

    var id: String { repo }

    static let all: [LabStarter] = [
        .init(repo: "mlx-community/Qwen2.5-0.5B-Instruct-4bit", title: "Qwen 2.5 · 0.5B",
              note: "Tiny and fast: the one to learn the lab with", bytes: 290_000_000),
        .init(repo: "mlx-community/Llama-3.2-1B-Instruct-4bit", title: "Llama 3.2 · 1B",
              note: "Small, with a steadier way of writing", bytes: 710_000_000),
        .init(repo: "mlx-community/Qwen2.5-1.5B-Instruct-4bit", title: "Qwen 2.5 · 1.5B",
              note: "A good middle: quick to train, noticeably more able", bytes: 880_000_000),
        .init(repo: "mlx-community/Llama-3.2-3B-Instruct-4bit", title: "Llama 3.2 · 3B",
              note: "Able enough for real tasks, still minutes to train", bytes: 1_820_000_000),
        .init(repo: "mlx-community/Qwen2.5-3B-Instruct-4bit", title: "Qwen 2.5 · 3B",
              note: "Strong at following a format", bytes: 1_750_000_000),
        .init(repo: "mlx-community/Qwen2.5-Coder-7B-Instruct-4bit", title: "Qwen 2.5 Coder · 7B",
              note: "For code. Needs a Mac with plenty of memory", bytes: 4_300_000_000),
    ]
}

enum LabFormat {
    /// "494M", "3.1B": a count of parameters.
    static func count(_ value: Int) -> String {
        let number = Double(value)
        switch number {
        case 1e9...: return trimmed(number / 1e9) + "B"
        case 1e6...: return trimmed(number / 1e6) + "M"
        case 1e3...: return trimmed(number / 1e3) + "K"
        default: return String(value)
        }
    }

    /// "290 MB", "4.3 GB".
    static func size(_ bytes: Int64) -> String {
        let number = Double(bytes)
        if number >= 1e9 { return trimmed(number / 1e9) + " GB" }
        return String(Int((number / 1e6).rounded())) + " MB"
    }

    /// "896 × 4096".
    static func shape(_ shape: [Int]) -> String {
        shape.isEmpty ? "1" : shape.map(String.init).joined(separator: " × ")
    }

    /// "45s", "3m 20s", "1h 05m".
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        let whole = Int(seconds.rounded())
        if whole < 60 { return "\(whole)s" }
        if whole < 3600 { return "\(whole / 60)m \(String(format: "%02d", whole % 60))s" }
        return "\(whole / 3600)h \(String(format: "%02d", whole % 3600 / 60))m"
    }

    private static func trimmed(_ value: Double) -> String {
        value >= 100 ? String(Int(value.rounded())) : String(format: "%.1f", value).replacingOccurrences(of: ".0", with: "")
    }
}
#endif
