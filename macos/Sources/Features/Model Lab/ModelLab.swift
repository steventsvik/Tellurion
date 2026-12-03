#if os(macOS)
import AppKit
import Foundation

/// The Model Lab: pick a model, give it examples, train it on this Mac, and try what came out.
///
/// Everything it knows is kept here rather than in the window, so closing the window (or
/// changing the app's design, which rebuilds it) loses nothing and a run carries on.
final class ModelLab: ObservableObject {
    static let shared = ModelLab()

    enum Page: String, CaseIterable, Identifiable, Codable {
        case model, examples, train, result

        var id: String { rawValue }

        var title: String {
            switch self {
            case .model: return "Model"
            case .examples: return "Examples"
            case .train: return "Train"
            case .result: return "Try it"
            }
        }
    }

    @Published var page: Page = .model
    @Published private(set) var environment: LabEnvironment.State = .unknown

    // The model
    @Published private(set) var models: [LabModel] = []
    @Published private(set) var lookingForModels = false
    /// The chosen model's folder.
    @Published var chosen: String? { didSet { if chosen != oldValue { saveDraft() } } }
    /// The repository being downloaded, and how far along it is (0 to 1), when known.
    @Published private(set) var downloading: String?
    @Published private(set) var downloaded = 0.0
    @Published private(set) var downloadProblem: String?
    /// Whether a run teaches the chosen model or makes a new one of its design from nothing.
    @Published var way: LabWay = .adapter {
        didSet {
            guard way != oldValue else { return }
            // Numbers set by hand for one way don't suit the other.
            if preset == .custom { preset = .balanced }
            saveDraft()
        }
    }
    /// How big a model made from nothing is.
    @Published var size: LabSize = .small { didSet { if size != oldValue { saveDraft() } } }

    // The examples
    @Published var dataset = LabDataset(name: "") { didSet { if dataset != oldValue { saveDraft() } } }
    /// What the last import did, in words.
    @Published var importNote: String?
    @Published private(set) var importing = false

    // The run
    @Published var preset: LabPreset = .balanced { didSet { if preset != oldValue { saveDraft() } } }
    @Published var custom = LabSettings() { didSet { if custom != oldValue { saveDraft() } } }
    /// The run on show: the one going, or an earlier one opened to look at.
    @Published private(set) var run: LabRun?
    @Published private(set) var runs: [LabRun] = []

    // Trying it
    @Published var question = ""
    @Published private(set) var before = ""
    @Published private(set) var after = ""
    /// Which answer is being written: nil, "before" or "after".
    @Published private(set) var answering: String?
    @Published private(set) var answerProblem: String?

    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.lab", qos: .userInitiated)
    private var trainer: LabProcess?
    private var fetcher: LabProcess?
    private var answerer: LabProcess?
    private var opened = false
    private var awake: NSObjectProtocol?
    private var downloadTimer: Timer?
    private var draftSave: DispatchWorkItem?

    private init() {}

    // MARK: What's chosen

    var model: LabModel? { models.first { $0.folder == chosen } }

    /// The settings a run would start with now.
    var settings: LabSettings {
        guard preset != .custom else { return custom.checked }
        if way == .scratch { return preset.scratchSettings(tokens: dataset.readingTokens, size: blankSize) }
        return preset.settings(examples: dataset.examples.count, longest: dataset.longestTokens, modelBytes: model?.bytes ?? 0)
    }

    var isTraining: Bool { run?.isActive == true && trainer != nil }

    /// The size a blank model would be made at: a model whose files don't say enough
    /// about its design can only be made at its own.
    var blankSize: LabSize {
        guard let model, LabSize.canResize(model) else { return .own }
        return size
    }

    /// How a run would fit in this Mac's memory, for the model and the way chosen.
    func fit(of model: LabModel) -> LabFit {
        way == .scratch ? LabFit.of(blankParameters: blankSize.parameters(of: model)) : LabFit.of(modelBytes: model.bytes)
    }

