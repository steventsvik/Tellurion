#if os(macOS)
import Foundation

/// One line the lab's runner prints (see `agent-hooks/lab_run.py`).
enum LabEvent: Equatable {
    struct Progress: Equatable {
        var step: Int
        var of: Int
        var loss: Double
        var stepsPerSecond: Double
        var tokensPerSecond: Double
        var tokens: Int
        /// Gigabytes at the most, so far.
        var memory: Double
        var seconds: Double
    }

    case versions(python: String?, mlx: String?, mlxLM: String?)
    case loading(String)
    case started(examples: Int, held: Int, steps: Int, resumed: Bool)
    case model(layers: Int, training: Int, parameters: Int, trainable: Int)
    case train(Progress)
    case check(step: Int, loss: Double)
    case saved(step: Int)
    case text(String)
    case fetched(folder: String)
    case done(seconds: Double, tokensPerSecond: Double)
    case stopped
    case failed(String)

    /// The longest line that's read as one.
    static let longest = 1_048_576

    static func parse(_ line: String) -> LabEvent? {
        guard line.utf8.count <= longest, let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let event = json["event"] as? String else { return nil }
        func int(_ key: String) -> Int { (json[key] as? NSNumber)?.intValue ?? 0 }
        func number(_ key: String) -> Double {
            let value = (json[key] as? NSNumber)?.doubleValue ?? 0
            return value.isFinite ? value : 0
        }
        switch event {
        case "versions", "hello":
            return .versions(python: json["python"] as? String, mlx: json["mlx"] as? String, mlxLM: json["mlx_lm"] as? String)
        case "loading": return .loading(json["what"] as? String ?? "")
        case "started": return .started(examples: int("examples"), held: int("held_back"), steps: int("steps"), resumed: json["resumed"] as? Bool ?? false)
        case "model": return .model(layers: int("layers"), training: int("training_layers"), parameters: int("parameters"), trainable: int("trainable"))
        case "train":
            return .train(Progress(step: int("step"), of: int("of"), loss: number("loss"), stepsPerSecond: number("steps_per_second"),
                                   tokensPerSecond: number("tokens_per_second"), tokens: int("tokens"), memory: number("memory"),
                                   seconds: number("seconds")))
        case "check": return .check(step: int("step"), loss: number("loss"))
        case "saved": return .saved(step: int("step"))
        case "text": return (json["text"] as? String).map { .text($0) }
        case "fetched": return (json["folder"] as? String).map { .fetched(folder: $0) }
        case "done": return .done(seconds: number("seconds"), tokensPerSecond: number("tokens_per_second"))
        case "stopped": return .stopped
        case "error": return .failed(String((json["message"] as? String ?? "It stopped without saying why.").prefix(2000)))
        default: return nil
        }
    }
}

/// How hard a run trains: the handful of numbers behind a preset.
struct LabSettings: Equatable, Codable {
    /// Training steps; each looks at `batch` examples.
    var steps = 300
    /// How many of the model's layers learn, counted from the last; -1 is all of them.
    var layers = 16
    /// The size of what's added to each layer: bigger can learn more and takes more memory.
    var rank = 8
    var rate = 1e-4
    var batch = 2
    /// Examples longer than this many tokens are cut off.
    var length = 1024
    /// Learn only from the answers, not from repeating the questions.
    var answersOnly = true
    var seed = 0

    /// How often progress is reported, a check is made against the held-back examples,
    /// and a checkpoint is saved.
    var reportEvery: Int { steps > 600 ? 10 : 5 }
    var checkEvery: Int { min(max(steps / 10, 20), 200) }

    /// The settings as it's safe to run them, whatever was in a saved file.
    var checked: LabSettings {
        var settings = self
        settings.steps = min(max(steps, 10), 20_000)
        settings.layers = layers < 0 ? -1 : min(max(layers, 1), 256)
        settings.rank = min(max(rank, 1), 128)
        settings.rate = rate.isFinite ? min(max(rate, 1e-7), 1e-2) : 1e-4
        settings.batch = min(max(batch, 1), 32)
        settings.length = min(max(length, 64), 8192)
        settings.seed = min(max(seed, 0), 1_000_000)
        return settings
    }

