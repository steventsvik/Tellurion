#if os(macOS)
import AppKit
import SwiftUI

/// A project's dreams: when it has them, what they came up with, and what you made of it.
struct DreamProject: Codable, Equatable, Identifiable {
    var id = UUID()
    var root: String
    /// Set while it dreams at night: since when. Nil when only you start one.
    var nightlySince: Date?
    var hour = 2
    var ideas: [DreamIdea] = []
    var dreams: [DreamRecord] = []
    /// Sessions up to here were looked at.
    var lookedUntil: Date?

    var name: String { (root as NSString).lastPathComponent }

    static let quiet: TimeInterval = 300

    /// Whether the night's dream should begin: its hour has passed since the last one, and
    /// nobody has touched the Mac for a while.
    func isDue(now: Date, idle: TimeInterval, lowPower: Bool, calendar: Calendar = .current) -> Bool {
        guard let nightlySince, idle >= Self.quiet, !lowPower else { return false }
        guard let today = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) else { return false }
        let last = today <= now ? today : calendar.date(byAdding: .day, value: -1, to: today) ?? today
        return max(nightlySince, dreams.last?.date ?? .distantPast) < last
    }

    /// Takes in what a dream found. You may have accepted or dismissed ideas while it ran.
    mutating func take(_ new: [DreamIdea], again: [UUID: [DreamMoment]], record: DreamRecord, until: Date) {
        let titles = Set(ideas.map { $0.title.lowercased() })
        ideas += new.filter { !titles.contains($0.title.lowercased()) }
        if record.problem == nil {
            for index in ideas.indices where ideas[index].state == .accepted && ideas[index].found < record.date {
                ideas[index].looks += 1
                ideas[index].again += again[ideas[index].id] ?? []
            }
            lookedUntil = until
        }
        dreams = (dreams + [record]).suffix(100)
    }
}

/// Dream Mode: looks back over your sessions, and suggests what your agents could learn from
/// them. Reading the sessions uses no model; one request with no tools turns what was found
/// into ideas; and an idea changes nothing until you accept it.
final class DreamMode: ObservableObject {
    static let shared = DreamMode()

    enum Thinker: String, CaseIterable, Identifiable {
        case haiku, sonnet, opus, codex, mac

        var id: String { rawValue }
        var title: String {
            switch self {
            case .haiku: return "Claude Haiku"
            case .sonnet: return "Claude Sonnet"
            case .opus: return "Claude Opus"
            case .codex: return "Codex"
            case .mac: return "A model on this Mac"
            }
        }
    }

    /// What a thinker made of the moments.
    struct Thought {
        var json: Data?
        var dollars: Double?
        var problem: String?
    }

    typealias Think = (_ thinker: Thinker, _ prompt: String, _ run: HeadlessAgent.Run) async -> Thought

    @Published private(set) var projects: [DreamProject] = []
    /// The project that's dreaming, and what it's doing.
    @Published private(set) var dreaming: (root: String, step: String)?
    @Published private(set) var problem: String?
    @AppStorage("DreamMode.thinker") private var thinkerName = Thinker.sonnet.rawValue

    var thinker: Thinker {
        get { Thinker(rawValue: thinkerName) ?? .sonnet }
        set {
            thinkerName = newValue.rawValue
            objectWillChange.send()
        }
    }

    private let store: URL
    private let roots: SessionSearchRoots
    private let think: Think
    private var run: HeadlessAgent.Run?
    private var timer: Timer?
    private var loaded = false
    private static let log = StoredFile.logger("Dreams")
    private static let reading = "Reading your sessions"
    /// How long reading the sessions may take; it's usually seconds.
    private static let readLimit: TimeInterval = 120
    /// The most a dream with Claude may cost, in dollars.
    static let most = 0.5

    init(store: URL = AgentTools.root.appendingPathComponent("dreams", isDirectory: true), roots: SessionSearchRoots = .standard,
         think: @escaping Think = DreamMode.ask) {
        self.store = store
        self.roots = roots
        self.think = think
    }

    /// Reads what's kept and, when a project dreams at night, watches the clock.
    func start() {
        guard !loaded, TellurionSettings.isOn(.dreams) else { return }
        load()
        watch()
    }

