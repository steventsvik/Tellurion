#if os(macOS)
import AppKit
import Combine

/// The panes of classic windows (tabs and their splits): what a classic orchestrator wires.
enum ClassicPanes {
    static var all: [(controller: TerminalController, surface: Ghostty.SurfaceView)] {
        held ?? TerminalController.all.flatMap { controller in controller.surfaceTree.map { (controller, $0) } }
    }

    private static var held: [(controller: TerminalController, surface: Ghostty.SurfaceView)]?

    /// One look at every window for the whole of `work` (the list asks about each team in turn).
    /// Main thread; nothing in `work` may open or close a pane.
    static func once<T>(_ work: () -> T) -> T {
        guard held == nil else { return work() }
        held = all
        defer { held = nil }
        return work()
    }

    static func find(_ pane: UUID) -> (controller: TerminalController, surface: Ghostty.SurfaceView)? {
        all.first { $0.surface.id == pane }
    }

    /// A pane's name before two alike are told apart: its tab's name, its agent, or "Terminal".
    static func name(_ surface: Ghostty.SurfaceView, in controller: TerminalController?) -> String {
        TerminalWindows.title(of: surface, in: controller)
            ?? VerticalTabsAgents.shared.info(for: surface)?.kind.displayName ?? "Terminal"
    }
}

/// An orchestrator for one project in the classic layout: the panes wired to it (tabs and
/// splits, in any window), its goal, and the brain that hands them work. It shows in the
/// sidebar's Orchestrator section and in a window of its own.
final class ClassicOrchestrator: ObservableObject, Identifiable, OrchestratorHost {
    let id: UUID
    /// The project it's for: a git root, or a plain folder.
    let root: String
    /// Who is wired, their roles, the goal and the turn limit.
    @Published private(set) var team: OrchestratorTeam
    /// The manager as it stands, without reading anything: what the list and the checks look at.
    private(set) lazy var mind = OrchestratorBrain(host: self, id: id)
    /// The manager, for showing its conversation or asking something of it: its last run is read
    /// back first if that hasn't been done since the launch.
    var brain: OrchestratorBrain {
        wake()
        return mind
    }
    /// The run still to be read back.
    private var asleep: UUID?
    private var waking = false
    /// What the file said of that run, shown until it's read.
    private var kept: ClassicOrchestratorRecord.Last?
    private var noted: ClassicOrchestratorRecord.Last?
    /// The window it was started from: new agents open as tabs there.
    weak var origin: TerminalController?
    weak var owner: ClassicOrchestrators?
    /// Where the tabs it opened were started, until their shells say.
    private var launchFolders: [UUID: String] = [:]
    /// Agents you unwired by hand: they aren't wired again by themselves, after a relaunch either.
    var leftOut: Set<UUID> { Set(leftOutOrder) }
    /// The same, the latest last.
    private var leftOutOrder: [UUID] = []
    /// The engine chosen for this project, if one was.
    private var chosenEngine: HeadlessAgent.Engine?
    /// The run it's on, kept so the next launch can put it back.
    private var runID: UUID?
    /// What you call it (nil: named after its folder).
    @Published private(set) var name: String?
    /// The agents it had whose terminals didn't come back, until they're forgotten.
    @Published private(set) var missing: [ClassicOrchestratorRecord.Member] = []
    /// When you or it last said or did something here. Kept, so a team that's been quiet for a
    /// day is known as that after a relaunch too.
    private(set) var lastActive: Date

    init(root: String, record: ClassicOrchestratorRecord? = nil, owner: ClassicOrchestrators? = nil) {
        let id = UUID()
        self.id = id
        self.root = root
        self.owner = owner
        lastActive = record?.active.map(Date.init(timeIntervalSince1970:)) ?? Date()
        team = OrchestratorTeam(id: id, goal: record?.goal, turns: record?.turns, controls: record?.controls)
        // Its own engine, kept with the project; choosing one here doesn't change the default.
        chosenEngine = record?.engine.flatMap(HeadlessAgent.Engine.init(rawValue:))
        mind.remembersEngine = false
        mind.preferredEngine = chosenEngine
        runID = record?.run.flatMap(UUID.init(uuidString:))
        leftOutOrder = (record?.leftOut ?? []).compactMap(UUID.init(uuidString:))
        name = record?.name
        asleep = runID
        kept = record?.last.flatMap { $0.run == runID?.uuidString ? $0 : nil }
        noted = kept
        // A file from before there was a summary: the run says where it stood.
        if kept == nil { wake(later: true) }
    }