    /// The runner's arguments for these settings: an adapter beside `model`, or with
    /// `scratch` a blank model of its design, written to `out` whole.
    func arguments(model: String, data: String, out: String, resume: String? = nil, scratch: LabShape? = nil) -> [String] {
        let settings = checked
        if let shape = scratch?.checked {
            var arguments = ["train", "--kind", "scratch", "--model", model, "--data", data, "--out", out,
                             "--width", String(shape.width), "--depth", String(shape.depth), "--heads", String(shape.heads),
                             "--iters", String(settings.steps), "--rate", String(settings.rate), "--batch", String(settings.batch),
                             "--length", String(settings.length), "--report", String(settings.reportEvery),
                             "--evaluate", String(settings.checkEvery), "--save", String(settings.checkEvery),
                             "--seed", String(settings.seed)]
            if let resume { arguments += ["--resume", resume] }
            return arguments
        }
        var arguments = ["train", "--model", model, "--data", data, "--out", out,
                         "--iters", String(settings.steps), "--layers", String(settings.layers), "--rank", String(settings.rank),
                         "--rate", String(settings.rate), "--batch", String(settings.batch), "--length", String(settings.length),
                         "--report", String(settings.reportEvery), "--evaluate", String(settings.checkEvery),
                         "--save", String(settings.checkEvery), "--seed", String(settings.seed)]
        if settings.answersOnly { arguments.append("--mask-prompt") }
        if let resume { arguments += ["--resume", resume] }
        return arguments
    }
}

/// A named way to train, worked out from what's being trained on.
enum LabPreset: String, CaseIterable, Identifiable, Codable {
    case quick, balanced, thorough, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quick: return "Quick try"
        case .balanced: return "Balanced"
        case .thorough: return "Thorough"
        case .custom: return "Your own"
        }
    }

    var note: String {
        switch self {
        case .quick: return "Two passes over your examples. Enough to see whether the idea works."
        case .balanced: return "Three passes, half the model's layers. The one to use most of the time."
        case .thorough: return "Five passes, every layer, gentler steps. For a set you trust."
        case .custom: return "Set each number yourself."
        }
    }

    /// The settings for `examples` examples whose longest is about `longest` tokens, on a
    /// model whose weights take `modelBytes`.
    func settings(examples: Int, longest: Int, modelBytes: Int64) -> LabSettings {
        var settings = LabSettings()
        // Small models have room for bigger batches, which train more smoothly.
        settings.batch = modelBytes < 2_000_000_000 ? 4 : 2
        let trained = max(examples - max(examples / 10, 1), 1)
        func steps(passes: Int, least: Int, most: Int) -> Int {
            min(max(trained * passes / settings.batch, least), most)
        }
        switch self {
        case .quick:
            settings.steps = steps(passes: 2, least: 60, most: 300)
            settings.layers = 8
        case .balanced, .custom:
            settings.steps = steps(passes: 3, least: 150, most: 1000)
            settings.layers = 16
        case .thorough:
            settings.steps = steps(passes: 5, least: 300, most: 3000)
            settings.layers = -1
            settings.rank = 16
            settings.rate = 5e-5
        }
        // Room for the longest example and the wrapping around it, in the sizes models like.
        settings.length = [256, 512, 1024, 2048].first { $0 >= longest + 64 } ?? 2048
        return settings
    }
}

/// A point on a run's chart.
struct LabPoint: Equatable, Codable, Identifiable {
    var step: Int
    var loss: Double

    var id: Int { step }
}

/// One training run: what it was given, how it went, and where its result is.
struct LabRun: Identifiable, Equatable, Codable {
    enum State: String, Codable {
        /// Starting up: loading the model and the examples.
        case starting
        case running, paused
        /// Ended by you; what it had learned by its last checkpoint is kept.
        case stopped
        case done, failed
    }

