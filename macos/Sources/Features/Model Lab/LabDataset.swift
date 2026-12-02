#if os(macOS)
import Foundation

/// One thing to learn from: what someone asks, and the answer the model should give.
struct LabExample: Identifiable, Equatable, Codable {
    var id = UUID()
    var prompt: String
    var answer: String
    /// Standing instructions that go before the prompt, when the example has any.
    var system: String?

    private enum CodingKeys: String, CodingKey { case prompt, answer, system }

    init(prompt: String, answer: String, system: String? = nil) {
        self.prompt = prompt
        self.answer = answer
        self.system = system
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        prompt = try container.decode(String.self, forKey: .prompt)
        answer = try container.decode(String.self, forKey: .answer)
        system = try container.decodeIfPresent(String.self, forKey: .system)
    }

    /// The line it becomes in a training file: a conversation, as every chat model is trained on.
    var line: [String: Any] {
        var messages: [[String: String]] = []
        if let system, !system.isEmpty { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": prompt])
        messages.append(["role": "assistant", "content": answer])
        return ["messages": messages]
    }

    /// Roughly how many tokens it is: about four characters to a token in English.
    var tokens: Int { (prompt.utf8.count + answer.utf8.count + (system?.utf8.count ?? 0)) / 4 + 8 }
}

/// A set of examples and what's known about it.
struct LabDataset: Equatable, Codable {
    var name: String
    var examples: [LabExample] = []
    /// Where they came from, in words ("pasted", "support.jsonl", "sessions in tellurion").
    var source: String = ""
    /// Text for a blank model to read: files and folders, read when a run starts.
    var texts: [LabTextSource] = []

    private enum CodingKeys: String, CodingKey { case name, examples, source, texts }

    init(name: String, examples: [LabExample] = [], source: String = "", texts: [LabTextSource] = []) {
        self.name = name
        self.examples = examples
        self.source = source
        self.texts = texts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        examples = try container.decodeIfPresent([LabExample].self, forKey: .examples) ?? []
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        texts = try container.decodeIfPresent([LabTextSource].self, forKey: .texts) ?? []
    }

    /// The fewest a run is started with: below this a model memorises the examples instead
    /// of learning what they have in common.
    static let fewest = 10
    /// The most kept from one import.
    static let most = 50_000
    /// The longest one example's text may be; longer ones are left out (they'd be cut
    /// off in training anyway).
    static let longest = 24_000

    var tokens: Int { examples.reduce(0) { $0 + $1.tokens } }
    /// The fewest tokens a blank model is started on: a few pages.
    static let fewestToRead = 5000
    /// The most files and folders of text kept.
    static let mostTexts = 40

    var textBytes: Int { texts.reduce(0) { $0 + $1.bytes } }
    /// About how much there is for a blank model to read: its text, and the examples too.
    var readingTokens: Int { textBytes / 4 + tokens }

    /// What stands in the way of training a blank model on it, or nil.
    var readingProblem: String? {
        if texts.isEmpty, examples.isEmpty { return "Add something for it to read first." }
        if readingTokens < Self.fewestToRead {
            return "That's too little to learn from: about \(readingTokens) tokens. A blank model needs a few pages at the very least; megabytes are better."
        }
        return nil
    }

    /// What's worth knowing before a blank model reads it.
    var readingNotes: [String] {
        var notes: [String] = []
        if readingTokens >= Self.fewestToRead, readingTokens < 250_000 {
            notes.append("With under a megabyte of text it mostly learns which words and marks go together. More text does more than more steps.")
        }
        if !texts.isEmpty, !examples.isEmpty {
            notes.append("It reads your examples as conversations among the text, so it can be asked things afterwards.")
        }
        return notes
    }

    /// The same sources as they're safe to keep, whatever was in a saved file.
    static func cleaned(_ texts: [LabTextSource]) -> [LabTextSource] {
        var seen = Set<String>()
        return texts.filter { $0.path.hasPrefix("/") && $0.path.utf8.count <= 4096 && seen.insert($0.path).inserted }
            .prefix(mostTexts).map { LabTextSource(path: $0.path, files: max($0.files, 0), bytes: max($0.bytes, 0)) }
    }
    var longestTokens: Int { examples.map(\.tokens).max() ?? 0 }

    /// What stands in the way of training on it, or nil.
    var problem: String? {
        if examples.isEmpty { return "Add some examples first." }
        if examples.count < Self.fewest {
            return "\(examples.count) example\(examples.count == 1 ? "" : "s") is too few to learn from. Add at least \(Self.fewest); a few hundred is better."
        }
        return nil
    }

