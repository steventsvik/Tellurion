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
#endif
