#if os(macOS)
import AppKit
import Combine

/// An orchestrator's brain: your Claude Code (or Codex) run headless, like the board's agent.
/// Each turn it gets your command and the wired agents (status, role, last answer) and
/// answers with what to send whom, and which agents to start. After a command it keeps
/// going by itself: when wired agents finish, it reads their answers and hands out the next
/// steps, until it says the goal is done, reaches its turn limit, or you stop it. It never
/// answers permission prompts; those stay with you.
final class OrchestratorBrain: ObservableObject {
    typealias Engine = HeadlessAgent.Engine

    struct Entry: Identifiable, Equatable {
        enum Kind { case user, thought, say, action, event, error }
        let id = UUID()
        let kind: Kind
        let text: String
        /// Pictures that went with it.
        var images = 0
        var at = Date()
        /// The turn it came on; 0 before the first.
        var turn = 0

        static func == (a: Entry, b: Entry) -> Bool { a.id == b.id }
    }

    /// What happened to a wired agent since the last turn.
    struct Update {
        let tile: UUID
        let name: String
        let activity: VerticalTabAgentActivity
        let detail: String?
        let answer: String?
        /// One line about its project's check, if that failed for the turn it finished.
        var failedCheck: String?
        /// The check failed after the turn was reported: this is only about the check.
        var lateCheck = false
    }

    /// Why it stopped following up: you or a limit stopped it, or the work is done.
    /// `interrupted`: the app stopped under it, so it never got to say how it ended.
    enum Ending { case stopped, done, interrupted }

    @Published private(set) var log: [Entry] = []
    @Published private(set) var busy = false {
        didSet { if !busy, live != nil { live = nil } }
    }
    /// The turn being thought through, while there is one: what it's doing and its reasoning so far.
    @Published private(set) var live: OrchestratorLiveTurn?
    /// Following up on its own after a command.
    @Published private(set) var running = false
    @Published private(set) var turn = 0
    /// How its last command ended; nil while it runs, and before the first one.
    @Published private(set) var ending: Ending? {
        didSet {
            // How a run ended goes in its file the moment it's known.
            guard !restoring, let ending, ending != oldValue, ending != .interrupted else { return }
            journal?.end(ending == .done ? .done : .stopped)
            record?.ending = ending == .done ? .done : .stopped
            record?.ended = Date()
            // What the agents used since the last turn began is that turn's.
            meterAgents(for: turn)
        }
    }
    /// The command being worked on, as it's kept on disk: its log, and each turn's time and cost.
    @Published private(set) var record: OrchestratorRun?
    /// The lead agent's plan, waiting for you to look it over; nil when none is.
    @Published private(set) var proposed: [OrchestratorPlan.Step]?
    /// The plan you approved for this run. Every turn carries it.
    @Published private(set) var plan: [OrchestratorPlan.Step]?
    @Published private(set) var engines: [Engine]?
    /// The agent CLIs on this Mac, for starting new agents.
    @Published private(set) var installed: [BoardAgent] = []
    /// The models Codex lists for your account, for choosing the one it thinks with.
    @Published private(set) var codexModels: [OrchestratorModels.Choice] = []
    @Published var engine: Engine? {
        didSet {
            guard oldValue != engine else { return }
            if remembersEngine, let engine { UserDefaults.standard.set(engine.rawValue, forKey: BoardAssistant.engineKey) }
            session = nil
        }
    }

