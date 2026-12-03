#if os(macOS)
import Foundation

/// What a run does with the model you chose.
enum LabWay: String, Codable, CaseIterable, Identifiable {
    /// Keeps the model as it is and trains a small adapter beside it.
    case adapter
    /// A new model of the chosen one's design, with none of what it knows.
    case scratch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .adapter: return "Teach it"
        case .scratch: return "Start from nothing"
        }
    }

    var note: String {
        switch self {
        case .adapter: return "Keeps everything the model knows and adds your examples on top. Minutes. The one to use most of the time."
        case .scratch: return "A new model with this one's design and none of its knowledge. It will know only what you give it to read."
        }
    }
}

/// How big a model made from nothing is.
enum LabSize: String, Codable, CaseIterable, Identifiable {
    case tiny, small, medium, own

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tiny: return "Tiny"
        case .small: return "Small"
        case .medium: return "Medium"
        case .own: return "Its own size"
        }
    }

    /// The width of a token's numbers, how many layers, and how many heads look back over
    /// the text in each; nil keeps the chosen model's own.
    var shape: (width: Int, depth: Int, heads: Int)? {
        switch self {
        case .tiny: return (128, 4, 4)
        case .small: return (256, 6, 8)
        case .medium: return (512, 8, 8)
        case .own: return nil
        }
    }

    /// What to expect of it, said plainly.
    var note: String {
        switch self {
        case .tiny: return "Minutes. It picks up the look of what it reads: its words, its punctuation, its rhythm."
        case .small: return "Minutes to an hour. With a few megabytes of text it writes phrases in the style of what it read."
        case .medium: return "Hours. With tens of megabytes of text it writes passages that read like its reading."
        case .own: return "The model's whole design, blank. Expect days on a Mac, and it wants far more text than a folder holds."
        }
    }

    /// Whether a model's files say enough about its design to build it at another size.
    static func canResize(_ model: LabModel) -> Bool {
        (model.width ?? 0) > 0 && (model.layers ?? 0) > 0 && (model.heads ?? 0) > 0
    }

    /// About how many numbers a blank model of this size has. The token table is counted
    /// exactly; a layer is taken to grow with the square of the width, as it does.
    func parameters(of model: LabModel) -> Int {
        guard let shape, Self.canResize(model), let width = model.width, let layers = model.layers else { return model.parameters }
        let vocabulary = model.vocabulary ?? 0
        // Most models use one table for reading tokens and for choosing them; some keep two.
        let tables = model.tensors.contains { $0.name.contains("lm_head") } ? 2 : 1
        let inLayers = max(model.parameters - tables * vocabulary * width, 0)
        let scale = Double(shape.width) / Double(width)
        let layer = Double(inLayers) / Double(layers) * scale * scale
        // A model whose files say it's one number wide would make this as big as it likes:
        // it's kept to a size that can still be counted and multiplied.
        return tables * vocabulary * shape.width + Int(min(layer * Double(shape.depth), 1e15))
    }
}

/// A from-scratch run's model, as its run keeps it.
struct LabShape: Codable, Equatable {
    var size: LabSize = .small
    /// Zero for the chosen model's own.
    var width = 0
    var depth = 0
    var heads = 0
    /// It read plain text only, so it carries text on; false when it was shown conversations
    /// and can be asked things.
    var raw = true

    init(size: LabSize, raw: Bool) {
        self.size = size
        self.raw = raw
        if let shape = size.shape { (width, depth, heads) = shape }
    }

    /// The shape as it's safe to run, whatever was in a saved file.
    var checked: LabShape {
        var shape = self
        shape.width = width <= 0 ? 0 : min(max(width, 16), 8192)
        shape.depth = depth <= 0 ? 0 : min(depth, 128)
        shape.heads = heads <= 0 ? 0 : min(heads, 256)
        return shape
    }
}

extension LabFit {
    /// A guess at the memory training a blank model takes: its numbers at full size, the
    /// same again for each of the three things kept per number while it learns, and room
    /// for the rest of the process.
    static func needed(blankParameters: Int) -> Int64 {
        Int64(blankParameters) * 16 + 2_000_000_000
    }

    static func of(blankParameters: Int, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> LabFit {
        let needed = Double(self.needed(blankParameters: blankParameters)), all = Double(memory)
        if needed <= all * 0.5 { return .comfortable }
        return needed <= all * 0.8 ? .tight : .tooBig
    }
}

extension LabPreset {
    /// What the preset means for a blank model.
    var scratchNote: String {
        switch self {
        case .quick: return "Twice through what it reads. Enough to see the error start to fall."
        case .balanced: return "Six times through. The one to use most of the time."
        case .thorough: return "Fifteen times through. For when you have the time and plenty of text."
        case .custom: return "Set each number yourself."
        }
    }