    /// What's worth knowing before training, most important first.
    var notes: [String] {
        var notes: [String] = []
        if examples.count >= Self.fewest, examples.count < 50 {
            notes.append("With fewer than 50 examples the model mostly picks up a tone or a format. That can be exactly what you want.")
        }
        let answers = Set(examples.map(\.answer))
        if examples.count >= Self.fewest, answers.count <= examples.count / 4 {
            notes.append("Many examples share the same answer, so the model may learn to give that answer to everything.")
        }
        return notes
    }

    // MARK: Cleaning

    /// The examples as they're trained on: trimmed, empty and over-long ones dropped, and
    /// exact repeats kept once.
    static func cleaned(_ examples: [LabExample]) -> (kept: [LabExample], dropped: Int) {
        var seen = Set<String>()
        var kept: [LabExample] = []
        for example in examples {
            let prompt = example.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = example.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            let system = example.system?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty, !answer.isEmpty, prompt.utf8.count + answer.utf8.count <= longest,
                  seen.insert(prompt + "\u{1F}" + answer).inserted else { continue }
            kept.append(LabExample(prompt: prompt, answer: answer, system: system?.isEmpty == false ? system : nil))
            if kept.count >= most { break }
        }
        return (kept, examples.count - kept.count)
    }

    // MARK: Splitting and writing

    /// Shuffles the same way every time for a given seed, so a run can be repeated.
    static func shuffled<Item>(_ examples: [Item], seed: UInt64) -> [Item] {
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }
        var list = examples
        guard list.count > 1 else { return list }
        for index in stride(from: list.count - 1, to: 0, by: -1) {
            list.swapAt(index, Int(next() % UInt64(index + 1)))
        }
        return list
    }

    /// What's trained on and what's held back to check against: a tenth held back, at
    /// least one and at most 200, never taken from a set too small to spare any.
    static func split(_ examples: [LabExample], seed: UInt64 = 7) -> (train: [LabExample], held: [LabExample]) {
        let list = shuffled(examples, seed: seed)
        guard list.count >= 2 else { return (list, list) }
        let held = min(max(list.count / 10, 1), 200)
        return (Array(list.dropLast(held)), Array(list.suffix(held)))
    }