    var id = UUID()
    var name: String
    var created = Date()
    /// The base model's name and folder.
    var model: String
    var modelFolder: String
    var modelBytes: Int64 = 0
    var dataset: String
    var examples = 0
    var preset: LabPreset = .balanced
    var settings = LabSettings()
    var state: State = .starting
    var step = 0
    /// The loss on what it's training on, and on the examples held back.
    var points: [LabPoint] = []
    var checks: [LabPoint] = []
    var stepsPerSecond = 0.0
    var tokensPerSecond = 0.0
    /// Gigabytes at the most.
    var memory = 0.0
    var seconds = 0.0
    var parameters = 0
    var trainable = 0
    /// The last step a checkpoint was saved at.
    var saved = 0
    var problem: String?
    /// What it's doing before the first step ("Loading the model").
    var phase: String?
    /// Set when the run makes a new model from nothing; nil for one that teaches a model.
    var scratch: LabShape?

    /// The most points kept for the chart; older ones are thinned, never the newest.
    static let mostPoints = 600

    var isActive: Bool { state == .starting || state == .running || state == .paused }
    /// Something was learned and saved, so it can be tried and used.
    var hasResult: Bool { saved > 0 || state == .done }
    var fraction: Double { settings.steps > 0 ? min(Double(step) / Double(settings.steps), 1) : 0 }

    /// How long is left at the pace of the last report.
    var remaining: Double? {
        guard state == .running, stepsPerSecond > 0, step < settings.steps else { return nil }
        return Double(settings.steps - step) / stepsPerSecond
    }

    /// Takes in one line from the runner.
    mutating func apply(_ event: LabEvent) {
        switch event {
        case .versions: break
        case .loading(let what):
            switch what {
            case "data": phase = scratch == nil ? "Reading your examples" : "Reading what you gave it"
            case "design": phase = "Laying out a blank model"
            default: phase = "Loading the model"
            }
        case .started(let count, _, _, _):
            examples = count
            phase = "Checking where it starts from"
        case .model(_, _, let all, let learning):
            parameters = all
            trainable = learning
        case .train(let progress):
            state = state == .paused ? .paused : .running
            phase = nil
            step = progress.step
            stepsPerSecond = progress.stepsPerSecond
            tokensPerSecond = progress.tokensPerSecond
            memory = max(memory, progress.memory)
            seconds = progress.seconds
            Self.add(LabPoint(step: progress.step, loss: progress.loss), to: &points)
        case .check(let at, let loss):
            Self.add(LabPoint(step: at, loss: loss), to: &checks)
        case .saved(let at):
            saved = max(saved, at)
        case .done(let took, _):
            state = .done
            seconds = max(seconds, took)
            saved = max(saved, step)
            phase = nil
        case .stopped:
            state = .stopped
            phase = nil
        case .failed(let message):
            state = .failed
            problem = message
            phase = nil
        case .text, .fetched: break
        }
    }