    /// What stands in the way of starting, or nil.
    var cannotStart: String? {
        if !environment.isReady { return "Set the lab up first." }
        guard let model else { return "Choose a model first." }
        if fit(of: model) == .tooBig {
            return way == .scratch ? "A blank model that size is too big to train on this Mac. Choose a smaller size."
                : "\(model.name) is too big to train on this Mac."
        }
        if let problem = way == .scratch ? dataset.readingProblem : dataset.problem { return problem }
        if isTraining { return "A run is already going." }
        return nil
    }

    // MARK: Opening

    /// The window appeared: find out what's set up and what's on this Mac. Once per launch
    /// for the slow parts; the model list is looked at again each time.
    func open() {
        refreshModels()
        guard !opened else { return }
        opened = true
        queue.async {
            let state = LabEnvironment.check()
            let runs = LabStore.load()
            let draft = StoredFile.load(Draft.self, from: LabStore.draft, what: "the lab's draft", log: Self.log).value
            DispatchQueue.main.async {
                self.environment = state
                self.runs = runs
                if let draft {
                    self.dataset = LabDataset(name: String(draft.dataset.name.prefix(80)),
                                              examples: LabDataset.cleaned(draft.dataset.examples).kept, source: String(draft.dataset.source.prefix(120)),
                                              texts: LabDataset.cleaned(draft.dataset.texts))
                    self.way = draft.way ?? .adapter
                    self.size = draft.size ?? .small
                    self.chosen = draft.chosen
                    self.preset = draft.preset
                    self.custom = draft.custom.checked
                }
                if self.run == nil { self.run = runs.first }
            }
        }
    }

    private static let log = StoredFile.logger("ModelLab")

    private struct Draft: Codable {
        var dataset: LabDataset
        var chosen: String?
        var preset: LabPreset
        var custom: LabSettings
        var way: LabWay?
        var size: LabSize?
    }