    weak var host: OrchestratorHost?
    let id: UUID
    /// Whether choosing an engine also makes it the one new orchestrators start with.
    var remembersEngine = true
    /// The engine to start with, where the host keeps its own choice.
    var preferredEngine: Engine?
    private var session: String?
    /// The model the session began on.
    private var sessionModel: String?
    private var run: HeadlessAgent.Run?
    /// The run's file; nil until a command is given.
    private var journal: OrchestratorJournal?
    /// Reads what the wired agents use, turn by turn; nil until a run begins or is carried on.
    private var meter: OrchestratorMeter?
    /// Where runs are kept (tests point it somewhere of their own).
    var journalFolder = OrchestratorJournal.folder
    /// Putting back a run from disk: what's set then isn't news to write down again.
    private var restoring = false
    /// The lead agent's session from a run that was put back, and the engine it's with.
    /// Kept apart from `session`, which choosing an engine clears.
    private var kept: (engine: String?, session: String)?
    /// The next turn only plans: nothing is done before you've seen what it means to do.
    private var planning = false
    /// The next turn carries on a run that was cut short, and says so.
    private var resuming = false
    /// Whether this resume already fell back to a new conversation.
    private var restarted = false
    /// The last turn's prompt (tests).
    private(set) var lastBody: String?
    /// The command it's working on.
    private var goal: String?
    /// Updates that came while it was thinking: the next turn carries them.
    private var waiting: [Update] = []
    /// Checks for agents that haven't taken their message (see `watch`).
    private var watchdog: DispatchWorkItem?
    /// Agents already pointed out as stuck, so each is mentioned once.
    private var flagged: Set<UUID> = []
    /// Counts turns started, so a lookup that finishes after a stop is dropped.
    private var pass = 0
    /// Wired panes found running an agent that hasn't reported a status (see BoardPause.agents).
    private(set) var detected: Set<UUID> = []
    /// Pictures pasted with the command, for its first turn.
    private var pictures: [ImageAttachment] = []
    /// Spawns turned away since the last turn, as the next one is told.
    /// The most actions carried out from one reply.
    static let mostActions = 24
    private var refused: [String] = []
    /// Whether the turn before this one was taken only to say what was turned away.
    private var retold = false
    /// Tests: replies to use instead of running the engine, in order.
    var canned: [OrchestratorReply] = []

    init(host: OrchestratorHost, id: UUID) {
        self.host = host
        self.id = id
    }

    var limit: Int { host?.orchestrator(id)?.turns ?? BoardTeams.turns }

    /// Whether a command starts with a plan for you to approve. Only where there's somewhere
    /// to show one: a board's card has no place for it.
    private var reviewsPlan: Bool {
        host?.orchestratorPlace == .tabs && host?.orchestrator(id)?.controls?.reviewsPlan == true
    }

    func lookUp() {
        guard engines == nil else { return }
        OrchestratorModels.lookUp { [weak self] in self?.codexModels = $0 }
        // The model menu gains Mythos once this Mac's Claude Code is seen to have it.
        OrchestratorModels.lookUpMythos { [weak self] in self?.objectWillChange.send() }
        HeadlessAgent.lookUp { [weak self] found, agents in
            guard let self else { return }
            self.installed = agents
            self.engines = found
            let saved = self.preferredEngine ?? UserDefaults.standard.string(forKey: BoardAssistant.engineKey).flatMap(Engine.init(rawValue:))
            self.engine = saved.flatMap { found.contains($0) ? $0 : nil } ?? found.first
        }
    }

    // MARK: Commands