    /// The settings for a blank model of `size` reading about `tokens` tokens.
    func scratchSettings(tokens: Int, size: LabSize) -> LabSettings {
        var settings = LabSettings()
        settings.layers = -1
        settings.answersOnly = false
        settings.length = size == .tiny ? 256 : 512
        // A small model has room to look at more at once, and can take bigger steps.
        switch size {
        case .tiny: (settings.batch, settings.rate) = (16, 1e-3)
        case .small: (settings.batch, settings.rate) = (8, 6e-4)
        case .medium: (settings.batch, settings.rate) = (4, 3e-4)
        case .own: (settings.batch, settings.rate) = (2, 2e-4)
        }
        let pieces = max(tokens / settings.length, 1)
        func steps(passes: Int, least: Int, most: Int) -> Int {
            min(max(pieces * passes / settings.batch, least), most)
        }
        switch self {
        case .quick: settings.steps = steps(passes: 2, least: 200, most: 3000)
        case .balanced, .custom: settings.steps = steps(passes: 6, least: 600, most: 10_000)
        case .thorough: settings.steps = steps(passes: 15, least: 1500, most: 20_000)
        }
        return settings
    }
}

/// Something for a blank model to read: a file of text, or a folder of them.
struct LabTextSource: Codable, Equatable, Identifiable {
    var path: String
    /// How many files in it are text worth reading, and how much they come to.
    var files: Int
    var bytes: Int

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

/// Reading text out of files and folders you point at. Nothing here follows a link out of
/// the folder, opens a file that looks like a secret, or reads without limit.
enum LabTextReader {
    static let mostFiles = 20_000
    static let largestFile = 32 * 1024 * 1024
    /// The most text one run reads.
    static let most = 200 * 1024 * 1024
    /// How long a look through a folder may take before it settles for what it found.
    static let longestLook: TimeInterval = 6

    static let skippedFolders: Set<String> = ["node_modules", "build", "dist", "DerivedData", "Pods", "target", "vendor",
                                              "__pycache__", "venv", "zig-out", "zig-cache"]
    static let notText: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "ico", "icns", "pdf", "zip", "gz", "tgz", "bz2", "xz", "7z", "tar",
        "rar", "dmg", "pkg", "mp3", "m4a", "wav", "aac", "flac", "mp4", "mov", "mkv", "avi", "webm", "safetensors", "gguf", "bin",
        "npy", "npz", "pt", "pth", "onnx", "mlmodel", "so", "dylib", "a", "o", "class", "jar", "exe", "dll", "wasm", "woff", "woff2",
        "ttf", "otf", "sqlite", "db", "car", "nib", "lock",
    ]

    /// The files under `url` worth reading, with their sizes. Call off the main thread.
    static func files(in url: URL, deadline: Date = Date().addingTimeInterval(longestLook)) -> [(file: URL, bytes: Int)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]
        func worth(_ file: URL) -> Int? {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true, values.isRegularFile == true,
                  let size = values.fileSize, size > 0, size <= largestFile,
                  !notText.contains(file.pathExtension.lowercased()), !NightShiftLeftovers.looksSecret(file.path),
                  isText(file) else { return nil }
            return size
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return [] }
        guard isFolder.boolValue else { return worth(url).map { [(url, $0)] } ?? [] }
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [(URL, Int)] = []
        var total = 0
        for case let file as URL in walk {
            if skippedFolders.contains(file.lastPathComponent), (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                walk.skipDescendants()
                continue
            }
            guard let size = worth(file) else { continue }
            found.append((file, size))
            total += size
            if found.count >= mostFiles || total >= most || Date() > deadline { break }
        }
        return found.sorted { $0.0.path < $1.0.path }
    }

    /// Whether a file starts like text: no zero bytes in its first few thousand.
    static func isText(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 4096), !start.isEmpty else { return false }
        return !start.contains(0)
    }

    /// What a file or folder holds, counted without keeping any of it. Nil when there's no
    /// text there. Call off the main thread.
    static func scan(_ url: URL) -> LabTextSource? {
        let found = files(in: url.resolvingSymlinksInPath())
        guard !found.isEmpty else { return nil }
        return LabTextSource(path: url.resolvingSymlinksInPath().path, files: found.count, bytes: found.reduce(0) { $0 + $1.bytes })
    }

    /// A text cut into pieces of about `bytes` each, at the end of a line where there is
    /// one in a piece's second half, and never through the middle of a character.
    static func pieces(of text: String, bytes: Int) -> [String] {
        let all = Array(text.utf8)
        let size = max(bytes, 64)
        var pieces: [String] = []
        var start = 0
        while start < all.count {
            var end = min(start + size, all.count)
            if end < all.count {
                if let line = all[(start + size / 2)..<end].lastIndex(of: 0x0A) {
                    end = line + 1
                } else {
                    while end > start + 1, all[end] & 0xC0 == 0x80 { end -= 1 }
                }
            }
            let piece = String(decoding: all[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            // A scrap teaches nothing.
            if piece.utf8.count >= 40 || (start == 0 && end == all.count && !piece.isEmpty) { pieces.append(piece) }
            start = end
        }
        return pieces
    }

    /// Everything the sources hold, in pieces a model of `length` tokens can take whole:
    /// about three bytes to a token, to leave room for text that's denser than prose.
    /// Call off the main thread.
    static func pieces(from sources: [LabTextSource], length: Int) -> [String] {
        var pieces: [String] = []
        var read = 0
        for source in sources {
            for (file, _) in files(in: URL(fileURLWithPath: source.path)) {
                guard read < most, let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { continue }
                read += data.count
                pieces += self.pieces(of: text, bytes: length * 3)
            }
        }
        return pieces
    }
}
#endif