    /// Saved a moment after the last change, off the main thread.
    private func saveDraft() {
        guard opened else { return }
        draftSave?.cancel()
        let draft = Draft(dataset: dataset, chosen: chosen, preset: preset, custom: custom, way: way, size: size)
        let work = DispatchWorkItem {
            _ = StoredFile.write(json: draft, to: LabStore.draft, what: "the lab's draft", log: Self.log)
        }
        draftSave = work
        queue.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    // MARK: Setting up

    func setUp() {
        if case .settingUp = environment { return }
        environment = .settingUp("Starting")
        queue.async {
            let state = LabEnvironment.setUp { line in DispatchQueue.main.async { self.environment = .settingUp(line) } }
            DispatchQueue.main.async { self.environment = state }
        }
    }

    func removeEnvironment() {
        guard !isTraining else { return }
        environment = .missing
        queue.async { LabEnvironment.remove() }
    }

    // MARK: Models

    /// Models added from a folder of their own, outside Hugging Face's cache.
    private var added: [LabModel] = []

    func refreshModels() {
        guard !lookingForModels else { return }
        lookingForModels = true
        let chosen = chosen
        let known = Set(added.map(\.folder))
        let made = runs.filter { $0.scratch != nil && $0.hasResult && !$0.isActive }
        queue.async {
            // The models you made from nothing are models too: they can be taught, or read more.
            let found = made.compactMap { LabModelReader.read(folder: LabStore.model(of: $0.id).path, name: "Yours · " + $0.name) }
                + LabModelReader.downloaded()
            // The chosen one may live in a folder of its own, picked in an earlier launch.
            let restored = chosen.flatMap { folder in
                found.contains { $0.folder == folder } || known.contains(folder) ? nil : LabModelReader.read(folder: folder)
            }
            DispatchQueue.main.async {
                if let restored { self.added.append(restored) }
                // A folder that's gone since isn't a model any more.
                self.added.removeAll { !FileManager.default.fileExists(atPath: $0.folder + "/config.json") }
                self.models = Self.merged(self.added, found)
                self.lookingForModels = false
                if let chosen = self.chosen, !self.models.contains(where: { $0.folder == chosen }) { self.chosen = nil }
                if self.chosen == nil, self.models.count == 1 { self.chosen = self.models[0].folder }
            }
        }
    }

    /// Your own folders first, then the cache's, each model once.
    static func merged(_ added: [LabModel], _ found: [LabModel]) -> [LabModel] {
        var seen = Set<String>()
        return (added + found).filter { seen.insert($0.folder).inserted }
    }

    /// Adds a model from a folder you pick (one already in MLX's format).
    func addModel(folder: URL) {
        queue.async {
            let model = LabModelReader.read(folder: folder.path)
            // A model that brings Python of its own is told so, not that it isn't a model.
            let refused = model == nil && FileManager.default.fileExists(atPath: folder.appendingPathComponent("config.json").path)
                ? LabModelReader.refusal(folder: folder.path) : nil
            DispatchQueue.main.async {
                guard let model else {
                    self.downloadProblem = refused ?? "\(folder.lastPathComponent) isn't a model in MLX's format: it needs a config.json and .safetensors weights."
                    return
                }
                self.downloadProblem = nil
                if !self.models.contains(where: { $0.folder == model.folder }) {
                    self.added.insert(model, at: 0)
                    self.models = Self.merged(self.added, self.models)
                }
                self.chosen = model.folder
            }
        }
    }

    func isDownloaded(_ starter: LabStarter) -> Bool {
        models.contains { $0.name == starter.repo }
    }

    func download(_ starter: LabStarter) {
        guard downloading == nil, environment.isReady else { return }
        downloading = starter.repo
        downloaded = 0
        downloadProblem = nil
        let process = LabProcess(arguments: ["fetch", "--repo", starter.repo]) { [weak self] event in
            guard let self else { return }
            switch event {
            case .fetched(let folder):
                self.endDownload()
                self.addModel(folder: URL(fileURLWithPath: folder))
                self.refreshModels()
            case .failed(let message):
                self.endDownload()
                self.downloadProblem = "Couldn't download \(starter.title): \(message)"
            case .stopped:
                self.endDownload()
            default: break
            }
        }
        fetcher = process
        guard process.start() else { return endDownload() }
        // How far along: the size of what's arrived, against the size it will be.
        let folder = LabModelReader.cache.appendingPathComponent("models--" + starter.repo.replacingOccurrences(of: "/", with: "--"))
        downloadTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.queue.async {
                let size = Self.size(of: folder.appendingPathComponent("blobs"))
                DispatchQueue.main.async {
                    guard let self, self.downloading == starter.repo else { return }
                    self.downloaded = min(Double(size) / Double(max(starter.bytes, 1)), 0.99)
                }
            }
        }
    }

    func cancelDownload() {
        fetcher?.stop()
    }

    private func endDownload() {
        downloadTimer?.invalidate()
        downloadTimer = nil
        downloading = nil
        fetcher = nil
    }

    private static func size(of folder: URL) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: Examples

    /// Adds what an import found to the examples, cleaned, and says what happened.
    private func take(_ result: LabImport.Result, from source: String) {
        importing = false
        if let problem = result.problem {
            importNote = problem
            return
        }
        let had = dataset.examples.count
        let (kept, _) = LabDataset.cleaned(dataset.examples + result.examples)
        let added = kept.count - had
        dataset.examples = kept
        if dataset.source.isEmpty { dataset.source = source }
        if dataset.name.isEmpty { dataset.name = source }
        let left = result.examples.count - added
        importNote = "Added \(added) example\(added == 1 ? "" : "s") from \(source)."
            + (left > 0 ? " \(left) left out as repeats, empty or too long." : "")
            + (result.skipped > 0 ? " \(result.skipped) line\(result.skipped == 1 ? "" : "s") weren't examples." : "")
    }

