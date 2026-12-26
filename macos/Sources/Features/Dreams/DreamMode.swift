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
    /// How big each habit was when a model last thought about it, so it isn't asked again.
    var seen: [String: Int] = [:]

    var name: String { DreamScope.name(root) }

    /// What's new since the last dream: a habit counts again once it has grown by half.
    func fresh(_ moments: [DreamMoment]) -> [DreamMoment] {
        moments.filter { moment in
            guard moment.kind != .correction, let before = seenBefore(moment).flatMap({ seen[$0] }) else { return true }
            return moment.times >= before + max(3, before / 2)
        }
    }

    static func seenKey(_ moment: DreamMoment) -> String { "\(moment.kind.rawValue) \(moment.key)" }

    /// The name a habit was seen under. What you ask for again is named by its latest wording,
    /// so the same request goes by another name each time you make it.
    func seenBefore(_ moment: DreamMoment) -> String? {
        let key = Self.seenKey(moment)
        guard seen[key] == nil, moment.kind == .repeated || moment.kind == .routine else { return seen[key] == nil ? nil : key }
        let kind = moment.kind.rawValue + " ", wanted = DreamMoments.terms(moment.key)
        return seen.keys.filter { $0.hasPrefix(kind) && DreamMoments.alike(DreamMoments.terms(String($0.dropFirst(kind.count))), wanted) }.min()
    }

    /// The ideas waiting for you, the most useful first: the newest dream's, in its order.
    var waiting: [DreamIdea] {
        ideas.enumerated().filter { $0.element.state == .new }
            .sorted { $0.element.found != $1.element.found ? $0.element.found > $1.element.found : $0.offset < $1.offset }.map(\.element)
    }

    var accepted: [DreamIdea] {
        ideas.filter { $0.state == .accepted }.sorted { ($0.accepted ?? $0.found) > ($1.accepted ?? $1.found) }
    }

    /// How often accepted ideas' problems came up since they were last counted.
    func recount(_ works: [DreamWork], until: Date) -> [UUID: DreamProof] {
        var counted: [UUID: DreamProof] = [:]
        for idea in ideas where idea.state == .accepted {
            var proof = idea.proof
            guard let from = proof.until ?? idea.accepted, from < until else { continue }
            proof.sinceSessions += DreamMoments.sessions(works, after: from, until: until)
            proof.since += idea.moments.reduce(0) { $0 + DreamMoments.count($1, in: works, after: from, until: until) }
            proof.until = until
            counted[idea.id] = proof
        }
        return counted
    }

    /// What was said after this is new. A mark later than now comes from a clock that was wrong.
    func since(_ now: Date) -> Date { lookedUntil.flatMap { $0 <= now ? $0 : nil } ?? now.addingTimeInterval(-DreamMoments.lately) }

    static let quiet: TimeInterval = 300

    /// Whether the night's dream should begin: its hour has passed since the last one, and
    /// nobody has touched the Mac for a while.
    func isDue(now: Date, idle: TimeInterval, lowPower: Bool, calendar: Calendar = .current) -> Bool {
        guard let nightlySince, idle >= Self.quiet, !lowPower else { return false }
        guard let today = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) else { return false }
        let last = today <= now ? today : calendar.date(byAdding: .day, value: -1, to: today) ?? today
        // One dated later than now comes from a clock that was wrong: it doesn't count.
        return max(nightlySince, dreams.last { $0.date <= now }?.date ?? .distantPast) < last
    }

    /// What a dream came back with.
    struct Result {
        var new: [DreamIdea] = []
        var again: [UUID: [DreamMoment]] = [:]
        var counted: [UUID: DreamProof] = [:]
        var shown: [DreamMoment] = []
    }

    /// Takes in what a dream found. You may have accepted or dismissed ideas while it ran.
    mutating func take(_ result: Result, record: DreamRecord, until: Date) {
        let titles = Set(ideas.map { $0.title.lowercased() })
        ideas += result.new.filter { !titles.contains($0.title.lowercased()) }.map {
            var idea = $0
            idea.found = record.date
            return idea
        }
        if record.problem == nil {
            for index in ideas.indices where ideas[index].state == .accepted {
                guard let proof = result.counted[ideas[index].id], let from = ideas[index].accepted, from < record.date else { continue }
                let again = result.again[ideas[index].id] ?? []
                ideas[index].proof = proof
                ideas[index].proof.since += again.count
                // Only the latest are shown, and sent when you ask for better words.
                ideas[index].again = (ideas[index].again + again).suffix(20)
            }
            for moment in result.shown where moment.kind != .correction {
                if let old = seenBefore(moment) { seen[old] = nil }
                seen[Self.seenKey(moment)] = moment.times
            }
            lookedUntil = until
        }
        dreams = (dreams + [record]).suffix(100)
    }
}