    /// Your command: to the agents you @mentioned as it is, or to the brain. Pictures pasted
    /// with it go to the brain in its prompt; an @mentioned agent is told where they're saved.
    func command(_ raw: String, images: [ImageAttachment] = []) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host, !text.isEmpty else { return }
        let (mentioned, rest) = host.mentionedPanes(in: text, for: id)
        if !mentioned.isEmpty {
            guard let message = Self.mentionMessage(rest, files: ImageAttachment.save(images)) else {
                add(.error, "Say what to tell them, or paste a picture with the mention.")
                return
            }
            for pane in mentioned { host.deliver(message, toAgentIn: pane, label: "From you") }
            add(.user, text, images: images.count)
            add(.action, "Sent to " + ListFormatter.localizedString(byJoining: mentioned.map { host.paneLabel($0) }))
            return
        }
        stop(quietly: true)
        pictures = images
        begin(text)
        // Before its first line is written: your command is the new run's turn 0, whatever
        // turn the last run had reached.
        turn = 0
        add(.user, text, images: images.count)
        goal = text
        if host.orchestrator(id)?.goal != text { host.setGoal(text, for: id) }
        ending = nil
        running = true
        flagged = []
        refused = []
        retold = false
        plan = nil
        planning = reviewsPlan
        think(command: text, updates: [])
    }

    // MARK: Coming back

    /// Puts back a run read from disk: its log, where it had got to, and its lead agent's
    /// conversation. It comes back stopped; one that never said how it ended was cut short.
    func restore(_ run: OrchestratorRun) {
        guard !running, !busy, record == nil else { return }
        restoring = true
        defer { restoring = false }
        record = run
        journal = OrchestratorJournal(continuing: run.id, in: journalFolder)
        goal = run.header.goal
        turn = run.turn
        log = run.entries.suffix(80).compactMap { entry in
            Self.kind(named: entry.kind).map { Entry(kind: $0, text: entry.text, images: entry.images, at: entry.at, turn: entry.turn) }
        }
        kept = run.session.map { (run.header.engine, $0) }
        meter = nil
        plan = run.plan
        // A plan nobody had answered when the app stopped is still waiting.
        proposed = run.wasCutShort ? run.proposed : nil
        switch run.ending {
        case .done: ending = .done
        case .stopped: ending = .stopped
        case nil: ending = .interrupted
        }
    }

    /// A run that stopped short of done can be carried on: by you, a limit, or the app quitting.
    var canResume: Bool {
        !running && !busy && proposed == nil && goal != nil && record != nil && (ending == .interrupted || ending == .stopped)
    }

    /// Carries the run on from where it stopped. The lead agent picks its conversation up
    /// again and is told where every agent is now.
    func resume() {
        guard canResume else { return }
        guard turn < limit else {
            add(.event, "It has used its \(limit) turns. Raise the limit to carry on, or send a new command.")
            return
        }
        ending = nil
        running = true
        resuming = true
        restarted = false
        journal?.reopen()
        // A run put back from disk is measured from here on.
        if meter == nil { meter = OrchestratorMeter() }
        // Stopped before any plan was approved: it still starts with one.
        planning = reviewsPlan && plan == nil
        flagged = []
        add(.event, turn > 0 ? "Carrying on from turn \(turn)." : "Carrying on.")
        think(command: nil, updates: [])
    }

    /// A new command is a new run: its file starts here.
    private func begin(_ goal: String) {
        guard let host else { return }
        let engine = self.engine
        let header = OrchestratorRun.Header(id: UUID(), goal: BoardTeams.clip(goal, 4000), project: host.orchestratorProject(id),
                                            engine: engine?.rawValue,
                                            model: engine.flatMap { host.orchestrator(id)?.controls?.model(for: $0) }, started: Date())
        journal = OrchestratorJournal(header, in: journalFolder)
        record = OrchestratorRun(header: header)
        meter = OrchestratorMeter(since: header.started)
        kept = nil
        resuming = false
        host.orchestratorRun(header.id, for: id)
    }

    /// What an @mentioned agent gets: your words, the pictures' paths, or both; nil when there's
    /// neither, so nothing is sent without saying so.
    static func mentionMessage(_ rest: String, files: [URL]) -> String? {
        let paths = files.map { "Image: \($0.path)" }.joined(separator: "\n")
        switch (rest.isEmpty, files.isEmpty) {
        case (true, true): return nil
        case (false, true): return rest
        case (true, false): return (files.count == 1 ? "Have a look at this image." : "Have a look at these images.") + "\n\n" + paths
        case (false, false): return rest + "\n\n" + paths
        }
    }

    func stop(quietly: Bool = false) {
        run?.stop()
        run = nil
        pass += 1
        busy = false
        waiting = []
        watchdog?.cancel()
        watchdog = nil
        proposed = nil
        planning = false
        if running, !quietly {
            add(.event, "Stopped. Send a command to carry on.")
            ending = .stopped
        } else if running {
            // Replaced by a new command, or cleared: that run is over too.
            journal?.end(.stopped)
        }
        running = false
    }

    func clear() {
        stop(quietly: true)
        session = nil
        refused = []
        log = []
        turn = 0
        ending = nil
        journal = nil
        record = nil
        meter = nil
        plan = nil
        kept = nil
        resuming = false
        host?.orchestratorRun(nil, for: id)
    }

    /// Wired agents finished, asked something or need permission.
    func agentsChanged(_ updates: [Update]) {
        for update in updates { add(.event, Self.describe(update)) }
        guard running else { return }
        // While it thinks, and while its plan waits for you, what happens is kept for later.
        if busy || proposed != nil {
            waiting += updates
            return
        }
        followUp(updates)
    }

    /// The next turn, with what the agents did, unless something says to hold.
    private func followUp(_ updates: [Update]) {
        // Only finished turns and questions are worth a turn; a permission prompt waits for you.
        guard updates.contains(where: { $0.activity != .needsPermission }) else { return }
        guard turn < limit else {
            halt()
            add(.event, "Stopped after \(limit) turns. Send a command to carry on.")
            return
        }
        if let host, host.orchestrator(id) != nil, host.orchestratorAgents(id).contains(where: { host.isPaused($0.pane) }) {
            halt()
            add(.event, "Paused agents: waiting. Send a command to carry on.")
            return
        }
        think(command: nil, updates: updates)
    }

    /// Stops following up, as something stopped it (not because the work is done).
    private func halt() {
        running = false
        ending = .stopped
    }

    private static func describe(_ update: Update) -> String {
        if update.lateCheck { return "\(update.name)'s project check failed" }
        switch update.activity {
        case .needsPermission: return "\(update.name) is waiting for your permission"
        case .needsInput: return "\(update.name) asks something"
        case .failed: return "\(update.name) stopped with an error"
        default: return "\(update.name) finished"
        }
    }

    /// One update as the brain reads it: who, what happened, and its answer.
    static func line(for update: Update, handle: String?) -> String {
        if update.lateCheck {
            return "- \(handle ?? "?") \(update.name): the project check for the turn it finished earlier has now failed: "
                + "\(update.failedCheck ?? "no details")"
        }
        var line = "- \(handle ?? "?") \(update.name): \(describe(update).dropFirst(update.name.count + 1))"
        if let detail = update.detail, update.activity == .needsPermission { line += " (\(detail))" }
        if let check = update.failedCheck { line += "; its project check failed: \(check)" }
        if let answer = update.answer {
            line += ". Its answer:\n" + BoardTeams.clip(answer, 2500)
        } else if update.activity == .done || update.activity == .ready || update.activity == .needsInput {
            line += " (its answer couldn't be read; ask it if you need it)"
        }
        return line
    }

    // MARK: Thinking

    private func think(command: String?, updates: [Update]) {
        guard let host else { return }
        guard host.ensureTeam(id) != nil else {
            add(.error, host.orchestratorPlace == .board ? "This orchestrator card is gone from the board." : "This orchestrator was closed.")
            halt()
            return
        }
        let engine = self.engine, tool = engine.flatMap { ToolPath.find($0.rawValue) }
        guard canned.isEmpty == false || tool != nil else {
            add(.error, engines == nil ? "Still looking for Claude Code and Codex. Try again in a moment."
                : "The orchestrator needs Claude Code or Codex. Install one, then try again.")
            halt()
            return
        }
        turn += 1
        busy = true
        pass += 1
        let pass = self.pass
        // Agents started by hand haven't always said anything yet: look for them by process.
        let unknown = Set(host.orchestratorAgents(id).filter { host.agentInfo($0.pane) == nil }.map(\.pane))
        guard unknown.isEmpty else {
            host.detectAgents(in: unknown) { [weak self] found in
                guard self?.pass == pass else { return }
                self?.proceed(command: command, updates: updates, detected: found)
            }
            return
        }
        proceed(command: command, updates: updates, detected: [:])
    }

    private func proceed(command: String?, updates: [Update], detected: [UUID: String]) {
        guard let host, host.ensureTeam(id) != nil, busy else { return }
        self.detected = Set(detected.keys)
        // What the agents used since the last turn began was that turn's work. The first
        // reading of a run only notes where each session stands.
        meterAgents(for: max(turn - 1, 0))
        let engine = self.engine, tool = engine.flatMap { ToolPath.find($0.rawValue) }
        let context = host.orchestratorContext(id, agents: installed, detected: detected)
        let instructions = OrchestratorPrompt.instructions(for: host.orchestratorPlace)
        var body = "Turn \(turn) of at most \(limit).\n\nThe agents now:\n\(context.text)"
        if let goal { body += "\n\nThe user's command: \(goal)" }
        if let command, command != goal { body += "\n\nNew from the user: \(command)" }
        if !updates.isEmpty {
            body += "\n\nSince your last turn:\n" + updates.map { Self.line(for: $0, handle: context.handle($0.tile)) }.joined(separator: "\n")
        }
        if !refused.isEmpty {
            body += "\n\nNot done last turn:\n" + refused.map { "- " + $0 }.joined(separator: "\n")
            refused = []
        }
        if planning {
            body += "\n\n" + OrchestratorPlan.ask
        } else if let plan, !plan.isEmpty {
            body += "\n\n" + OrchestratorPlan.reminder(plan)
        }
        let resumed = resuming
        resuming = false
        if resumed {
            body += "\n\nYou were cut off before this was finished, and are carrying on now. The agents above are as they stand at this moment: "
                + "go on from there, and don't hand out again what is already done or under way."
        }
        lastBody = body
        let pictures = self.pictures
        self.pictures = []
        if !pictures.isEmpty { body += "\n\nThe user attached \(pictures.count) image\(pictures.count == 1 ? "" : "s") to this command." }
        DemoDirector.note("orchestrator turn \(turn): \(body.replacingOccurrences(of: "\n", with: " / "))")
        live = OrchestratorLiveTurn()
        if !canned.isEmpty {
            let reply = canned.removeFirst()
            let began = Date(), turn = self.turn
            if let thinking = reply.thinking { live = OrchestratorLiveTurn(phase: .writing, text: thinking, since: began) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.took(turn, since: began, usage: nil)
                self?.busy = false
                self?.live = nil
                self?.apply(reply, handles: context.handles)
            }
            return
        }
        guard let engine, let tool else {
            busy = false
            live = nil
            halt()
            add(.error, "Claude Code or Codex isn't available any more.")
            return
        }
        let model = host.orchestrator(id)?.controls?.model(for: engine)
        // Codex keeps a session on the model it began with: another model begins a new one.
        // Each turn carries the goal and where every agent is, so nothing it needs is lost.
        if engine == .codex, self.session != nil, model != sessionModel { self.session = nil }
        sessionModel = model
        // A run put back from disk: its conversation is picked up when the engine is the same.
        if self.session == nil, let kept, kept.engine == engine.rawValue { self.session = kept.session }
        kept = nil
        let session = self.session
        let prompt = HeadlessAgent.prompt(engine, instructions: instructions, session: session, body: body)
        let run = HeadlessAgent.Run()
        self.run = run
        let began = Date(), turn = self.turn
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Off the main thread: the files are written and the PNGs encoded here. Codex reads
            // the files; for Claude Code the pictures go in its prompt and switch it to a stream.
            let files = ImageAttachment.save(pictures)
            let arguments = HeadlessAgent.arguments(engine, instructions: instructions,
                                                    schema: OrchestratorPrompt.schema, session: session, images: files, model: model, live: true)
            let input = HeadlessAgent.input(engine, prompt: prompt, images: pictures.map(\.png))
            let reader = OrchestratorLiveReader(engine: engine) { live in
                DispatchQueue.main.async {
                    guard let self, self.run === run else { return }
                    self.live = OrchestratorLiveTurn(phase: live.phase, text: live.text, since: began)
                }
            }
            let result = HeadlessAgent.run(run, tool: tool, arguments: arguments, input: input, watch: reader.take)
            DispatchQueue.main.async {
                guard let self, self.run === run else { return }
                self.run = nil
                self.busy = false
                self.live = nil
                let parsed = HeadlessAgent.parse(result, engine: engine, model: model)
                if let session = parsed.session { self.session = session }
                self.took(turn, since: began, usage: parsed.usage)
                guard let reply = parsed.json.flatMap({ try? JSONDecoder().decode(OrchestratorReply.self, from: $0) }) else {
                    // Carrying on, and its old conversation can't be picked up (it's gone, or
                    // the CLI won't have it): once, start a new one. Every turn says where
                    // things stand, so nothing it needs is lost.
                    if resumed, session != nil, !self.restarted, self.running {
                        self.restarted = true
                        self.session = nil
                        self.turn = max(self.turn - 1, 0)
                        self.resuming = true
                        self.add(.event, "Its earlier conversation couldn't be picked up, so it starts a new one from where things stand.")
                        self.think(command: nil, updates: [])
                        return
                    }
                    self.add(.error, parsed.error ?? "No answer from \(engine.title).")
                    self.halt()
                    return
                }
                self.apply(reply, handles: context.handles)
            }
        }
    }

    /// Does what the reply says (tests feed replies here directly).
    func apply(_ reply: OrchestratorReply, handles: [String: UUID]) {
        guard let host else { return }
        let thinking = (reply.thinking ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !thinking.isEmpty { add(.thought, thinking) }
        let say = reply.say.trimmingCharacters(in: .whitespacesAndNewlines)
        if !say.isEmpty { add(.say, say) }
        if planning {
            planning = false
            let steps = OrchestratorPlan.steps(from: reply) { handle in handles[handle.uppercased()].map(host.paneLabel) }
            // Nothing in it is carried out until you've approved it, whatever it asked for.
            if !steps.isEmpty { return propose(steps) }
            // No plan came back. You asked to see one first, so what it asked for in its
            // place isn't carried out either.
            add(.error, "It was asked for a plan first and didn't give one, so nothing was done. Start it again, or turn off \"Review the plan first\".")
            return stop(quietly: true)
        }
        var dispatched = false
        // Its own step to undo: replies come between events, so nothing else would close it.
        let undo = host.orchestratorUndo
        let own = undo?.groupingLevel == 0
        if own { undo?.beginUndoGrouping() }
        // One reply does a turn's worth: a brain that answers with thousands of sends
        // doesn't get to queue them all.
        if reply.actions.count > Self.mostActions { add(.error, "It asked for \(reply.actions.count) things at once; the first \(Self.mostActions) are done") }
        for action in reply.actions.prefix(Self.mostActions) {
            // Something you don't let it start: said, told to its next turn, and not waited for.
            if let refusal = host.spawnRefusal(action, for: id) {
                add(.error, refusal)
                refused.append(refusal)
                continue
            }
            guard let outcome = host.carryOut(action, for: id, handles: handles, detected: detected) else { continue }
            // What couldn't be done hands out no work: said, told to its next turn, and not waited for.
            guard outcome.done else {
                add(.error, outcome.line)
                refused.append(outcome.line)
                continue
            }
            add(.action, outcome.line)
            if action.type != "wait" { dispatched = true }
        }
        let retelling = retold
        retold = false
        if own {
            undo?.endUndoGrouping()
            undo?.setActionName(host.orchestratorName(id))
        }
        if reply.done == true {
            if running { ending = .done }
            running = false
            return
        }
        watch()
        let pending = waiting
        waiting = []
        guard running, host.orchestrator(id) != nil else { return }
        // Nothing sent and nobody working: there's nothing to wait for. An agent stopped at a
        // permission prompt is still mid-turn: it carries on the moment you answer, so the
        // run waits for it (and says it's waiting on you) instead of calling itself done.
        let working = host.orchestratorAgents(id).contains { agent in
            let activity = host.agentInfo(agent.pane)?.activity
            return activity == .working || activity == .needsPermission
        }
        if !dispatched && !working && pending.isEmpty {
            // All it asked for was something it may not start: one more turn, so it hears that
            // and can do it another way. Only one: a brain that asks again is done.
            if !refused.isEmpty, !retelling, turn < limit {
                retold = true
                think(command: nil, updates: [])
                return
            }
            running = false
            ending = .done
            return
        }
        if !pending.isEmpty { followUp(pending) }
    }

    // MARK: The plan

    /// Holds the run until you've looked the plan over.
    private func propose(_ steps: [OrchestratorPlan.Step]) {
        proposed = steps
        journal?.add(OrchestratorPlan.Record(steps: steps, approved: false))
        record?.proposed = steps
        add(.event, "It has a plan of \(OrchestratorPlan.count(steps)). Look it over to start.")
    }

    /// Your go-ahead, with the steps as you left them: the run goes on with that plan.
    func approvePlan(_ edited: [OrchestratorPlan.Step]) {
        guard let proposed, !busy else { return }
        let steps = OrchestratorPlan.checked(edited)
        guard !steps.isEmpty else {
            add(.error, "A plan needs at least one step that says what to do.")
            return
        }
        guard turn < limit else {
            add(.event, "It has used its \(limit) turns. Raise the limit to carry on, or send a new command.")
            return
        }
        self.proposed = nil
        plan = steps
        journal?.add(OrchestratorPlan.Record(steps: steps, approved: true))
        record?.plan = steps
        record?.proposed = nil
        add(.event, OrchestratorPlan.same(steps, proposed) ? "Plan approved." : "Plan approved with your changes.")
        if !running {
            // It waited through a quit: the lead agent's conversation is picked up again.
            ending = nil
            running = true
            journal?.reopen()
            resuming = true
            restarted = false
            if meter == nil { meter = OrchestratorMeter() }
        }
        let pending = waiting
        waiting = []
        think(command: nil, updates: pending)
    }

    /// The plan isn't what you want: nothing is done, and the run stops there.
    func dismissPlan() {
        guard proposed != nil, !busy else { return }
        proposed = nil
        record?.proposed = nil
        waiting = []
        add(.event, "Plan set aside. Send a command to start again.")
        if running {
            running = false
            ending = .stopped
        } else if ending == .interrupted {
            // Put back from disk still waiting: now it has its answer.
            ending = .stopped
        }
    }

    /// While it waits on its agents: an agent whose message hasn't gone in after a while has
    /// something else on screen (a trust or sign-in prompt, a menu): say so, once.
    private func watch() {
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running, !self.busy, let host = self.host, host.orchestrator(self.id) != nil else { return }
            for agent in host.orchestratorAgents(self.id) where !self.flagged.contains(agent.pane) {
                guard let surface = agent.surface else { continue }
                let stuck = AgentInbox.shared.waiting(for: surface).contains { Date().timeIntervalSince($0.created) > 40 }
                guard stuck, AgentInbox.readiness(of: surface, anyAgent: true) != .working else { continue }
                self.flagged.insert(agent.pane)
                self.add(.error, "\(host.paneLabel(agent.pane)) hasn't taken its message: something is waiting in its "
                         + "terminal (a prompt or sign-in). Answer it there and the message goes in.")
            }
            self.watch()
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    /// One turn's thinking is over: how long it took and what it used go in the run.
    private func took(_ turn: Int, since began: Date, usage: HeadlessAgent.Usage?) {
        let done = OrchestratorRun.Turn(turn: turn, started: began, seconds: Date().timeIntervalSince(began), dollars: usage?.dollars,
                                        tokensIn: usage?.tokensIn ?? 0, tokensOut: usage?.tokensOut ?? 0, session: session)
        journal?.add(done)
        record?.turns.removeAll { $0.turn == turn }
        record?.turns.append(done)
    }

    /// Reads the wired agents' sessions and puts what they used since the last reading down
    /// for `turn`, in the run's file and in memory.
    private func meterAgents(for turn: Int) {
        guard let host, let meter, let run = record?.id else { return }
        let journal = journal
        meter.measure(host.meterSources(id)) { [weak self] used in
            // A new command in the meantime: that reading was the old run's.
            guard let self, self.record?.id == run else { return }
            for agent in used {
                let spend = OrchestratorRun.Spend(turn: turn, name: agent.name, tokens: agent.tokens, dollars: agent.dollars)
                journal?.add(spend)
                self.record?.add(spend)
            }
        }
    }

    /// A turn in progress to look at, without one running (the demo script).
    func showLive(_ text: String) {
        live = OrchestratorLiveTurn(phase: .writing, text: text)
    }

    func add(_ kind: Entry.Kind, _ text: String, images: Int = 0) {
        let entry = Entry(kind: kind, text: text, images: images, turn: turn)
        log.append(entry)
        if log.count > 80 { log.removeFirst(log.count - 80) }
        if journal != nil {
            let kept = OrchestratorRun.Entry(at: entry.at, turn: entry.turn, kind: Self.name(of: kind), text: BoardTeams.clip(text, 8000), images: images)
            journal?.add(kept)
            record?.entries.append(kept)
            // In memory a long run keeps its newest entries; the file has them all.
            if let count = record?.entries.count, count > OrchestratorJournal.mostEntries { record?.entries.removeFirst(count - OrchestratorJournal.mostEntries) }
        }
        DemoDirector.note("orchestrator[\(host?.orchestratorName(id) ?? "")] \(kind): \(text.replacingOccurrences(of: "\n", with: " / "))")
    }
}

extension OrchestratorBrain {
    /// An entry's kind as it's written in a run's file, and back.
    static func name(of kind: Entry.Kind) -> String {
        switch kind {
        case .user: return "user"
        case .thought: return "thought"
        case .say: return "say"
        case .action: return "action"
        case .event: return "event"
        case .error: return "error"
        }
    }

    static func kind(named name: String) -> Entry.Kind? {
        switch name {
        case "user": return .user
        case "thought": return .thought
        case "say": return .say
        case "action": return .action
        case "event": return .event
        case "error": return .error
        default: return nil
        }
    }
}

/// What the brain answers: a few words for you, what to do, and whether the goal is met.
struct OrchestratorReply: Codable {
    /// Its reasoning for the turn, written before the rest and shown as it comes.
    var thinking: String?
    var say: String
    var actions: [OrchestratorAction]
    var done: Bool?
    /// Its plan, on a turn that was asked for one.
    var plan: [OrchestratorPlanItem]?
}

struct OrchestratorAction: Codable, Equatable {
    var type: String
    var agent: String?
    var text: String?
    var role: String?
    var task: String?
    var folder: String?
}

enum OrchestratorPrompt {
    /// The board's instructions.
    static let instructions = instructions(for: .board)

    /// What the brain is told about its job. Only where it lives differs: a board's canvas of
    /// terminals, or a classic window's tabs.
    static func instructions(for place: OrchestratorPlace) -> String {
        let opening = place == .board
            ? "You are an orchestrator on the user's Tellurion board, a canvas of terminals in a macOS app."
            : "You are an orchestrator in the user's Tellurion terminal: several tabs, each with a coding agent, in a macOS app."
        let hands = place == .board ? "the board" : "Tellurion"
        return """
        \(opening) Several coding agents (Claude Code, Codex and others, each in its own terminal) are \
        wired to you. The user gives you a command; you split it into tasks, hand them to the \
        agents, read what they answer when they finish, and hand out the next steps until the \
        command is done. You can't run commands or read files yourself; you act only through \
        the actions below, and \(hands) carries them out.

        Each message lists the wired agents with handles (A1, A2…), their role, status, folder \
        and their last answer. Use only handles from the latest message. Agents can't see each \
        other or this conversation, so give each one everything it needs: what to do, where, \
        and what to report back. Keep agents busy in parallel when the work allows it; don't \
        give two agents the same files at once. A "terminal" with no agent running can't take \
        messages: start an agent in it, or spawn one.

        Reply with JSON only: {"thinking": "...", "say": "...", "actions": [...], "done": false}. \
        Write "thinking" first, before anything else: two to five short sentences of your \
        reasoning this turn (where things stand, what you weighed, why each agent gets what it \
        gets). The user reads it while you work. "say" is one or \
        two short, plain sentences for the user: what you just did or found. Set "done" to true \
        only when the user's command is complete (or can't be done), and say so in "say".

        Actions:
        - send {agent, text}: give one agent work, or answer its question. agent is a handle or \
        a role.
        - broadcast {text}: the same message to every wired agent.
        - spawn {agent, role, task?, folder?}: start a new agent (claude, codex, or another \
        installed one listed; "shell" for a plain terminal), wired to you. task is its first \
        message. Start agents only when the wired ones aren't enough (at most 24 in all).
        - wait {}: nothing to do until agents finish.

        When an agent is waiting for the user's permission, tell the user in "say"; you can't \
        approve it. When nothing is wired and the command needs agents, spawn them.

        Only when a message asks for a plan, add "plan": [{"agent": ..., "task": ...}] and \
        leave "actions" empty. When a message carries a plan the user approved, work to it.
        """
    }

    /// What an agent the orchestrator starts is told first.
    static func memberIntro(role: String?, orchestrator: String, place: OrchestratorPlace) -> String {
        "You're " + (role.map { "the \($0)" } ?? "an agent") + " working for \(orchestrator), which coordinates several coding "
            + "agents " + (place == .board ? "on the user's Tellurion board" : "in the user's Tellurion terminal")
            + ". It sees your final answer each turn, so end each turn with a short "
            + "summary of what you did and anything you need."
    }

    /// For Claude Code's structured output.
    static let schema: String = {
        let action: [String: Any] = [
            "type": "object",
            "properties": [
                "type": ["type": "string", "enum": ["send", "broadcast", "spawn", "wait"]],
                "agent": ["type": "string"], "text": ["type": "string"], "role": ["type": "string"],
                "task": ["type": "string"], "folder": ["type": "string"],
            ],
            "required": ["type"],
        ]
        let step: [String: Any] = ["type": "object", "properties": ["agent": ["type": "string"], "task": ["type": "string"]]]
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["thinking": ["type": "string"], "say": ["type": "string"], "actions": ["type": "array", "items": action],
                           "done": ["type": "boolean"], "plan": ["type": "array", "items": step]],
            "required": ["thinking", "say", "actions", "done"],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }()
}
#endif