    func importFile(_ url: URL) {
        importing = true
        queue.async {
            let result = LabImport.file(url)
            DispatchQueue.main.async { self.take(result, from: url.lastPathComponent) }
        }
    }

    func importPasted(_ text: String) {
        take(LabImport.pasted(text), from: "what you pasted")
    }

    func importSessions(project: String) {
        importing = true
        queue.async {
            let result = LabImport.sessions(project: project)
            DispatchQueue.main.async { self.take(result, from: "your sessions in " + (project as NSString).lastPathComponent) }
        }
    }

    /// Adds files and folders of text for a blank model to read. They're counted now and
    /// read when a run starts.
    func importText(_ urls: [URL]) {
        importing = true
        queue.async {
            let found = urls.prefix(LabDataset.mostTexts).map { ($0, LabTextReader.scan($0)) }
            DispatchQueue.main.async {
                self.importing = false
                let sources = found.compactMap(\.1)
                let had = Set(self.dataset.texts.map(\.path))
                self.dataset.texts = LabDataset.cleaned(self.dataset.texts.filter { old in !sources.contains { $0.path == old.path } } + sources)
                if self.dataset.name.isEmpty, let first = sources.first { self.dataset.name = first.name }
                let empty = found.filter { $0.1 == nil }.map(\.0.lastPathComponent)
                let fresh = sources.filter { !had.contains($0.path) }
                var note = fresh.isEmpty ? "" : "Added \(LabFormat.size(Int64(fresh.reduce(0) { $0 + $1.bytes }))) of text in \(fresh.reduce(0) { $0 + $1.files }) file\(fresh.reduce(0) { $0 + $1.files } == 1 ? "" : "s")."
                if !empty.isEmpty { note += (note.isEmpty ? "" : " ") + "No text found in \(empty.joined(separator: ", "))." }
                self.importNote = note.isEmpty ? "Counted again." : note
            }
        }
    }

    func remove(_ source: LabTextSource) {
        dataset.texts.removeAll { $0.path == source.path }
    }

    func add(prompt: String, answer: String) {
        let (kept, _) = LabDataset.cleaned(dataset.examples + [LabExample(prompt: prompt, answer: answer)])
        dataset.examples = kept
    }

    func remove(_ example: LabExample) {
        dataset.examples.removeAll { $0.id == example.id }
    }

    func clearExamples() {
        dataset = LabDataset(name: "")
        importNote = nil
    }

    // MARK: Training

    func start() {
        guard cannotStart == nil, let model else { return }
        var run = LabRun(name: dataset.name.isEmpty ? model.name : dataset.name, model: model.name, modelFolder: model.folder,
                         dataset: dataset.name)
        run.modelBytes = model.bytes
        run.examples = dataset.examples.count
        run.preset = preset
        run.settings = settings
        run.phase = "Getting ready"
        if way == .scratch {
            // One that was shown conversations can be asked things; one that only read carries text on.
            run.scratch = LabShape(size: blankSize, raw: dataset.examples.isEmpty)
            run.examples = 0
        }
        let dataset = dataset
        self.run = run
        runs.insert(run, at: 0)
        page = .train
        queue.async {
            let seed = UInt64(run.settings.seed) + 7
            let written = run.scratch == nil ? dataset.write(to: LabStore.data(of: run.id), seed: seed)
                : dataset.writeReading(to: LabStore.data(of: run.id), length: run.settings.length, seed: seed)
            LabStore.save(run)
            DispatchQueue.main.async {
                guard written else {
                    return self.take(.failed(run.scratch == nil ? "Couldn't write the examples to disk."
                                             : "Couldn't read that text, or write it to disk. Check the files are still there."), for: run.id)
                }
                self.launch(run, resume: nil)
            }
        }
    }