/// Dream Mode: looks back over your sessions, and suggests what would make you and your agents
/// work better together. Reading the sessions uses no model; one request with no tools turns
/// what was found into ideas; an idea changes nothing until you accept it; and later dreams
/// count whether it helped.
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

    /// What a thinker is asked: once, with no tools.
    struct Question {
        var instructions: String
        var schema: String
        var body: String

        /// For a model that has no other way to be told the shape of its answer.
        var spelledOut: String { instructions + "\n\nAnswer with only a JSON object of this schema:\n\(schema)" }
    }

    typealias Think = (_ thinker: Thinker, _ question: Question, _ run: HeadlessAgent.Run) async -> Thought

    @Published private(set) var projects: [DreamProject] = []
    /// The project that's dreaming, and what it's doing.
    @Published private(set) var dreaming: (root: String, step: String)?
    @Published private(set) var problem: String?
    /// How you worked lately, by project. Made without a model.
    @Published private(set) var reports: [String: DreamReport] = [:]
    /// The project whose report is being read.
    @Published private(set) var looking: String?
    /// The idea that's being given better words.
    @Published private(set) var rewriting: UUID?
    @AppStorage("DreamMode.thinker") private var thinkerName = Thinker.sonnet.rawValue

    var thinker: Thinker {
        get { Thinker(rawValue: thinkerName) ?? .sonnet }
        set {
            thinkerName = newValue.rawValue
            objectWillChange.send()
        }
    }

    private let store: URL
    private let library: DreamLibrary
    private let think: Think
    private var run: HeadlessAgent.Run?
    private var look: HeadlessAgent.Run?
    private var rewrite: HeadlessAgent.Run?
    /// The work behind `run` and `rewrite`. Cancelled with them: a model on this Mac would
    /// otherwise go on thinking for nobody.
    private var dreamWork: Task<Void, Never>?
    private var rewriteWork: Task<Void, Never>?
    private var lookedAt: [String: Date] = [:]
    /// The ideas whose words are being written or taken back, so a second click does nothing.
    private var saving: Set<UUID> = []
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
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
        library = DreamLibrary(file: store.appendingPathComponent("sessions/v2.json"), roots: roots)
        self.think = think
    }

    /// Reads what's kept and, when a project dreams at night, watches the clock.
    func start() {
        if observers.isEmpty {
            let center = NotificationCenter.default
            // Switched on again, the nights go on without the page being opened first.
            observers = [center.addObserver(forName: TellurionSettings.featuresDidChange, object: nil, queue: .main) { [weak self] _ in self?.start() }]
        }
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

    /// A program that's thinking doesn't go on without anybody to answer. Nothing is noted, so
    /// a night's dream is had after the next start.
    func quitting() {
        [run, look, rewrite].forEach { $0?.stop() }
        [dreamWork, rewriteWork].forEach { $0?.cancel() }
        // What still comes back is for nobody, so it isn't written down either.
        (run, look, rewrite) = (nil, nil, nil)
    }

    func turnedOff() {
        stop()
        timer?.invalidate()
        timer = nil
        loaded = false
        projects = []
        stopLooking()
        rewrite?.stop()
        rewriteWork?.cancel()
        (rewrite, rewriteWork, rewriting) = (nil, nil, nil)
        (reports, lookedAt) = ([:], [:])
        let library = library
        // What was gathered about your sessions goes with it. Your ideas stay.
        DispatchQueue.global(qos: .utility).async { library.forget() }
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

    // MARK: Looking

    /// Reads how you worked lately: the page's numbers and habits. No model is asked. What was
    /// read a few minutes ago still stands.
    func look(_ root: String, now: Date = Date()) {
        guard looking == nil, abs(now.timeIntervalSince(lookedAt[root] ?? .distantPast)) > 600 else { return }
        looking = root
        let run = HeadlessAgent.Run(), library = library
        look = run
        Task.detached(priority: .utility) {
            let report = await Self.offMain { () -> DreamReport? in
                let all = library.sessions(now: now) { run.isStopped }
                return run.isStopped ? nil : DreamReport.make(all, root: root, now: now)
            }
            await MainActor.run {
                guard let report, self.look === run else { return }
                (self.look, self.looking) = (nil, nil)
                self.lookedAt[root] = now
                self.reports[root] = report
            }
        }
    }

    /// Nobody is looking at the page any more. What was read already is kept.
    func stopLooking() {
        look?.stop()
        (look, looking) = (nil, nil)
    }

    // MARK: Dreaming

    /// Ends the dream at once, also while a read is stuck: what comes back late is dropped.
    func stop() { giveUp("Stopped.") }

    private func giveUp(_ why: String) {
        guard let run, let dreaming else { return }
        run.stop()
        dreamWork?.cancel()
        finish(run, dreaming.root, DreamRecord(problem: why), .init(), nil, until: Date())
    }

    private func finish(_ run: HeadlessAgent.Run, _ root: String, _ record: DreamRecord, _ result: DreamProject.Result, _ report: DreamReport?, until: Date) {
        guard self.run === run else { return }
        change(root) { $0.take(result, record: record, until: until) }
        if let report {
            reports[root] = report
            lookedAt[root] = until
        }
        dreaming = nil
        (self.run, dreamWork) = (nil, nil)
        problem = record.problem
    }

    /// Looks back over the project's sessions since the last dream.
    func dream(_ root: String) {
        guard dreaming == nil else { return }
        problem = nil
        dreaming = (root, Self.reading)
        let run = HeadlessAgent.Run()
        self.run = run
        let thinker = thinker, think = think, library = library, begun = Date()
        let project = project(root) ?? DreamProject(root: root)
        // macOS holds a read until you've answered whether Tellurion may see a folder.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.readLimit) { [weak self, weak run] in
            guard let self, let run, self.run === run, self.dreaming?.step == Self.reading else { return }
            self.giveUp("Reading the sessions took too long. If macOS asked whether Tellurion may use a folder, answer that and dream again.")
        }
        dreamWork = Task.detached(priority: .utility) {
            var record = DreamRecord(date: begun)
            let found = await Self.offMain { () -> Gathered? in
                let all = library.sessions(now: begun) { run.isStopped }
                return run.isStopped ? nil : Self.gather(all, for: project, now: begun)
            }
            // Stopped: that was written down when it was.
            guard let found else { return }
            record.sessions = found.sessions
            record.moments = found.moments.count
            var result = DreamProject.Result(counted: found.counted, shown: found.moments)
            if run.isStopped {
                record.problem = "Stopped."
            } else if !found.moments.isEmpty {
                let count = found.moments.count
                await MainActor.run {
                    if self.run === run { self.dreaming = (root, "Thinking about \(count) moment\(count == 1 ? "" : "s")") }
                }
                record.thinker = thinker.title
                let everywhere = root == DreamScope.everywhere
                let question = Question(instructions: DreamAnswer.instructions + (everywhere ? DreamAnswer.everywhere : ""), schema: DreamAnswer.schema,
                                        body: DreamAnswer.prompt(found.moments, known: found.known, ideas: project.ideas, projects: everywhere))
                let thought = await think(thinker, question, run)
                record.dollars = thought.dollars
                if run.isStopped {
                    record.problem = "Stopped."
                } else if let json = thought.json, let read = DreamAnswer.read(json, moments: found.moments, ideas: project.ideas, everywhere: everywhere) {
                    result.again = read.again
                    result.new = read.new.map { found.withProof($0) }
                } else {
                    record.problem = Self.short(thought.problem) ?? "\(thinker.title)'s answer couldn't be read."
                }
            }
            record.ideas = result.new.count
            let done = record, came = result
            await MainActor.run { self.finish(run, root, done, came, found.report, until: begun) }
        }
    }

    /// What a dream has to go on, read off the main thread.
    private struct Gathered {
        var works: [DreamWork]
        var sessions: Int
        var moments: [DreamMoment]
        var known: [String]
        var counted: [UUID: DreamProof]
        var report: DreamReport

        /// With how often its problem came up in the four weeks before it.
        func withProof(_ idea: DreamIdea) -> DreamIdea {
            var idea = idea
            idea.proof.before = idea.moments.reduce(0) { $0 + (DreamMoments.isCountable($1.kind) ? max($1.times, DreamMoments.count($1, in: works, after: .distantPast)) : 1) }
            idea.proof.beforeSessions = DreamMoments.sessions(works, after: .distantPast)
            return idea
        }
    }

    private static func gather(_ all: [DreamWork], for project: DreamProject, now: Date) -> Gathered {
        let works = DreamScope.sessions(all, in: project.root)
        let since = project.since(now)
        let found = DreamMoments.find(works, since: since, now: now)
        let moments = DreamMoments.numbered(project.fresh(found))
        return Gathered(works: works, sessions: DreamMoments.sessions(works, after: since, until: now), moments: moments,
                        known: moments.isEmpty ? [] : DreamAnswer.told(known(project.root)), counted: project.recount(works, until: now),
                        report: DreamReport.make(all, root: project.root, now: now, found: found))
    }

    private static func known(_ root: String) -> [String] {
        guard root == DreamScope.everywhere else { return known(ProjectMemory.load(folder: root).notes) }
        return rules((try? String(contentsOfFile: DreamChange.target(.rule, name: "", root: root, memory: ""), encoding: .utf8)) ?? "")
    }

    private static func rules(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
    }

    /// What the project's agents are told already, a line each.
    static func known(_ notes: [ProjectMemory.Note]) -> [String] {
        notes.flatMap { note -> [String] in
            guard note.source == .instructions else { return ["\(note.title): \(note.summary)"] }
            return rules(note.body)
        }
    }

    private static func offMain<Value>(_ work: @escaping () -> Value) async -> Value {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .utility).async { done.resume(returning: work()) } }
    }

    /// A program's own words on what went wrong: a line, however much it said.
    private static func short(_ problem: String?) -> String? { problem.map { DreamAnswer.line($0, 300) }.flatMap { $0.isEmpty ? nil : $0 } }

    /// One request, with no tools: it can only answer.
    static func ask(_ thinker: Thinker, _ question: Question, _ run: HeadlessAgent.Run) async -> Thought {
        if thinker == .mac { return await askHere(question) }
        return await offMain {
            let engine: HeadlessAgent.Engine = thinker == .codex ? .codex : .claude
            guard let tool = ToolPath.find(engine.rawValue) else { return Thought(problem: "\(engine.title) isn't installed.") }
            let instructions = engine == .codex ? question.spelledOut : question.instructions
            var arguments = HeadlessAgent.arguments(engine, instructions: instructions, schema: question.schema, session: nil,
                                                    model: engine == .codex ? nil : thinker.rawValue)
            if engine == .claude { arguments += ["--max-budget-usd", String(most)] }
            let input = HeadlessAgent.prompt(engine, instructions: instructions, session: nil, body: question.body)
            let result = HeadlessAgent.run(run, tool: tool, arguments: arguments, input: Data(input.utf8), limit: 300)
            let parsed = HeadlessAgent.parse(result, engine: engine)
            return Thought(json: parsed.json, dollars: parsed.usage?.dollars, problem: run.timedOut ? "\(engine.title) took too long." : parsed.error)
        }
    }

    /// A model in Ollama or LM Studio. When none can, that's said: it never goes to a paid one.
    static func askHere(_ question: Question, client: SmallJobClient = .live) async -> Thought {
        let instructions = question.spelledOut, prompt = question.body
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

    /// Saves an idea's text, as you left it, where agents will read it. One that's yours to
    /// act on is only noted, so later dreams can tell whether it helped.
    /// False when there's nothing to save: it was accepted already, or is being saved now.
    @discardableResult
    func accept(_ idea: DreamIdea, text: String, in root: String) -> Bool {
        guard kept(idea, in: root).map({ $0.state != .accepted }) == true, !saving.contains(idea.id) else { return false }
        problem = nil
        var edited = idea
        edited.text = text
        save(edited, in: root, undoing: nil)
        return true
    }

    /// Puts the better words in the old ones' place, and counts from here.
    func acceptRewrite(_ idea: DreamIdea, text: String, in root: String) {
        guard var edited = kept(idea, in: root), edited.state == .accepted, edited.rewrite != nil, !saving.contains(idea.id) else { return }
        problem = nil
        let old = edited.applied
        edited.text = text
        save(edited, in: root, undoing: old)
    }

    /// The idea as it is now: a view may still show how it was.
    private func kept(_ idea: DreamIdea, in root: String) -> DreamIdea? { project(root)?.ideas.first { $0.id == idea.id } }

    private func save(_ idea: DreamIdea, in root: String, undoing old: DreamChange?) {
        saving.insert(idea.id)
        Task { @MainActor in
            defer { self.saving.remove(idea.id) }
            let result = await Self.offMain { () -> Result<DreamChange?, Error> in
                Result {
                    let memory = idea.kind == .memory ? ProjectMemory.load(folder: root).claudeFolder : ""
                    guard let old else { return try DreamChange.apply(idea, root: root, memory: memory) }
                    try old.undo()
                    do {
                        return try DreamChange.apply(idea, root: root, memory: memory)
                    } catch {
                        // The old words were fine to have: back where they were.
                        try? old.redo()
                        throw error
                    }
                }
            }
            switch result {
            case .success(let applied):
                guard self.kept(idea, in: root) != nil else {
                    // Turned off meanwhile. A change nobody remembers couldn't be taken back.
                    return await Self.offMain {
                        guard (try? applied?.undo()) != nil else { return }
                        try? old?.redo()
                    }
                }
                self.set(idea.id, in: root) {
                    // Rewritten, the time under the old words is what the new ones are held against.
                    if old != nil, $0.proof.sinceSessions >= DreamProof.enough { ($0.proof.before, $0.proof.beforeSessions) = ($0.proof.since, $0.proof.sinceSessions) }
                    $0.text = idea.text
                    $0.applied = applied
                    $0.state = .accepted
                    $0.accepted = Date()
                    $0.proof = DreamProof(before: $0.proof.before, beforeSessions: $0.proof.beforeSessions)
                    $0.again = []
                    $0.rewrite = nil
                }
            case .failure(let error): self.problem = error.localizedDescription
            }
        }
    }

    /// Asks once for better words for an idea that didn't help. They wait for you.
    func askForRewrite(_ idea: DreamIdea, in root: String) {
        guard rewriting == nil, idea.state == .accepted, idea.kind.isSaved else { return }
        problem = nil
        rewriting = idea.id
        let run = HeadlessAgent.Run(), thinker = thinker, think = think
        rewrite = run
        let question = Question(instructions: DreamAnswer.rewriting, schema: DreamAnswer.rewritingSchema, body: DreamAnswer.rewritingPrompt(idea))
        rewriteWork = Task { @MainActor in
            let thought = await think(thinker, question, run)
            guard self.rewrite === run else { return }
            (self.rewrite, self.rewriteWork, self.rewriting) = (nil, nil, nil)
            if let text = thought.json.flatMap({ DreamAnswer.rewritten($0, for: idea) }) {
                self.set(idea.id, in: root) { $0.rewrite = text }
            } else {
                self.problem = Self.short(thought.problem) ?? "\(thinker.title) had no better words for it."
            }
        }
    }

    func dropRewrite(_ idea: DreamIdea, in root: String) { set(idea.id, in: root) { $0.rewrite = nil } }

    func dismiss(_ idea: DreamIdea, in root: String) { set(idea.id, in: root) { $0.state = .dismissed } }

    /// Takes back what accepting it wrote; the idea waits for you again.
    func undo(_ idea: DreamIdea, in root: String) {
        guard let idea = kept(idea, in: root), idea.state == .accepted, !saving.contains(idea.id) else { return }
        problem = nil
        do {
            try idea.applied?.undo()
            set(idea.id, in: root) {
                $0.applied = nil
                $0.accepted = nil
                $0.rewrite = nil
                $0.state = .new
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    func bringBack(_ idea: DreamIdea, in root: String) { set(idea.id, in: root) { $0.state = .new } }

    private func set(_ id: UUID, in root: String, _ edit: (inout DreamIdea) -> Void) {
        // One that isn't there makes no project of its own: that would hide the one on disk.
        guard project(root)?.ideas.contains(where: { $0.id == id }) == true else { return }
        change(root) { project in
            if let index = project.ideas.firstIndex(where: { $0.id == id }) { edit(&project.ideas[index]) }
        }
    }
}
#endif
