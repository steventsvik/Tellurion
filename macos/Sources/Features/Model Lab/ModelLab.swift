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
        return preset.settings(examples: dataset.examples.count, longest: dataset.longestTokens, modelBytes: model?.bytes ?? 0)
    }

    var isTraining: Bool { run?.isActive == true && trainer != nil }

    /// What stands in the way of starting, or nil.
    var cannotStart: String? {
        if !environment.isReady { return "Set the lab up first." }
        guard let model else { return "Choose a model first." }
        if LabFit.of(modelBytes: model.bytes) == .tooBig { return "\(model.name) is too big to train on this Mac." }
        if let problem = dataset.problem { return problem }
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
                                              examples: LabDataset.cleaned(draft.dataset.examples).kept, source: String(draft.dataset.source.prefix(120)))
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
    }

    /// Saved a moment after the last change, off the main thread.
    private func saveDraft() {
        guard opened else { return }
        draftSave?.cancel()
        let draft = Draft(dataset: dataset, chosen: chosen, preset: preset, custom: custom)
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
        queue.async {
            let found = LabModelReader.downloaded()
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
            DispatchQueue.main.async {
                guard let model else {
                    self.downloadProblem = "\(folder.lastPathComponent) isn't a model in MLX's format: it needs a config.json and .safetensors weights."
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
        let dataset = dataset
        self.run = run
        runs.insert(run, at: 0)
        page = .train
        queue.async {
            let written = dataset.write(to: LabStore.data(of: run.id), seed: UInt64(run.settings.seed) + 7)
            LabStore.save(run)
            DispatchQueue.main.async {
                guard written else { return self.take(.failed("Couldn't write the examples to disk."), for: run.id) }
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
                                           out: LabStore.adapter(of: run.id).path, resume: resume)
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
        runs.removeAll { $0.id == id }
        if run?.id == id { run = runs.first }
        queue.async { LabStore.remove(id) }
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
        answer(prompt, run: run, tuned: false) { [weak self] in
            self?.answer(prompt, run: run, tuned: true) { self?.answering = nil }
        }
    }

    private func answer(_ prompt: String, run: LabRun, tuned: Bool, then: @escaping () -> Void) {
        var arguments = ["answer", "--model", run.modelFolder, "--prompt", prompt, "--max-tokens", "500"]
        if tuned { arguments += ["--adapter", LabStore.adapter(of: run.id).path] }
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

    func stopAnswering() {
        answerer?.stop()
    }

    // MARK: Using it

    /// The command that chats with a run's model in a terminal.
    static func chatCommand(_ run: LabRun) -> String {
        let chat = LabStore.environment.appendingPathComponent("bin/mlx_lm.chat").path
        return "env -u PYTHONPATH -u PYTHONHOME \(AgentTools.shellQuote(chat)) --model \(AgentTools.shellQuote(run.modelFolder))"
            + " --adapter-path \(AgentTools.shellQuote(LabStore.adapter(of: run.id).path))"
    }

    func chat() {
        guard let run, run.hasResult else { return }
        SetupChecks.openTab(running: Self.chatCommand(run))
    }

    func revealResult() {
        guard let run else { return }
        NSWorkspace.shared.activateFileViewerSelecting([LabStore.adapter(of: run.id)])
    }
}
#endif