    /// Writes `train.jsonl` and `valid.jsonl` into `folder`, the way the trainer reads them.
    /// Call off the main thread.
    @discardableResult
    func write(to folder: URL, seed: UInt64 = 7) -> Bool {
        let (train, held) = Self.split(examples, seed: seed)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.lines(train).write(to: folder.appendingPathComponent("train.jsonl"), options: .atomic)
            try Self.lines(held).write(to: folder.appendingPathComponent("valid.jsonl"), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Writes what a blank model reads: the text in pieces it can take whole, and the
    /// examples as conversations, shuffled together, with a tenth held back (500 at most).
    /// Call off the main thread.
    @discardableResult
    func writeReading(to folder: URL, length: Int, seed: UInt64 = 7) -> Bool {
        var lines: [Data] = []
        for piece in LabTextReader.pieces(from: texts, length: length) {
            if let line = try? JSONSerialization.data(withJSONObject: ["text": piece]) { lines.append(line) }
        }
        for example in examples {
            if let line = try? JSONSerialization.data(withJSONObject: example.line, options: [.sortedKeys]) { lines.append(line) }
        }
        let (train, held) = Self.splitReading(lines, seed: seed)
        guard !train.isEmpty else { return false }
        func joined(_ lines: [Data]) -> Data {
            var data = Data()
            for line in lines {
                data.append(line)
                data.append(0x0A)
            }
            return data
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try joined(train).write(to: folder.appendingPathComponent("train.jsonl"), options: .atomic)
            try joined(held).write(to: folder.appendingPathComponent("valid.jsonl"), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func splitReading<Item>(_ pieces: [Item], seed: UInt64 = 7) -> (train: [Item], held: [Item]) {
        let list = shuffled(pieces, seed: seed)
        guard list.count >= 2 else { return (list, list) }
        let held = min(max(list.count / 10, 1), 500)
        return (Array(list.dropLast(held)), Array(list.suffix(held)))
    }

    static func lines(_ examples: [LabExample]) -> Data {
        var data = Data()
        for example in examples {
            guard let line = try? JSONSerialization.data(withJSONObject: example.line, options: [.sortedKeys]) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        return data
    }
}

/// Reading examples out of what people already have.
enum LabImport {
    struct Result: Equatable {
        var examples: [LabExample] = []
        /// Lines or rows that weren't an example.
        var skipped = 0
        /// Why nothing could be read, when nothing could.
        var problem: String?
    }

    /// The largest file read in one go.
    static let largest = 256 * 1024 * 1024

    /// A file of examples: JSON lines, a JSON list, or a table with two columns. Call off
    /// the main thread.
    static func file(_ url: URL) -> Result {
        let real = url.resolvingSymlinksInPath()
        guard let values = try? real.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else {
            return Result(problem: "\(url.lastPathComponent) isn't a file.")
        }
        guard (values.fileSize ?? 0) <= largest else { return Result(problem: "\(url.lastPathComponent) is larger than 256 MB.") }
        guard let data = try? Data(contentsOf: real), let text = String(data: data, encoding: .utf8) else {
            return Result(problem: "\(url.lastPathComponent) isn't text.")
        }
        switch url.pathExtension.lowercased() {
        case "csv": return table(text, separator: ",")
        case "tsv": return table(text, separator: "\t")
        default: return json(text)
        }
    }

    /// JSON lines (one object a line) or one JSON list of objects.
    static func json(_ text: String) -> Result {
        var result = Result()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var objects: [Any] = []
        if trimmed.hasPrefix("["), let list = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [Any] {
            objects = list
        } else {
            for line in trimmed.split(whereSeparator: \.isNewline) {
                if let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) {
                    objects.append(object)
                } else {
                    result.skipped += 1
                }
            }
        }
        for object in objects {
            let found = examples(in: object)
            if found.isEmpty { result.skipped += 1 }
            result.examples += found
            if result.examples.count >= LabDataset.most { break }
        }
        if result.examples.isEmpty {
            result.problem = "No examples found. Each line should be a conversation ({\"messages\": […]}) or a pair ({\"prompt\": …, \"completion\": …})."
        }
        return result
    }

    /// The examples one JSON object holds. A conversation with several turns gives one
    /// example per answer, each with what led up to it folded into its prompt.
    static func examples(in object: Any) -> [LabExample] {
        guard let json = object as? [String: Any] else { return [] }
        if let messages = (json["messages"] ?? json["conversations"] ?? json["conversation"]) as? [[String: Any]] {
            return conversation(messages)
        }
        let pairs: [(String, String)] = [("prompt", "completion"), ("prompt", "response"), ("instruction", "output"),
                                         ("question", "answer"), ("input", "output"), ("prompt", "answer")]
        for (ask, reply) in pairs {
            guard let prompt = json[ask] as? String, let answer = json[reply] as? String else { continue }
            // "instruction" sets often carry the material to work on separately.
            let extra = ask == "instruction" ? (json["input"] as? String).flatMap { $0.isEmpty ? nil : $0 } : nil
            return [LabExample(prompt: extra.map { prompt + "\n\n" + $0 } ?? prompt, answer: answer, system: json["system"] as? String)]
        }
        return []
    }

    static func conversation(_ messages: [[String: Any]]) -> [LabExample] {
        var system: String?
        var asked: [String] = []
        var found: [LabExample] = []
        for message in messages {
            let role = ((message["role"] ?? message["from"]) as? String ?? "").lowercased()
            guard let content = text(of: message["content"] ?? message["value"]) else { continue }
            switch role {
            case "system": system = content
            case "user", "human": asked.append(content)
            case "assistant", "gpt", "model", "bot":
                guard !asked.isEmpty else { continue }
                found.append(LabExample(prompt: asked.joined(separator: "\n\n"), answer: content, system: system))
                asked = []
            default: continue
            }
        }
        return found
    }

    /// A message's text, whether it's a string or a list of parts.
    static func text(of content: Any?) -> String? {
        if let text = content as? String { return text }
        guard let parts = content as? [[String: Any]] else { return nil }
        let texts = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }

    // MARK: Tables

    /// A table whose first two columns are the prompt and the answer. A first row that
    /// names the columns is skipped.
    static func table(_ text: String, separator: Character) -> Result {
        var result = Result()
        var rows = self.rows(text, separator: separator)
        if let first = rows.first, first.count >= 2 {
            let names = first.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
            let known = ["prompt", "question", "input", "instruction", "user", "answer", "completion", "response", "output", "assistant"]
            if known.contains(names[0]) || known.contains(names[1]) { rows.removeFirst() }
        }
        for row in rows {
            guard row.count >= 2, !row[0].isEmpty, !row[1].isEmpty else { result.skipped += 1; continue }
            result.examples.append(LabExample(prompt: row[0], answer: row[1]))
            if result.examples.count >= LabDataset.most { break }
        }
        if result.examples.isEmpty { result.problem = "No rows with a prompt and an answer in the first two columns." }
        return result
    }

    /// The rows of a table, with quoted cells that hold the separator, quotes or line breaks.
    static func rows(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = ""
        var quoted = false
        var characters = text.makeIterator()
        var pending = characters.next()
        while let character = pending {
            pending = characters.next()
            if quoted {
                if character == "\"" {
                    if pending == "\"" {
                        cell.append("\"")
                        pending = characters.next()
                    } else {
                        quoted = false
                    }
                } else {
                    cell.append(character)
                }
            } else if character == "\"", cell.isEmpty {
                quoted = true
            } else if character == separator {
                row.append(cell)
                cell = ""
            } else if character.isNewline {
                row.append(cell)
                cell = ""
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
            } else {
                cell.append(character)
            }
        }
        row.append(cell)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }

    // MARK: Pasted text

    /// Examples typed or pasted as text: blocks separated by a blank line, the first line
    /// of each the prompt and the rest the answer; or lines of "prompt => answer".
    static func pasted(_ text: String) -> Result {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let read = json(trimmed)
            if !read.examples.isEmpty { return read }
        }
        var result = Result()
        let normal = trimmed.replacingOccurrences(of: "\r\n", with: "\n")
        for block in normal.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let first = lines.first else { continue }
            if lines.count == 1 {
                guard let arrow = first.range(of: "=>") ?? first.range(of: "→") ?? first.range(of: "\t") else { result.skipped += 1; continue }
                result.examples.append(LabExample(prompt: String(first[..<arrow.lowerBound]), answer: String(first[arrow.upperBound...])))
            } else if lines.allSatisfy({ $0.contains("=>") || $0.contains("→") }) {
                for line in lines {
                    guard let arrow = line.range(of: "=>") ?? line.range(of: "→") else { continue }
                    result.examples.append(LabExample(prompt: String(line[..<arrow.lowerBound]), answer: String(line[arrow.upperBound...])))
                }
            } else {
                result.examples.append(LabExample(prompt: strip(first), answer: lines.dropFirst().map(strip).joined(separator: "\n")))
            }
        }
        if result.examples.isEmpty {
            result.problem = "Put a blank line between examples: the first line is what's asked, the rest is the answer. Or write one per line as “asked => answer”."
        }
        return result
    }

    /// "Q: …" and "A: …" without the label.
    private static func strip(_ line: String) -> String {
        for label in ["Q:", "A:", "User:", "Assistant:", "Prompt:", "Answer:"] where line.hasPrefix(label) {
            return String(line.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
        }
        return line
    }

    // MARK: Your own sessions

    /// Examples from Claude Code's saved sessions in a project: each thing you asked, with
    /// what the agent said back when it finished. Tool calls and their output are left out,
    /// so what's learned is how it answers you, not what it ran. Call off the main thread.
    static func sessions(project: String, limit: Int = 2000) -> Result {
        let folder = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/projects", isDirectory: true)
            .appendingPathComponent(project.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".", with: "-"))
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "jsonl" }
            .sorted { modified($0) > modified($1) }
        var result = Result()
        guard !files.isEmpty else {
            result.problem = "Claude Code has no saved sessions for this project."
            return result
        }
        for file in files.prefix(200) {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= largest,
                  let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { continue }
            result.examples += transcript(text)
            if result.examples.count >= limit { break }
        }
        result.examples = Array(result.examples.prefix(limit))
        if result.examples.isEmpty { result.problem = "Those sessions hold no question with a written answer." }
        return result
    }

    /// One session's examples: a prompt you typed, and the last thing the agent wrote
    /// before your next one.
    static func transcript(_ text: String) -> [LabExample] {
        var found: [LabExample] = []
        var prompt: String?
        var answer: String?
        func close() {
            if let prompt, let answer, !answer.isEmpty { found.append(LabExample(prompt: prompt, answer: answer)) }
            prompt = nil
            answer = nil
        }
        for line in text.split(whereSeparator: \.isNewline) {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true,
                  let message = entry["message"] as? [String: Any] else { continue }
            switch entry["type"] as? String {
            case "user":
                // A tool's result comes back as a "user" entry too: only what was typed counts.
                if let parts = message["content"] as? [[String: Any]], parts.contains(where: { $0["type"] as? String == "tool_result" }) { continue }
                guard let asked = self.text(of: message["content"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !asked.isEmpty, !asked.hasPrefix("<"), !asked.hasPrefix("[Request interrupted") else { continue }
                close()
                prompt = asked
            case "assistant":
                guard prompt != nil, let said = self.text(of: message["content"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !said.isEmpty else { continue }
                answer = said
            default: continue
            }
        }
        close()
        return found
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
}
#endif