    /// Carries a stopped run on from its last checkpoint, for the steps it had left.
    func carryOn() {
        guard var run, !run.isActive, run.state != .done, !isTraining, environment.isReady,
              let checkpoint = LabStore.checkpoint(of: run.id) else { return }
        run.state = .starting
        run.problem = nil
        run.phase = "Picking up where it stopped"
        self.run = run
        replace(run)
        launch(run, resume: checkpoint.path)
    }

    private func launch(_ run: LabRun, resume: String?) {
        var settings = run.settings
        // Carrying on: only the steps it hadn't done.
        let done = resume == nil ? 0 : run.saved
        if resume != nil { settings.steps = max(run.settings.steps - done, 10) }
        let arguments = settings.arguments(model: run.modelFolder, data: LabStore.data(of: run.id).path,
                                           out: (run.scratch == nil ? LabStore.adapter(of: run.id) : LabStore.model(of: run.id)).path,
                                           resume: resume, scratch: run.scratch)
        let id = run.id
        let process = LabProcess(arguments: arguments) { [weak self] event in
            self?.take(Self.shifted(event, by: done, of: run.settings.steps), for: id)
        }
        trainer = process
        if awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .suddenTerminationDisabled],
                                                          reason: "A model is training")
        }
        if !process.start() { finished() }
    }

    /// A carried-on run counts its steps from zero again; on the chart they follow on.
    static func shifted(_ event: LabEvent, by done: Int, of steps: Int) -> LabEvent {
        guard done > 0 else { return event }
        switch event {
        case .train(var progress):
            progress.step += done
            progress.of = steps
            return .train(progress)
        case .check(let step, let loss): return .check(step: step + done, loss: loss)
        case .saved(let step): return .saved(step: step + done)
        default: return event
        }
    }

    private func take(_ event: LabEvent, for id: UUID) {
        guard var run = runs.first(where: { $0.id == id }) else { return }
        let was = run.state
        run.apply(event)
        // Paused is ours to say: the runner doesn't know it was frozen.
        if was == .paused, run.state == .running { run.state = .paused }
        replace(run)
        var ended = false
        switch event {
        case .done, .stopped, .failed: ended = true
        default: break
        }
        // To disk at each checkpoint and at the end; never for every step.
        switch event {
        case .saved, .check, .done, .stopped, .failed, .started:
            queue.async { LabStore.save(run) }
        default: break
        }
        if ended {
            finished()
            if run.state == .done, self.run?.id == id { page = .result }
            // A model made from nothing joins the ones that can be chosen.
            if run.scratch != nil, run.hasResult { refreshModels() }
        }
    }

    private func replace(_ run: LabRun) {
        if let index = runs.firstIndex(where: { $0.id == run.id }) { runs[index] = run }
        if self.run?.id == run.id { self.run = run }
    }

    private func finished() {
        trainer = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
    }

    func pause() {
        guard var run, run.state == .running, let trainer else { return }
        trainer.pause()
        run.state = .paused
        replace(run)
    }

    func resume() {
        guard var run, run.state == .paused, let trainer else { return }
        trainer.resume()
        run.state = .running
        replace(run)
    }

    func stop() {
        trainer?.stop()
    }

    /// The app is quitting: a run isn't left going with nobody to listen to it.
    func quitting() {
        trainer?.stop()
        fetcher?.stop()
        answerer?.stop()
    }

    func show(_ id: UUID) {
        guard let found = runs.first(where: { $0.id == id }) else { return }
        run = found
        before = ""
        after = ""
        answerProblem = nil
        page = found.hasResult && !found.isActive ? .result : .train
    }

    func delete(_ id: UUID) {
        guard runs.first(where: { $0.id == id })?.isActive != true else { return }
        let made = runs.first { $0.id == id }?.scratch != nil
        runs.removeAll { $0.id == id }
        if run?.id == id { run = runs.first }
        queue.async {
            LabStore.remove(id)
            // The model it made goes with it, from the list too.
            if made { DispatchQueue.main.async { self.refreshModels() } }
        }
    }

    // MARK: Trying it

    /// Asks the original model and the trained one the same thing, one after the other
    /// (two models at once would need twice the memory).
    func ask() {
        let prompt = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let run, run.hasResult, !prompt.isEmpty, answering == nil, !isTraining, environment.isReady else { return }
        before = ""
        after = ""
        answerProblem = nil
        // A model made from nothing has no "before" to compare with.
        guard run.scratch == nil else { return answer(prompt, run: run, tuned: true) { [weak self] in self?.answering = nil } }
        answer(prompt, run: run, tuned: false) { [weak self] in
            self?.answer(prompt, run: run, tuned: true) { self?.answering = nil }
        }
    }

    private func answer(_ prompt: String, run: LabRun, tuned: Bool, then: @escaping () -> Void) {
        let arguments = Self.answerArguments(prompt, run: run, tuned: tuned)
        answering = tuned ? "after" : "before"
        let process = LabProcess(arguments: arguments) { [weak self] event in
            guard let self else { return }
            switch event {
            case .text(let text):
                if tuned { self.after += text } else { self.before += text }
            case .done:
                self.answerer = nil
                then()
            case .failed(let message):
                self.answerer = nil
                self.answering = nil
                self.answerProblem = message
            case .stopped:
                self.answerer = nil
                self.answering = nil
            default: break
            }
        }
        answerer = process
        if !process.start() { answering = nil }
    }

    /// The runner's arguments for one answer: the original model, the model with what a run
    /// taught it, or the model a run made from nothing.
    static func answerArguments(_ prompt: String, run: LabRun, tuned: Bool) -> [String] {
        if let shape = run.scratch {
            // A little chance in each word: a small model asked for its single likeliest goes round in circles.
            return ["answer", "--model", LabStore.model(of: run.id).path, "--prompt", prompt, "--max-tokens", "300", "--temperature", "0.7"]
                + (shape.raw ? ["--raw"] : [])
        }
        var arguments = ["answer", "--model", run.modelFolder, "--prompt", prompt, "--max-tokens", "500"]
        if tuned { arguments += ["--adapter", LabStore.adapter(of: run.id).path] }
        return arguments
    }

    func stopAnswering() {
        answerer?.stop()
    }

    // MARK: Using it

    /// The command that chats with a run's model in a terminal.
    static func chatCommand(_ run: LabRun) -> String {
        let chat = LabStore.environment.appendingPathComponent("bin/mlx_lm.chat").path
        if run.scratch != nil {
            return "env -u PYTHONPATH -u PYTHONHOME \(AgentTools.shellQuote(chat)) --model \(AgentTools.shellQuote(LabStore.model(of: run.id).path))"
        }
        return "env -u PYTHONPATH -u PYTHONHOME \(AgentTools.shellQuote(chat)) --model \(AgentTools.shellQuote(run.modelFolder))"
            + " --adapter-path \(AgentTools.shellQuote(LabStore.adapter(of: run.id).path))"
    }

    /// The folder the chat loads its model from: the run's own for a model made from nothing.
    static func chatFolder(_ run: LabRun) -> String {
        run.scratch == nil ? run.modelFolder : LabStore.model(of: run.id).path
    }

    func chat() {
        guard let run, run.hasResult else { return }
        // The chat loads the model itself, not through the runner, so it's looked at here.
        if let refused = LabModelReader.refusal(folder: Self.chatFolder(run)) {
            answerProblem = refused
            return
        }
        SetupChecks.openTab(running: Self.chatCommand(run))
    }

    func revealResult() {
        guard let run else { return }
        NSWorkspace.shared.activateFileViewerSelecting([run.scratch == nil ? LabStore.adapter(of: run.id) : LabStore.model(of: run.id)])
    }
}
#endif