    /// Reads the run it was on last time back, if that's still to do: it comes back with its log
    /// and, if it was cut short, the offer to carry on. Until then the list shows what the file
    /// kept about it (`kept`), so a team nobody is looking at reads nothing. `later`: off the
    /// main thread, for a card that just came into view.
    func wake(later: Bool = false) {
        guard let run = asleep else { return }
        guard later else { return woke(run, OrchestratorJournal.load(run)) }
        guard !waking else { return }
        waking = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let read = OrchestratorJournal.load(run)
            DispatchQueue.main.async { self?.woke(run, read) }
        }
    }

    private func woke(_ id: UUID, _ run: OrchestratorRun?) {
        guard asleep == id else { return }
        asleep = nil
        waking = false
        guard runID == id else { return }
        // A run filed under another project isn't this one's, whatever the record says.
        guard let run, run.header.project == root else {
            runID = nil
            return
        }
        mind.restore(run)
    }

    /// Its last run hasn't been read back since the launch.
    var isAsleep: Bool { asleep != nil }

    /// Where its run stands, for the file.
    private var summary: ClassicOrchestratorRecord.Last? {
        if asleep != nil { return kept }
        guard let runID, mind.record?.id == runID else { return nil }
        let ending: String?
        switch mind.running ? nil : mind.ending {
        case .done: ending = "done"
        case .stopped: ending = "stopped"
        case .interrupted, nil: ending = nil
        }
        return .init(run: runID.uuidString, ending: ending, turn: mind.turn, plan: mind.proposed != nil ? true : nil, says: says)
    }

    /// The manager's last words, in a line.
    var says: String? {
        if asleep != nil { return kept?.says }
        return mind.log.last { $0.kind == .say }.map { OrchestratorTeams.clip($0.text.replacingOccurrences(of: "\n", with: " "), 200) }
    }

    /// The manager did something: the file is told when its run started, ended, went a turn on
    /// or got a plan, and not for every line it says.
    func noteRun() {
        guard asleep == nil else { return }
        let now = summary
        guard now?.run != noted?.run || now?.ending != noted?.ending || now?.turn != noted?.turn || now?.plan != noted?.plan else { return }
        noted = now
        changed()
    }

    func orchestratorRun(_ run: UUID?, for id: UUID) {
        guard run != runID else { return }
        asleep = nil
        runID = run
        if run != nil { lastActive = Date() }
        changed()
    }

    /// Something was asked of it or done with it just now.
    func touch() {
        lastActive = Date()
        changed()
    }

    var projectName: String { ProjectPath.title(root) }
    /// What the interface calls it.
    var displayName: String { name ?? ManagerName.standard(folder: root) }

    /// Cleared, it goes back to the plain name: a team with nothing else to it is kept by its name.
    func setName(_ text: String?) {
        let next = ManagerName.clean(text) ?? ManagerName.standard(folder: root)
        guard next != name else { return }
        name = next
        changed()
    }

    // MARK: Agents without a terminal

    func keepMissing(_ members: [ClassicOrchestratorRecord.Member]) {
        let known = Set(missing.map(\.pane)).union(team.members.map(\.tile.uuidString))
        let fresh = members.filter { !known.contains($0.pane) }
        guard !fresh.isEmpty else { return }
        missing += TeamsTidy.kept(fresh, open: [], now: Date())
        changed()
    }

    /// Forgets the ones whose terminal has been gone for `TeamsTidy.forgetAfter`.
    func tidyMissing(now: Date) {
        let kept = TeamsTidy.kept(missing, open: [], now: now)
        guard kept != missing else { return }
        missing = kept
        name = displayName
        changed()
    }

    func forget(_ panes: Set<UUID>) {
        let gone = Set(panes.map(\.uuidString))
        guard missing.contains(where: { gone.contains($0.pane) }) else { return }
        missing.removeAll { gone.contains($0.pane) }
        name = displayName
        changed()
    }

    // MARK: Wiring

    func isWired(_ pane: UUID) -> Bool { team.members.contains { $0.tile == pane } }

    func role(of pane: UUID) -> String? { team.members.first { $0.tile == pane }?.role }

    func wire(_ panes: [UUID], role: String? = nil) {
        let fresh = panes.filter { !isWired($0) }
        guard !fresh.isEmpty else { return }
        team.members += fresh.map { OrchestratorTeam.Member(tile: $0, role: role) }
        leftOutOrder.removeAll { fresh.contains($0) }
        missing.removeAll { member in fresh.contains { $0.uuidString == member.pane } }
        for pane in fresh { owner?.wiredPane(pane) }
        changed()
    }

    /// Puts its agents in the order given; any that aren't named follow, as they were.
    func arrange(_ order: [UUID]) {
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let next = team.members.enumerated().sorted { a, b in
            let (x, y) = (place[a.element.tile] ?? .max, place[b.element.tile] ?? .max)
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
        guard next != team.members else { return }
        team.members = next
        changed()
    }

    /// Your own choice, so the pane stays out until you wire it again.
    func unwire(_ pane: UUID) {
        guard isWired(pane) else { return }
        team.members.removeAll { $0.tile == pane }
        launchFolders[pane] = nil
        leftOutOrder.removeAll { $0 == pane }
        leftOutOrder.append(pane)
        changed()
    }

    func setRole(_ role: String?, for pane: UUID) {
        let role = role?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = team.members.firstIndex(where: { $0.tile == pane }) else { return }
        team.members[index].role = role?.isEmpty == false ? role : nil
        changed()
    }

    func setTurns(_ turns: Int) {
        team.turns = turns == OrchestratorTeams.turns ? nil : turns
        changed()
        owner?.choicesChanged(self)
    }

    /// Which of your CLIs its brain runs on, kept with the project.
    func setEngine(_ engine: HeadlessAgent.Engine) {
        chosenEngine = engine
        mind.preferredEngine = engine
        mind.engine = engine
        changed()
        owner?.choicesChanged(self)
    }

    /// The model its brain runs on and what it may start by itself, kept with the project.
    func setControls(_ change: (inout OrchestratorControls) -> Void) {
        var controls = team.controls ?? OrchestratorControls()
        change(&controls)
        team.controls = controls.isEmpty ? nil : controls
        changed()
        owner?.choicesChanged(self)
    }

    /// Closed panes come unwired. While windows are still coming back after a launch (not
    /// `settled`), a pane you took off that isn't here yet stays off.
    func prune(keeping open: Set<UUID>, settled: Bool = true) {
        guard team.members.contains(where: { !open.contains($0.tile) })
            || (settled && !leftOut.isSubset(of: open)) else { return }
        team.members.removeAll { !open.contains($0.tile) }
        launchFolders = launchFolders.filter { open.contains($0.key) }
        if settled { leftOutOrder.removeAll { !open.contains($0) } }
        changed()
    }

    /// What's kept between launches.
    var record: ClassicOrchestratorRecord {
        // Named, so that one whose terminal doesn't come back can still be told from the others.
        let open = team.members.isEmpty ? [] : ClassicPanes.all
        let members = team.members.map { member in
            let found = open.first { $0.surface.id == member.tile }
            return ClassicOrchestratorRecord.Member(pane: member.tile.uuidString, role: member.role,
                                                    name: found.map { ClassicPanes.name($0.surface, in: $0.controller) },
                                                    startedBy: owner?.starters[member.tile])
        } + missing
        return ClassicOrchestratorRecord(goal: team.goal, turns: team.turns, engine: chosenEngine?.rawValue,
                                         members: members.isEmpty ? nil : members, controls: team.controls, run: runID?.uuidString,
                                         leftOut: leftOutOrder.isEmpty ? nil : leftOutOrder.map(\.uuidString), name: name,
                                         active: lastActive.timeIntervalSince1970, last: summary)
    }

    private func changed() {
        owner?.changed(self)
    }

    // MARK: Names

    /// The wired panes that are still open, with the name each goes by here: "Claude Code 2"
    /// when another has the same one.
    func labels() -> [(pane: UUID, label: String)] {
        let open = ClassicPanes.all
        var seen: [String: Int] = [:]
        return team.members.compactMap { member in
            guard let found = open.first(where: { $0.surface.id == member.tile }) else { return nil }
            let base = ClassicPanes.name(found.surface, in: found.controller)
            let n = (seen[base] ?? 0) + 1
            seen[base] = n
            return (member.tile, n == 1 ? base : "\(base) \(n)")
        }
    }

    /// The names @mentioned in `text` (longest first, so "@Ada 2" isn't read as "@Ada"), and
    /// the text without them.
    static func mentions(in text: String, labels: [(pane: UUID, label: String)]) -> (panes: [UUID], rest: String) {
        var rest = text
        var panes: [UUID] = []
        for entry in labels.sorted(by: { $0.label.count > $1.label.count }) {
            let token = "@" + entry.label
            guard rest.range(of: token, options: .caseInsensitive) != nil else { continue }
            rest = rest.replacingOccurrences(of: token, with: "", options: .caseInsensitive)
            panes.append(entry.pane)
        }
        return (panes, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The wired panes you can message with @: only those with an agent, since what's typed
    /// into a plain shell would run as a command.
    func mentionable() -> [(pane: UUID, label: String)] {
        labels().filter { agentInfo($0.pane) != nil }
    }

    // MARK: The brain's host

    var orchestratorPlace: OrchestratorPlace { .tabs }
    /// A tab it opens is undone as any new tab is; there's no step of its own.
    var orchestratorUndo: UndoManager? { nil }

    func orchestrator(_ id: UUID) -> OrchestratorTeam? { id == self.id ? team : nil }

    /// What you set for this manager, with nil where it's on its usual one.
    struct Own {
        var name: String?, goal: String?, turns: Int?, controls: OrchestratorControls?
        var chosen: HeadlessAgent.Engine?
        var seat: OrchestratorBrain.Seat
    }

    var own: Own {
        Own(name: name, goal: team.goal, turns: team.turns, controls: team.controls, chosen: chosenEngine, seat: mind.seat)
    }

    /// Everything as it was, unset ones included. Not a choice of yours, so what a new manager
    /// starts with stays the same.
    func putBack(_ own: Own) {
        name = own.name
        (team.goal, team.turns, team.controls) = (own.goal, own.turns, own.controls)
        chosenEngine = own.chosen
        mind.preferredEngine = own.chosen
        mind.seat = own.seat
        changed()
    }

    func ensureTeam(_ id: UUID) -> OrchestratorTeam? {
        guard id == self.id, owner == nil || owner?.list.contains(where: { $0 === self }) == true else { return nil }
        return team
    }

    func setGoal(_ goal: String, for id: UUID) {
        guard id == self.id else { return }
        team.goal = goal
        touch()
    }

    /// For what agents read; the interface uses `displayName`.
    func orchestratorName(_ id: UUID) -> String { ManagerName.forAgents(name) }

    func orchestratorProject(_ id: UUID) -> String { root }

    func orchestratorAgents(_ id: UUID) -> [OrchestratorAgent] {
        guard id == self.id else { return [] }
        let open = ClassicPanes.all
        return team.members.compactMap { member in
            guard let surface = open.first(where: { $0.surface.id == member.tile })?.surface else { return nil }
            return OrchestratorAgent(pane: member.tile, surface: surface, role: member.role)
        }
    }

    func surface(of pane: UUID) -> Ghostty.SurfaceView? { ClassicPanes.find(pane)?.surface }

    func paneLabel(_ pane: UUID) -> String { labels().first { $0.pane == pane }?.label ?? "Terminal" }

    func paneFolder(_ pane: UUID) -> String? { surface(of: pane)?.pwd ?? launchFolders[pane] }

    /// Tabs are never paused.
    func isPaused(_ pane: UUID) -> Bool { false }

    func mentionedPanes(in text: String, for id: UUID) -> (panes: [UUID], rest: String) {
        Self.mentions(in: text, labels: mentionable())
    }

    /// A new tab in the window the orchestrator was started from, in the project's folder,
    /// named and wired, without taking you out of the tab you're in.
    func spawnWired(_ agent: AgentCLI?, role: String?, task: String?, folder: String?, for id: UUID) -> UUID? {
        guard id == self.id, TellurionSettings.isOn(.orchestrator),
              let parent = origin ?? TerminalWindows.front as? TerminalController ?? TerminalController.all.first,
              let parentWindow = parent.window else { return nil }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = folder ?? root
        var command = agent.map { $0.binary + "\n" }
        if let agent, let task, !task.isEmpty {
            let prompt = OrchestratorPrompt.memberIntro(role: role, orchestrator: orchestratorName(id), place: .tabs) + "\n\nYour task: " + task
            if agent.kind == .claude || agent.kind == .codex,
               // Unique: one reply can spawn several agents in the same second.
               let file = AgentTools.writePrompt(prompt, folder: "board-prompts",
                                                 name: "\(AgentTools.timestamp())-\(UUID().uuidString.prefix(6))-member.md") {
                command = AgentTools.agentCommand(agent.kind, promptFile: file)
            } else {
                command = agent.command(prompt: prompt)
            }
        }
        config.initialInput = command
        AgentTrust.prepare(folder: config.workingDirectory, agent: agent?.kind)
        // Agents get a short name, so you can tell their tabs apart.
        let name = agent == nil ? nil : AgentNames.next(taken: Set(TerminalController.all.compactMap(\.titleOverride)))
        // A new tab is always selected: note where you were, and go back there right after.
        let selected = parentWindow.tabGroup?.selectedWindow ?? parentWindow
        let key = NSApp.keyWindow
        guard let tab = TerminalController.newTab(parent.ghostty, from: parentWindow, withBaseConfig: config),
              let surface = tab.surfaceTree.root?.leftmostLeaf() else { return nil }
        if let name { tab.titleOverride = name }
        if let window = tab.window, window !== selected {
            if window.tabGroup === selected.tabGroup { selected.tabGroup?.selectedWindow = selected }
            if let key, key !== window { key.makeKeyAndOrderFront(nil) }
        }
        started(surface.id, role: role, folder: config.workingDirectory)
        DemoDirector.note("orchestrator tab \(name ?? "Terminal") in \(ProjectPath.displayName(config.workingDirectory ?? root))")
        return surface.id
    }

    /// An agent this team opened itself (its manager, you from its menu, or a saved team being
    /// opened) is on the team from the moment its tab exists, before the agent has said a word.
    /// Only the ones started outside it wait in Unassigned for you.
    func started(_ pane: UUID, role: String?, folder: String?) {
        if let folder { launchFolders[pane] = folder }
        lastActive = Date()
        wire([pane], role: role)
    }

    // MARK: Commands, updates and status

    /// Your command, once your CLIs have been found (the first one may come before that).
    func command(_ text: String) {
        Journal.record(.orchestrator, project: projectName, "You told \(displayName): \(text)")
        touch()
        guard brain.engines == nil else { return brain.command(text) }
        // Finding them can take a few seconds the first time: say so instead of sitting silent.
        brain.add(.event, "Looking for Claude Code and Codex on this Mac…")
        HeadlessAgent.lookUp { [weak self] _, _ in
            guard let self else { return }
            self.brain.lookUp()
            self.brain.command(text)
        }
    }

    /// Wired agents finished, asked something or need permission: the brain hears of it.
    func agentsChanged(_ events: [OrchestratorRelay.Event]) {
        let updates = orchestratorUpdates(id, events: events)
        guard !updates.isEmpty else { return }
        mind.agentsChanged(updates)
    }

    var status: OrchestratorStatus {
        let agents = orchestratorAgents(id)
        let activities = agents.map { ($0.pane, agentInfo($0.pane)?.activity) }
        let asking = activities.filter { $0.1 == .needsPermission }.map(\.0)
        let names = asking.isEmpty ? [] : labels().filter { asking.contains($0.pane) }.map(\.label)
        let working = activities.filter { $0.1 == .working }.count
        // Not read back yet: as the file had it. A run that wasn't ended was cut short.
        if asleep != nil, let kept {
            let ending: OrchestratorBrain.Ending = kept.ending == "done" ? .done : kept.ending == "stopped" ? .stopped : .interrupted
            return OrchestratorStatus(turn: kept.turn, limit: mind.limit, working: working, needPermission: names, ending: ending,
                                      wired: agents.count, reviewing: kept.plan == true && ending == .interrupted)
        }
        return OrchestratorStatus(running: mind.running, busy: mind.busy, turn: mind.turn, limit: mind.limit,
                                  working: working, needPermission: names,
                                  ending: mind.ending, wired: agents.count, reviewing: mind.proposed != nil)
    }
}

/// Every project's classic orchestrator: one per project root, made when you first open or
/// command one. Feeds each what its wired agents do, unwires panes that close, and keeps the
/// cheap parts (goal, roles, turn limit, engine) in a file between launches.
final class ClassicOrchestrators: ObservableObject {
    static let shared = ClassicOrchestrators(store: .standard, live: true, choices: .standard)

    @Published private(set) var list: [ClassicOrchestrator] = []
    /// Every pane wired to an orchestrator, for the mark on its sidebar card.
    @Published private(set) var wired: Set<UUID> = []

    /// Something about an orchestrator changed (its goal, its wires, what its brain is doing):
    /// the sidebar's section reads it again. A few times a second at most.
    private let pulse = PassthroughSubject<Void, Never>()
    private(set) lazy var pulses: AnyPublisher<Void, Never> = pulse
        .throttle(for: .milliseconds(250), scheduler: RunLoop.main, latest: true)
        .eraseToAnyPublisher()
    private var watching: [UUID: AnyCancellable] = [:]

    private let store: ClassicOrchestratorStore
    private var records: [String: ClassicOrchestratorRecord]
    /// Panes that were wired before the relaunch and may still come back with their windows.
    private var returning: [String: [ClassicOrchestratorRecord.Member]] = [:]
    private let relay = OrchestratorRelay()
    private var observers: [NSObjectProtocol] = []
    private var roots = BoundedCache<String, (root: String, found: Date)>(limit: 512)
    private var titles = BoundedCache<String, (title: String, manager: String, found: Date)>(limit: 512)
    private var started = false
    private let begun = Date()
    private let live: Bool
    /// Where the settings you chose last are kept, for projects that have none of their own.
    private let choices: UserDefaults?
    static let lastChoicesKey = "OrchestratorLastChoices"

    /// `live`: watches agents and windows (the shared one); tests make their own without.
    init(store: ClassicOrchestratorStore, live: Bool = false, choices: UserDefaults? = nil) {
        self.store = store
        self.live = live
        self.choices = choices
        records = store.load()
        for member in records.values.flatMap({ $0.members ?? [] }) {
            if let pane = UUID(uuidString: member.pane), let starter = member.startedBy { starters[pane] = starter }
        }
        guard live else { return }
        returning = records.compactMapValues(\.members)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: VerticalTabsAgents.didChange, object: nil, queue: .main) { [weak self] note in
            guard let surface = note.object as? Ghostty.SurfaceView else { return }
            self?.agentChanged(surface)
        })
        // A check can take longer than an agent's turn takes to be reported: its failure follows.
        observers.append(center.addObserver(forName: ProjectChecks.didChange, object: nil, queue: .main) { [weak self] note in
            guard let surface = note.object as? Ghostty.SurfaceView else { return }
            self?.checkChanged(surface)
        })
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
            // The window's panes are gone a moment after this.
            DispatchQueue.main.async { self?.prune() }
        })
    }

    /// Called once the first window is up: wires what came back with the windows.
    static func start() {
        TeamsConnection.connect()
        guard TellurionSettings.isOn(.orchestrator), !shared.started else { return }
        shared.started = true
        if !shared.returning.isEmpty { shared.restoreWires(attempt: 0) }
    }

    // MARK: Looking up

    /// What a folder is called and what its manager is called when you haven't named it. Both ask
    /// the disk, and the list asks for every team each time it reads, so they're kept for half a minute.
    func named(_ root: String) -> (title: String, manager: String) {
        if let cached = titles.peek(root), Date().timeIntervalSince(cached.found) < 30 { return (cached.title, cached.manager) }
        let found = (ProjectPath.title(root), ManagerName.standard(folder: root))
        titles[root] = (found.0, found.1, Date())
        return found
    }

    /// The project a folder is in: its git root, or the folder itself.
    func root(of folder: String) -> String {
        if let cached = roots.peek(folder), Date().timeIntervalSince(cached.found) < 15 { return cached.root }
        let root = LocalhostProject(folder: folder).root
        roots[folder] = (root, Date())
        return root
    }

    /// The project of the tab in front in a window; the home folder until its shell says
    /// where it is.
    func root(for controller: BaseTerminalController) -> String {
        root(of: (controller.focusedSurface ?? controller.surfaceTree.first)?.pwd ?? NSHomeDirectory())
    }

    func orchestrator(root: String) -> ClassicOrchestrator? { list.first { $0.root == root } }

    func orchestrator(wiring pane: UUID) -> ClassicOrchestrator? {
        wired.contains(pane) ? list.first { $0.isWired(pane) } : nil
    }

    func record(root: String) -> ClassicOrchestratorRecord? { records[root] }

    /// The project's orchestrator, made if it has none yet (with what was kept about it).
    /// It starts stopped, whatever it was doing before. A new one takes on the agents already in
    /// its folder, since that's what making it asks for, unless `adopting` says not to; a saved
    /// one has its own.
    @discardableResult
    func open(root: String, from origin: TerminalController? = nil, adopting: Bool = true) -> ClassicOrchestrator {
        if let existing = orchestrator(root: root) {
            // Its new tabs open in the window it was last reached from.
            if let origin { existing.origin = origin }
            return existing
        }
        let fresh = !has(root: root)
        let orchestrator = ClassicOrchestrator(root: root, record: Self.starting(records[root], last: lastChoices), owner: self)
        orchestrator.origin = origin
        list.append(orchestrator)
        if fresh, adopting { adopt(for: orchestrator) }
        // While windows are still coming back after a launch, its agents may yet.
        if returning[root] == nil, let members = records[root]?.members { bringBack(members, to: orchestrator) }
        // After the brain's change has landed, not while it's being made.
        watching[orchestrator.id] = orchestrator.mind.objectWillChange.sink { [weak self, weak orchestrator] _ in
            DispatchQueue.main.async {
                self?.pulse.send()
                orchestrator?.noteRun()
            }
        }
        // Finds your CLIs (off the main thread, once for the app).
        if live { orchestrator.mind.lookUp() }
        return orchestrator
    }

    // MARK: The settings you chose last

    /// What you last set on any project's orchestrator: its engine, turn limit and controls.
    /// Read through `checked`, as anything kept in a file any program can write is.
    var lastChoices: ClassicOrchestratorRecord? {
        guard let data = choices?.data(forKey: Self.lastChoicesKey),
              let record = try? JSONDecoder().decode(ClassicOrchestratorRecord.self, from: data) else { return nil }
        return record.checked
    }

    /// A setting was changed by hand: from now on that's what an orchestrator starts with,
    /// until you change one again.
    func choicesChanged(_ orchestrator: ClassicOrchestrator) {
        let record = orchestrator.record
        let kept = ClassicOrchestratorRecord(turns: record.turns, engine: record.engine, controls: record.controls)
        guard let data = try? JSONEncoder().encode(kept) else { return }
        choices?.set(data, forKey: Self.lastChoicesKey)
    }

    /// What a project's orchestrator starts with: its own settings, and for whatever it has
    /// none of, the ones you chose last.
    static func starting(_ own: ClassicOrchestratorRecord?, last: ClassicOrchestratorRecord?) -> ClassicOrchestratorRecord? {
        guard let last else { return own }
        var record = own ?? ClassicOrchestratorRecord()
        record.engine = record.engine ?? last.engine
        record.turns = record.turns ?? last.turns
        record.controls = record.controls ?? last.controls
        return record.isEmpty ? nil : record
    }

    // MARK: Changes

    /// Something to keep changed: the marks follow, and the file.
    func changed(_ orchestrator: ClassicOrchestrator) {
        // One you removed can still hear from its brain: it doesn't write itself back.
        guard list.contains(where: { $0 === orchestrator }) else { return }
        var record = orchestrator.record
        // Its agents whose windows aren't back yet after a launch are still its own.
        if let coming = returning[orchestrator.root] {
            let here = Set((record.members ?? []).map(\.pane))
            record.members = (record.members ?? []) + coming.filter { !here.contains($0.pane) }
        }
        records[orchestrator.root] = record.checked
        guard !changingMany else { return }
        let now = Set(list.flatMap { $0.team.members.map(\.tile) })
        if now != wired { wired = now }
        save()
        pulse.send()
    }

    /// A pane was just wired: its status from here on is what counts as news.
    func wiredPane(_ pane: UUID) {
        guard let surface = ClassicPanes.find(pane)?.surface else { return }
        relay.last[pane] = VerticalTabsAgents.shared.info(for: surface)?.activity
    }

    /// Makes a folder's team because you asked for one: it's kept from then on, whether or not it
    /// has anything to do yet, which its name sees to.
    @discardableResult
    func make(root: String, name: String? = nil, from tab: TerminalController?, adopting: Bool) -> ClassicOrchestrator {
        let fresh = !has(root: root)
        let made = open(root: root, from: tab, adopting: adopting)
        if fresh { made.setName(ManagerName.clean(name) ?? ManagerName.standard(folder: root)) }
        return made
    }

    /// The terminals, in the order they were first seen.
    var paneOrder: [UUID] = []
    /// Which agent started a session, for the sessions an agent started.
    private(set) var starters: [UUID: ClassicOrchestratorRecord.Starter] = [:]

    /// An agent started a session with the `tellurion` command. That's the team's own work, so it
    /// goes on the team its starter is on, at once. The starter is the terminal the request came
    /// from, which its token vouches for, so this is never a guess. With no team, or a full one,
    /// the session waits in Unassigned and says who started it.
    func agentStarted(_ pane: UUID, by starter: UUID, folder: String?) {
        guard pane != starter else { return }
        let found = ClassicPanes.find(starter)
        let name = orchestrator(wiring: starter)?.labels().first { $0.pane == starter }?.label
            ?? found.map { ClassicPanes.name($0.surface, in: $0.controller) } ?? "an agent"
        starters[pane] = ClassicOrchestratorRecord.Starter(pane: starter.uuidString, name: name).checked
        guard let team = orchestrator(wiring: starter), team.team.members.count < OrchestratorTeams.maxAgents else { return }
        team.started(pane, role: nil, folder: folder)
    }

    /// Several changes that are one: the marks and the file follow once, at the end, so an agent
    /// on its way from one team to another is never saved in both or in neither.
    private var changingMany = false
    private func changeMany(_ change: () -> Void) {
        guard !changingMany else { return change() }
        changingMany = true
        change()
        changingMany = false
        let now = Set(list.flatMap { $0.team.members.map(\.tile) })
        if now != wired { wired = now }
        save()
        pulse.send()
    }

    /// Puts agents in a team, out of the one they were in, with the roles they had. Returns the
    /// ones it took: a team holds `OrchestratorTeams.maxAgents`. No terminal is touched.
    @discardableResult
    func move(_ panes: [UUID], to root: String) -> [UUID] {
        guard let target = orchestrator(root: root) else { return [] }
        let room = OrchestratorTeams.maxAgents - target.team.members.count
        let going = Array(panes.filter { !target.isWired($0) }.prefix(max(0, room)))
        guard !going.isEmpty else { return [] }
        changeMany {
            for pane in going {
                let current = list.first { $0.isWired(pane) }
                let role = current?.role(of: pane)
                // As when you stop managing it: the old team doesn't take it back by itself.
                current?.unwire(pane)
                target.wire([pane], role: role)
            }
            target.touch()
        }
        return going
    }

    /// Takes agents out of whichever teams they're in. They keep running.
    func release(_ panes: [UUID]) {
        changeMany { for pane in panes { orchestrator(wiring: pane)?.unwire(pane) } }
    }

    /// Forgets agents whose terminals are gone, also from a team that isn't open. The team stays,
    /// by its name when it has nothing else.
    func forget(_ panes: Set<UUID>, root: String) {
        guard !panes.isEmpty else { return }
        let gone = Set(panes.map(\.uuidString))
        let expected = returning[root]?.count
        returning[root]?.removeAll { gone.contains($0.pane) }
        let fewer = returning[root]?.count != expected
        if returning[root]?.isEmpty == true { returning[root] = nil }
        if let orchestrator = orchestrator(root: root) {
            orchestrator.forget(panes)
            if fewer { changed(orchestrator) }
            return
        }
        records[root]?.members?.removeAll { gone.contains($0.pane) }
        if records[root] != nil, records[root]?.name == nil { records[root]?.name = ManagerName.standard(folder: root) }
        records[root] = records[root]?.checked
        save()
        pulse.send()
    }

    private var tidied = Date.distantPast

    /// Agents without a terminal: notes when each was first found so, and forgets the ones found
    /// so a week ago. A minute apart at most, and not while windows may still be coming back
    /// after a launch (`settled` says otherwise, for tests).
    func tidyMissing(now: Date = Date(), settled: Bool? = nil) {
        guard now.timeIntervalSince(tidied) >= 60, settled ?? (returning.isEmpty && now.timeIntervalSince(begun) > 30) else { return }
        tidied = now
        for orchestrator in list { orchestrator.tidyMissing(now: now) }
        let open = Set(ClassicPanes.all.map(\.surface.id.uuidString))
        var fewer = false
        for (root, record) in records where orchestrator(root: root) == nil {
            guard let members = record.members else { continue }
            let kept = TeamsTidy.kept(members, open: open, now: now)
            guard kept != members else { continue }
            records[root]?.members = kept.isEmpty ? nil : kept
            // The team stays, by its name when it has nothing else.
            if record.name == nil { records[root]?.name = ManagerName.standard(folder: root) }
            fewer = true
        }
        guard fewer else { return }
        save()
        pulse.send()
    }

    /// A team's agents that have no terminal now, the ones that may still come back included.
    func away(root: String) -> [ClassicOrchestratorRecord.Member] {
        let open = Set(ClassicPanes.all.map(\.surface.id.uuidString))
        return ((orchestrator(root: root)?.missing ?? []) + (returning[root] ?? [])).filter { !open.contains($0.pane) }
    }

    func rename(root: String, to name: String?) {
        if let orchestrator = orchestrator(root: root) { return orchestrator.setName(name) }
        guard records[root] != nil else { return }
        records[root]?.name = ManagerName.clean(name) ?? ManagerName.standard(folder: root)
        save()
        pulse.send()
    }

    /// A saved team opened again: the agents still here are its own, the rest are kept as missing.
    private func bringBack(_ members: [ClassicOrchestratorRecord.Member], to orchestrator: ClassicOrchestrator) {
        let open = Set(ClassicPanes.all.map(\.surface.id.uuidString))
        for member in members where open.contains(member.pane) {
            if let pane = UUID(uuidString: member.pane), !wired.contains(pane) { orchestrator.wire([pane], role: member.role) }
        }
        orchestrator.keepMissing(members.filter { !open.contains($0.pane) })
    }

    /// Whether the project has an orchestrator, open or only in the file.
    func has(root: String) -> Bool { orchestrator(root: root) != nil || records[root] != nil || returning[root] != nil }

    /// Takes a project's orchestrator away: what it's doing stops, its wires and everything kept
    /// about it go, and its window closes. The terminals aren't touched. It goes by the root
    /// alone, so the home folder's, and one whose terminals are gone, are removed the same way.
    func remove(root: String) {
        let gone = list.filter { $0.root == root }
        // Out of the list first: nothing it still says is written down again.
        list.removeAll { $0.root == root }
        records[root] = nil
        returning[root] = nil
        for orchestrator in gone {
            watching[orchestrator.id] = nil
            orchestrator.mind.stop(quietly: true)
            relay.forget(orchestrator: orchestrator.id)
            for member in orchestrator.team.members { relay.forget(pane: member.tile) }
            if live { AgentToolWindows.close(id: Self.windowID(root)) }
        }
        wired = Set(list.flatMap { $0.team.members.map(\.tile) })
        save()
        pulse.send()
    }

    private func save() {
        var records = records
        // Panes still expected back keep their place in the file until they're given up on.
        for (root, members) in returning {
            var record = records[root] ?? ClassicOrchestratorRecord()
            let known = Set((record.members ?? []).map(\.pane))
            record.members = (record.members ?? []) + members.filter { !known.contains($0.pane) }
            records[root] = record
        }
        store.save(records)
    }

    /// Wires or unwires a pane from its sidebar card: to its own project's orchestrator.
    func toggleWire(_ surface: Ghostty.SurfaceView, in controller: TerminalController) {
        if let current = orchestrator(wiring: surface.id) {
            current.unwire(surface.id)
            return
        }
        guard TellurionSettings.isOn(.orchestrator) else { return }
        open(root: root(of: surface.pwd ?? NSHomeDirectory()), from: controller, adopting: false).wire([surface.id])
    }

    /// Every folder with an orchestrator, open or only in the file (its terminals long closed).
    var knownRoots: Set<String> { Set(list.map(\.root)).union(records.keys).union(returning.keys) }

    /// Panes that closed come unwired, and the ones you took off that closed are forgotten,
    /// once the windows of the last launch have had their time to come back.
    func prune() {
        let settled = returning.isEmpty && Date().timeIntervalSince(begun) > 30
        let known = settled ? list.reduce(into: wired) { $0.formUnion($1.leftOut) } : wired
        guard !known.isEmpty else { return }
        let open = Set(ClassicPanes.all.map(\.surface.id))
        guard !known.isSubset(of: open) else { return }
        for pane in wired.subtracting(open) { relay.forget(pane: pane) }
        for orchestrator in list { orchestrator.prune(keeping: open, settled: settled) }
    }

    /// The feature was turned off: nothing keeps running, and its windows close.
    func turnedOff() {
        for orchestrator in list {
            orchestrator.mind.stop(quietly: true)
            relay.forget(orchestrator: orchestrator.id)
            AgentToolWindows.close(id: Self.windowID(orchestrator.root))
        }
    }

    // MARK: Agents

    /// The agents already running in an orchestrator's project are its agents: each one that
    /// isn't wired anywhere is wired to it, unless you unwired it yourself. Plain terminals are
    /// left for you to wire.
    func adopt(for orchestrator: ClassicOrchestrator) {
        guard live else { return }
        let fresh = Self.adoptable(adoptablePanes(), root: orchestrator.root, wired: wired, leftOut: orchestrator.leftOut)
        if !fresh.isEmpty { orchestrator.wire(fresh) }
    }

    /// Every classic pane with where it is and whether an agent runs in it.
    private func adoptablePanes() -> [AdoptablePane] {
        ClassicPanes.all.compactMap { controller, surface -> AdoptablePane? in
            guard !HermesSessions.shared.isHermes(controller), LocalhostSessions.shared.session(for: controller) == nil,
                  let folder = surface.pwd else { return nil }
            return AdoptablePane(id: surface.id, root: root(of: folder), isAgent: VerticalTabsAgents.shared.info(for: surface) != nil)
        }
    }

    struct AdoptablePane: Equatable {
        let id: UUID
        let root: String
        let isAgent: Bool
    }

    /// Which panes an orchestrator takes on by itself: agents in its project that no
    /// orchestrator has and that you haven't taken off it.
    static func adoptable(_ panes: [AdoptablePane], root: String, wired: Set<UUID>, leftOut: Set<UUID>) -> [UUID] {
        panes.filter { $0.isAgent && $0.root == root && !wired.contains($0.id) && !leftOut.contains($0.id) }.map(\.id)
    }

    private func agentChanged(_ surface: Ghostty.SurfaceView) {
        guard TellurionSettings.isOn(.orchestrator) else { return }
        guard wired.contains(surface.id) else { return }
        guard let event = relay.note(surface.id, info: VerticalTabsAgents.shared.info(for: surface)) else { return }
        for orchestrator in list where orchestrator.isWired(surface.id) {
            relay.schedule(event, for: orchestrator.id) { [weak orchestrator] events in orchestrator?.agentsChanged(events) }
        }
    }

    /// A wired agent's project check failed. Told to its orchestrators once, and only for
    /// the agent whose turn set the check off: a project's result is shared by every agent
    /// in it, and the others didn't break it.
    private func checkChanged(_ surface: Ghostty.SurfaceView) {
        guard TellurionSettings.isOn(.orchestrator), wired.contains(surface.id),
              let run = ProjectChecks.shared.run(for: surface),
              let event = Self.lateCheck(pane: surface.id, state: run.result.state, finished: run.result.finished,
                                         setOffBy: run.pane, relay: relay) else { return }
        for orchestrator in list where orchestrator.isWired(surface.id) {
            relay.schedule(event, for: orchestrator.id) { [weak orchestrator] events in orchestrator?.agentsChanged(events) }
        }
    }

    /// The event for a pane's check result, when it's a failure of that pane's own turn
    /// that hasn't been passed on yet.
    static func lateCheck(pane: UUID, state: CheckResult.State, finished: Date?, setOffBy: UUID?,
                          relay: OrchestratorRelay) -> OrchestratorRelay.Event? {
        guard state == .failed, setOffBy == pane, let finished, relay.noteFailedCheck(pane, finished: finished) else { return nil }
        return OrchestratorRelay.Event(pane: pane, activity: .done, detail: nil, lateCheck: true)
    }

    // MARK: After a relaunch

    /// The orchestrators that are working right now, for the note an update leaves itself.
    /// One whose plan is waiting for you isn't working: it comes back still waiting.
    var workingRuns: [(root: String, run: UUID)] {
        list.compactMap { orchestrator in
            let brain = orchestrator.mind
            guard brain.running, brain.proposed == nil, let run = brain.record?.id else { return nil }
            return (orchestrator.root, run)
        }
    }

    /// The run a project's orchestrator may carry on by itself after an update: the one the
    /// update's note asks for, and only when the project's own record names it too. The note
    /// is a file any program running as you can write, so by itself it starts nothing.
    static func runToCarryOn(record: ClassicOrchestratorRecord?, asked: String) -> UUID? {
        guard let asked = UUID(uuidString: asked), let kept = record?.run.flatMap(UUID.init(uuidString:)), kept == asked else { return nil }
        return asked
    }

    /// After an update's restart: the project's orchestrator picks its run up again by
    /// itself, once the run has been read back, its wires are back and your CLIs are found.
    /// Only a run that was cut short is carried on, and only as it stands in its own file
    /// (see `ClassicOrchestrator.putBackRun`): one you stopped, or that finished, stays so.
    func carryOnAfterUpdate(root: String, run: String, attempt: Int = 0) {
        guard TellurionSettings.isOn(.orchestrator), let id = Self.runToCarryOn(record: records[root], asked: run) else { return }
        let orchestrator = open(root: root)
        let brain = orchestrator.brain
        // You got there first: a new command, or Carry On.
        guard !brain.running, !brain.busy else { return }
        let ready = brain.record?.id == id && returning[root] == nil && (brain.engines != nil || !live)
        guard ready else {
            // Windows, wires and the run's file come back over the first seconds.
            guard attempt < Self.carryOnAttempts else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.carryOnPause) { [weak self] in
                self?.carryOnAfterUpdate(root: root, run: run, attempt: attempt + 1)
            }
            return
        }
        guard brain.ending == .interrupted, brain.canResume else { return }
        brain.add(.event, "Tellurion restarted for an update.")
        brain.resume()
    }

    static let carryOnAttempts = 60
    /// Tests shorten it.
    static var carryOnPause: TimeInterval = 1

    /// Restored windows keep their panes' ids, so what was wired can be wired again once the
    /// windows are back (they arrive shortly after launch). Nothing starts running.
    private func restoreWires(attempt: Int) {
        let open = Set(ClassicPanes.all.map(\.surface.id.uuidString))
        for (root, members) in returning {
            let back = members.filter { open.contains($0.pane) }
            guard !back.isEmpty else { continue }
            let orchestrator = self.open(root: root)
            for member in back {
                guard let pane = UUID(uuidString: member.pane) else { continue }
                orchestrator.wire([pane], role: member.role)
            }
            let rest = members.filter { !open.contains($0.pane) }
            returning[root] = rest.isEmpty ? nil : rest
        }
        guard !returning.isEmpty else { return }
        if attempt < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.restoreWires(attempt: attempt + 1) }
            return
        }
        // The rest didn't come back: each team keeps them as agents without a terminal, for you to forget.
        let gone = returning
        returning = [:]
        for (root, members) in gone { orchestrator(root: root)?.keepMissing(members) }
        save()
    }

    // MARK: For the views

    func glance(for controller: BaseTerminalController) -> OrchestratorGlance {
        let root = root(for: controller)
        var glance = OrchestratorGlance(root: root, project: ProjectPath.title(root))
        guard let orchestrator = orchestrator(root: root) else {
            glance.goal = records[root]?.goal
            glance.manager = records[root]?.name
            // The agents it would start with, so the field says how many a command reaches.
            let leftOut = Set((records[root]?.leftOut ?? []).compactMap(UUID.init(uuidString:)))
            if live, !has(root: root) { glance.status.wired = Self.adoptable(adoptablePanes(), root: root, wired: wired, leftOut: leftOut).count }
            return glance
        }
        glance.manager = orchestrator.name
        glance.goal = orchestrator.team.goal
        glance.status = orchestrator.status
        // The tab in front of you has its manager's run read back; the others wait until they're looked at.
        if orchestrator.isAsleep, controller.window?.occlusionState.contains(.visible) == true { orchestrator.wake(later: true) }
        if let last = orchestrator.mind.log.last, last.kind == .error { glance.problem = last.text }
        return glance
    }

    /// Every classic pane that isn't wired yet, by project (this orchestrator's first), agents
    /// first in each.
    func wireChoices(for orchestrator: ClassicOrchestrator) -> [OrchestratorWireGroup] {
        var groups: [String: [OrchestratorWireChoice]] = [:]
        for (controller, surface) in ClassicPanes.all where !wired.contains(surface.id) {
            guard !HermesSessions.shared.isHermes(controller), LocalhostSessions.shared.session(for: controller) == nil else { continue }
            let info = VerticalTabsAgents.shared.info(for: surface)
            let folder = surface.pwd
            let name = ClassicPanes.name(surface, in: controller)
            // A named tab also says which agent it is.
            let kind = info.flatMap { $0.kind.displayName == name ? nil : $0.kind.displayName }
            let doing = info?.task.map { OrchestratorTeams.clip($0, 40) } ?? folder?.abbreviatedPath
            let detail = [kind, doing].compactMap { $0 }.joined(separator: " · ")
            groups[folder.map(root(of:)) ?? "", default: []].append(
                OrchestratorWireChoice(id: surface.id, label: name, detail: detail.isEmpty ? nil : detail, isAgent: info != nil))
        }
        return groups.map { root, choices in
            OrchestratorWireGroup(id: root, name: root.isEmpty ? "No folder" : ProjectPath.title(root),
                                  choices: choices.filter(\.isAgent) + choices.filter { !$0.isAgent })
        }
        .sorted { a, b in
            if (a.id == orchestrator.root) != (b.id == orchestrator.root) { return a.id == orchestrator.root }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// What `toggleWire` would do with a tab, for its menu.
    func teamAction(for surface: Ghostty.SurfaceView) -> String {
        if let team = orchestrator(wiring: surface.id) { return "Remove from \(team.displayName)'s team" }
        let root = root(of: surface.pwd ?? NSHomeDirectory())
        guard has(root: root) else { return "Start a team with this tab" }
        return "Add to \(orchestrator(root: root)?.displayName ?? record(root: root)?.name ?? ManagerName.standard(folder: root))'s team"
    }

    // MARK: Windows

    static func windowID(_ root: String) -> String { "orchestrator-" + root }

    /// The orchestrator of a window's front tab's project, in a window of its own. Showing
    /// it neither makes one nor opens a saved one, since both take on the agents there: the
    /// window offers that instead. False when there's nothing to show.
    @discardableResult
    static func show(from controller: BaseTerminalController?) -> Bool {
        guard TellurionSettings.isOn(.orchestrator), let tab = controller as? TerminalController else { return false }
        let root = shared.root(for: tab)
        shared.orchestrator(root: root)?.origin = tab
        AgentToolWindows.show(id: windowID(root), title: "Team · \(shared.orchestrator(root: root)?.displayName ?? ProjectPath.title(root))",
                              size: NSSize(width: 980, height: 660)) {
            OrchestratorWindowView(root: root, tab: tab)
        }
        return true
    }

    /// The View menu's item and ⌃⌘O: the front classic window's project.
    static func toggleForFrontTab() {
        // A board's orchestrators are cards on it: its page lists them and makes a new one.
        // With a tool's window in front, the board behind it is still the one meant.
        // The frontmost board or window of tabs, in the order they're stacked: with Settings in
        // front of a board, the board is the one meant even when a window of tabs is open too.
        let stacked = NSApp.orderedWindows.lazy.compactMap { TerminalWindows.controller(of: $0) }.first
        if let board = (stacked ?? SidebarPages.frontHost ?? TerminalWindows.front) as? BoardController {
            if TellurionSettings.isOn(.orchestrator) { SidebarPages.shared.toggle(.orchestrator, section: "map", over: board.window) }
            return
        }
        // Read before anything opens: the front tab is the one behind the window.
        guard let tab = TerminalWindows.front as? TerminalController ?? TerminalController.preferredParent else { return }
        let window = windowID(shared.root(for: tab))
        if AgentToolWindows.isOpen(window) {
            AgentToolWindows.close(id: window)
        } else if SidebarPages.frontTabs === tab, TellurionSettings.isOn(.orchestrator) {
            // In a window of tabs it's a page.
            SidebarPages.shared.toggle(.orchestrator, section: "map", over: tab.window)
        } else {
            show(from: tab)
        }
    }
}
#endif