    private static func add(_ point: LabPoint, to points: inout [LabPoint]) {
        guard point.loss.isFinite else { return }
        if let last = points.last, last.step >= point.step { points.removeAll { $0.step >= point.step } }
        points.append(point)
        // Thin the older half once it's long: every other point, the newest all kept.
        if points.count > mostPoints {
            let half = points.count / 2
            points = points.prefix(half).enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil } + points.suffix(points.count - half)
        }
    }

    /// The process is gone (the app quit, or it crashed) while this said it was going.
    mutating func interrupted() {
        guard isActive else { return }
        state = saved > 0 ? .stopped : .failed
        if saved == 0 { problem = "It was interrupted before its first checkpoint." }
        phase = nil
    }

    // MARK: Reading the result

    /// How the run went, in a sentence.
    var verdict: String? {
        guard let first = checks.first ?? points.first, let last = checks.last ?? points.last, first.step != last.step else { return nil }
        let fell = first.loss > 0 ? (first.loss - last.loss) / first.loss : 0
        if scratch != nil {
            if isMemorising { return "It kept getting better on what it read but worse on the pieces held back: it's learning its text by heart. More text would help more than more steps." }
            if fell > 0.5 { return "It learned: its error on text it never read fell by \(Int((fell * 100).rounded()))%. From nothing, that's the shape of the language and a good deal of the style." }
            if fell > 0.2 { return "It's learning: its error on text it never read fell by \(Int((fell * 100).rounded()))%. More text or more steps would take it further." }
            if fell > 0 { return "It barely moved. A blank model needs more text, more steps, or both." }
            return "It got worse. Try gentler steps (a lower learning rate)."
        }
        if isMemorising { return "It kept getting better on what it trained on but worse on the examples held back: it has started to memorise. An earlier checkpoint or fewer steps would do better." }
        if fell > 0.6 { return "It learned your examples well: its error on examples it never trained on fell by \(Int((fell * 100).rounded()))%." }
        if fell > 0.2 { return "It learned something: its error on examples it never trained on fell by \(Int((fell * 100).rounded()))%. More examples or more steps would take it further." }
        if fell > 0 { return "It barely moved. The examples may be too few or too unalike, or the model already answers this way." }
        return "It got worse. Try gentler steps (a lower learning rate) or check the examples."
    }

    /// The held-back error has turned upward while the training error kept falling.
    var isMemorising: Bool {
        guard checks.count >= 3, let lowest = checks.map(\.loss).min(), let last = checks.last,
              let firstTrain = points.first, let lastTrain = points.last else { return false }
        return last.loss > lowest * 1.15 && lastTrain.loss < firstTrain.loss
    }
}

/// Where the lab keeps what it makes.
enum LabStore {
    static var folder: URL { AgentTools.root.appendingPathComponent("lab", isDirectory: true) }
    static var runs: URL { folder.appendingPathComponent("runs", isDirectory: true) }
    static var environment: URL { folder.appendingPathComponent("env", isDirectory: true) }
    static var draft: URL { folder.appendingPathComponent("draft.json") }
    private static let log = StoredFile.logger("ModelLab")

    /// The most runs kept; the oldest go, with what they made.
    static let mostRuns = 30

    static func folder(of run: UUID) -> URL { runs.appendingPathComponent(run.uuidString, isDirectory: true) }
    static func adapter(of run: UUID) -> URL { folder(of: run).appendingPathComponent("adapter", isDirectory: true) }
    static func data(of run: UUID) -> URL { folder(of: run).appendingPathComponent("data", isDirectory: true) }
    /// The whole model a from-scratch run makes.
    static func model(of run: UUID) -> URL { folder(of: run).appendingPathComponent("model", isDirectory: true) }

    @discardableResult
    static func save(_ run: LabRun) -> Bool {
        StoredFile.write(json: run, to: folder(of: run.id).appendingPathComponent("run.json"), what: "a lab run", log: log)
    }

    /// Every saved run, newest first. A run that said it was going is one that was cut
    /// short: nothing trains while the app isn't running. Call off the main thread.
    static func load() -> [LabRun] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: runs, includingPropertiesForKeys: nil)) ?? []
        var found: [LabRun] = []
        for folder in folders {
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  var run = StoredFile.load(LabRun.self, from: folder.appendingPathComponent("run.json"), what: "a lab run", log: log).value,
                  run.id.uuidString == folder.lastPathComponent else { continue }
            run.settings = run.settings.checked
            run.scratch = run.scratch?.checked
            run.name = String(run.name.prefix(80))
            if run.isActive {
                run.interrupted()
                save(run)
            }
            found.append(run)
        }
        found.sort { $0.created > $1.created }
        for old in found.dropFirst(mostRuns) { remove(old.id) }
        return Array(found.prefix(mostRuns))
    }

    static func remove(_ run: UUID) {
        try? FileManager.default.removeItem(at: folder(of: run))
    }

    /// The newest checkpoint a run left, to carry on from.
    static func checkpoint(of run: UUID) -> URL? {
        // A run leaves one or the other: an adapter, or a model of its own.
        [adapter(of: run).appendingPathComponent("adapters.safetensors"), model(of: run).appendingPathComponent("model.safetensors")]
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
#endif