    func load() {
        loaded = true
        let files = (try? FileManager.default.contentsOfDirectory(at: store, includingPropertiesForKeys: nil)) ?? []
        projects = files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(DreamProject.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func turnedOff() {
        stop()
        timer?.invalidate()
        timer = nil
        loaded = false
        projects = []
    }

    /// The clock runs only while some project dreams at night.
    private func watch() {
        guard projects.contains(where: { $0.nightlySince != nil }) else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard dreaming == nil else { return }
        // Any input at all: the constant for it has no name in Swift.
        let idle = CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if let due = projects.first(where: { $0.isDue(now: Date(), idle: idle, lowPower: lowPower) }) { dream(due.root) }
    }

    // MARK: Projects

    func project(_ root: String) -> DreamProject? { projects.first { $0.root == root } }

    private func change(_ root: String, _ edit: (inout DreamProject) -> Void) {
        var project = project(root) ?? DreamProject(root: root)
        edit(&project)
        if let index = projects.firstIndex(where: { $0.root == root }) { projects[index] = project } else { projects.append(project) }
        do {
            try StoredFile.writePrivately(StoredFile.encoder.encode(project), to: store.appendingPathComponent("\(project.id.uuidString).json"))
        } catch {
            Self.log.error("Couldn't save a project's dreams: \(error.localizedDescription, privacy: .public)")
        }
        watch()
    }

    func setNightly(_ on: Bool, hour: Int, for root: String) {
        change(root) {
            $0.hour = min(max(hour, 0), 23)
            $0.nightlySince = on ? $0.nightlySince ?? Date() : nil
        }
    }

    // MARK: Dreaming

    /// Ends the dream at once, also while a read is stuck: what comes back late is dropped.
    func stop() { giveUp("Stopped.") }

    private func giveUp(_ why: String) {
        guard let run, let dreaming else { return }
        run.stop()
        finish(run, dreaming.root, DreamRecord(problem: why), ([], [:]), until: Date())
    }

    private func finish(_ run: HeadlessAgent.Run, _ root: String, _ record: DreamRecord,
                        _ answer: (new: [DreamIdea], again: [UUID: [DreamMoment]]), until: Date) {
        guard self.run === run else { return }
        change(root) { $0.take(answer.new, again: answer.again, record: record, until: until) }
        dreaming = nil
        self.run = nil
        problem = record.problem
    }

    /// Looks back over the project's sessions since the last dream.
    func dream(_ root: String) {
        guard dreaming == nil else { return }
        problem = nil
        dreaming = (root, Self.reading)
        let run = HeadlessAgent.Run()
        self.run = run
        let thinker = thinker, think = think, roots = roots, begun = Date()
        let since = project(root)?.lookedUntil ?? begun.addingTimeInterval(-DreamMoments.firstLook)
        let ideas = project(root)?.ideas ?? []
        // macOS holds a read until you've answered whether Tellurion may see a folder.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.readLimit) { [weak self, weak run] in
            guard let self, let run, self.run === run, self.dreaming?.step == Self.reading else { return }
            self.giveUp("Reading the sessions took too long. If macOS asked whether Tellurion may use a folder, answer that and dream again.")
        }
        Task.detached(priority: .utility) {
            var record = DreamRecord(date: begun)
            let (found, known) = await Self.offMain { () -> (DreamMoments.Found, [String]) in
                let found = DreamMoments.find(root: root, since: since, roots: roots) { run.isStopped }
                let notes = found.moments.isEmpty ? [] : ProjectMemory.load(folder: root).notes
                return (found, Self.known(notes))
            }
            record.sessions = found.sessions
            record.moments = found.moments.count
            var answer: (new: [DreamIdea], again: [UUID: [DreamMoment]]) = ([], [:])
            if run.isStopped {
                record.problem = "Stopped."
            } else if !found.moments.isEmpty {
                let count = found.moments.count
                await MainActor.run {
                    if self.run === run { self.dreaming = (root, "Thinking about \(count) moment\(count == 1 ? "" : "s")") }
                }
                record.thinker = thinker.title
                let thought = await think(thinker, DreamAnswer.prompt(found.moments, known: known, ideas: ideas), run)
                record.dollars = thought.dollars
                if run.isStopped {
                    record.problem = "Stopped."
                } else if let json = thought.json, let read = DreamAnswer.read(json, moments: found.moments, ideas: ideas) {
                    answer = read
                } else {
                    record.problem = thought.problem ?? "\(thinker.title)'s answer couldn't be read."
                }
            }
            record.ideas = answer.new.count
            let done = record, result = answer
            await MainActor.run { self.finish(run, root, done, result, until: begun) }
        }
    }

    /// What the project's agents are told already, a line each.
    static func known(_ notes: [ProjectMemory.Note]) -> [String] {
        notes.flatMap { note -> [String] in
            guard note.source == .instructions else { return [String("\(note.title): \(note.summary)".prefix(200))] }
            return note.body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2).prefix(160)) }
        }
    }

    private static func offMain<Value>(_ work: @escaping () -> Value) async -> Value {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .utility).async { done.resume(returning: work()) } }
    }

    /// One request, with no tools: it can only answer.
    static func ask(_ thinker: Thinker, _ prompt: String, _ run: HeadlessAgent.Run) async -> Thought {
        if thinker == .mac { return await askHere(prompt) }
        return await offMain {
            let engine: HeadlessAgent.Engine = thinker == .codex ? .codex : .claude
            guard let tool = ToolPath.find(engine.rawValue) else { return Thought(problem: "\(engine.title) isn't installed.") }
            let instructions = DreamAnswer.instructions + (engine == .codex ? "\n\nAnswer with only a JSON object of this schema:\n\(DreamAnswer.schema)" : "")
            var arguments = HeadlessAgent.arguments(engine, instructions: instructions, schema: DreamAnswer.schema, session: nil,
                                                    model: engine == .codex ? nil : thinker.rawValue)
            if engine == .claude { arguments += ["--max-budget-usd", String(most)] }
            let input = HeadlessAgent.prompt(engine, instructions: instructions, session: nil, body: prompt)
            let result = HeadlessAgent.run(run, tool: tool, arguments: arguments, input: Data(input.utf8), limit: 300)
            let parsed = HeadlessAgent.parse(result, engine: engine)
            return Thought(json: parsed.json, dollars: parsed.usage?.dollars, problem: run.timedOut ? "\(engine.title) took too long." : parsed.error)
        }
    }

    /// A model in Ollama or LM Studio. When none can, that's said: it never goes to a paid one.
    static func askHere(_ prompt: String, client: SmallJobClient = .live) async -> Thought {
        let instructions = DreamAnswer.instructions + "\n\nAnswer with only a JSON object of this schema:\n\(DreamAnswer.schema)"
        let chosen = UserDefaults.standard.string(forKey: SmallJobs.modelKey)
        switch SmallJobModels.pick(await client.models(), chosen: chosen, characters: instructions.count + prompt.count, output: 2000) {
        case .none(let why): return Thought(problem: "No model on this Mac could: \(why). Load one in Ollama or LM Studio, or pick another here.")
        case .model(let model):
            do {
                let answer = try await client.ask(model, instructions: instructions, prompt: prompt, outputTokens: 2000, timeout: 600)
                return Thought(json: HeadlessAgent.object(in: SmallJobText.withoutReasoning(answer)))
            } catch let failure as SmallJobClient.Failure {
                return Thought(problem: "\(model.name): \(failure.reason).")
            } catch {
                return Thought(problem: "\(model.name) didn't answer.")
            }
        }
    }

    // MARK: Ideas

    /// Saves an idea's text, as you left it, where agents will read it.
    func accept(_ idea: DreamIdea, text: String, in root: String) {
        guard project(root)?.ideas.contains(where: { $0.id == idea.id && $0.state != .accepted }) == true else { return }
        problem = nil
        var edited = idea
        edited.text = text
        Task { @MainActor in
            let result = await Self.offMain { () -> Result<DreamChange, Error> in
                Result { try DreamChange.apply(edited, root: root, memory: ProjectMemory.load(folder: root).claudeFolder) }
            }
            switch result {
            case .success(let applied):
                self.set(idea.id, in: root) {
                    $0.text = text
                    $0.applied = applied
                    $0.state = .accepted
                    $0.found = Date()
                    $0.looks = 0
                    $0.again = []
                }
            case .failure(let error): self.problem = error.localizedDescription
            }
        }
    }

    func dismiss(_ idea: DreamIdea, in root: String) { set(idea.id, in: root) { $0.state = .dismissed } }

    /// Takes back what accepting it wrote; the idea waits for you again.
    func undo(_ idea: DreamIdea, in root: String) {
        problem = nil
        do {
            try idea.applied?.undo()
            set(idea.id, in: root) {
                $0.applied = nil
                $0.state = .new
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    func bringBack(_ idea: DreamIdea, in root: String) { set(idea.id, in: root) { $0.state = .new } }

    private func set(_ id: UUID, in root: String, _ edit: (inout DreamIdea) -> Void) {
        change(root) { project in
            if let index = project.ideas.firstIndex(where: { $0.id == id }) { edit(&project.ideas[index]) }
        }
    }
}
#endif
