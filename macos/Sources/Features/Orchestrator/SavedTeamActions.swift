#if os(macOS)
import AppKit

/// Saving, opening and closing a team in windows of tabs. Each is something you ask for: none
/// of them runs by itself, and none sends a manager its goal. Called on the main thread.
enum SavedTeamActions {
    // MARK: The manager's name

    /// Where a running manager's name is read and set. Nothing keeps one yet, so these do
    /// nothing until whoever owns the name sets them, once, as the app starts.
    static var managerName: (ClassicOrchestrator) -> String? = { _ in nil }
    static var setManagerName: (String?, ClassicOrchestrator) -> Void = { _, _ in }

    // MARK: Whose tab is whose

    /// The saved member each tab was started for or taken as, so opening again finds it before
    /// its agent has said a word. Only while the app runs; `SavedTeam.Member.tab` is the same in the file.
    private static var members: [UUID: UUID] = [:]

    // MARK: Saving

    /// The team a running manager makes up right now: its name, its settings and the tabs it has.
    /// `id`: the saved team to replace; a new one otherwise.
    /// `over`: the team as it was saved before, for what can't be read off its tabs.
    static func capture(_ orchestrator: ClassicOrchestrator, name: String, id: UUID = UUID(), over old: SavedTeam? = nil) -> SavedTeam? {
        SavedTeam.captured(id: id, name: name, manager: managerName(orchestrator), folder: orchestrator.root,
                                   settings: settings(of: orchestrator), panes: panes(of: orchestrator), over: old)
    }

    /// Saves the manager's team under a name, over the saved one it was opened from when
    /// `replacing` names it. Returns what was kept.
    @discardableResult
    static func save(_ orchestrator: ClassicOrchestrator, name: String, replacing: UUID? = nil,
                     in setups: SavedTeamList = .shared) -> SavedTeam? {
        guard let setup = capture(orchestrator, name: name, id: replacing ?? UUID(), over: replacing.flatMap(setups.team)),
              let kept = setups.save(setup) else { return nil }
        setups.noteCurrent(kept.id, for: orchestrator.root)
        // One member per tab, in the same order.
        let panes = panes(of: orchestrator)
        if panes.count == kept.members.count { for (pane, member) in zip(panes, kept.members) { members[pane.id] = member.id } }
        return kept
    }

    static func settings(of orchestrator: ClassicOrchestrator) -> SavedTeam.Settings {
        let record = orchestrator.record
        return SavedTeam.Settings(goal: record.goal, turns: record.turns, engine: record.engine, controls: record.controls)
    }

    /// The manager's tabs that are still open, as the plans see them.
    static func panes(of orchestrator: ClassicOrchestrator) -> [SavedTeamPane] {
        orchestrator.team.members.compactMap { member in
            guard let found = ClassicPanes.find(member.tile) else { return nil }
            return pane(found.surface, in: found.controller, role: member.role, wired: true)
        }
    }

    private static func pane(_ surface: Ghostty.SurfaceView, in controller: TerminalController, role: String?, wired: Bool) -> SavedTeamPane {
        let info = VerticalTabsAgents.shared.info(for: surface)
        return SavedTeamPane(id: surface.id, program: info.flatMap { AgentCLI.forKind($0.kind)?.binary },
                                     name: TerminalWindows.title(of: surface, in: controller), folder: surface.pwd, role: role,
                                     wired: wired, working: info?.activity == .working,
                                     session: info.flatMap(ResumeAfterUpdate.session(for:)), member: members[surface.id],
                                     onOtherModel: info?.veniceModel != nil || info?.localCodex != nil)
    }

    // MARK: Opening

    /// What opening the team would do, with nothing done. `installed`: the agent programs on
    /// this Mac (finding them takes a moment: `SavedTeamLibrary` does it off the main thread).
    static func plan(_ setup: SavedTeam, installed: Set<String>, in all: ClassicOrchestrators = .shared) -> SavedTeamOpening {
        guard TellurionSettings.isOn(.orchestrator) else {
            return SavedTeamOpening(refusal: "The Orchestrator is turned off in Settings.")
        }
        let existing = all.orchestrator(root: setup.folder)
        var facts = SavedTeamOpening.Facts()
        facts.busy = existing?.brain.running == true
        facts.settings = existing.map(settings(of:)) ?? all.record(root: setup.folder).map {
            SavedTeam.Settings(goal: $0.goal, turns: $0.turns, engine: $0.engine, controls: $0.controls)
        }
        // Only the tabs its manager already has can stand in for a member. An agent you started
        // by hand in the folder isn't taken on: the team's own member is started beside it.
        let panes = existing.map(panes(of:)) ?? []
        facts.panes = panes
        facts.installed = installed
        facts.folderExists = { path in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
        }
        facts.account = { id in
            guard let account = BoardAccounts.shared.account(id) else { return .removed }
            return account.used ? .ready : .signedOut(name: account.name)
        }
        return SavedTeamOpening.plan(setup, facts: facts)
    }

    /// Opens a saved team: its folder's manager takes the team's name, goal and settings, the
    /// members already running become its members, and the rest start in new tabs of `tab`'s
    /// window. The goal is set, not sent. `installed`: the agent programs on this Mac.
    @discardableResult
    static func open(_ setup: SavedTeam, from tab: TerminalController?, installed: Set<String>,
                     in all: ClassicOrchestrators = .shared, setups: SavedTeamList = .shared) -> SavedTeamReport {
        guard let setup = setup.checked else {
            return SavedTeamReport(refusal: "This team has no folder to work in.")
        }
        return carryOut(plan(setup, installed: installed, in: all), of: setup, from: tab, in: all, setups: setups)
    }

    private static func carryOut(_ plan: SavedTeamOpening, of setup: SavedTeam, from tab: TerminalController?,
                                 in all: ClassicOrchestrators, setups: SavedTeamList) -> SavedTeamReport {
        if let refusal = plan.refusal { return SavedTeamReport(refusal: refusal) }
        var report = SavedTeamReport(skipped: plan.skips)
        let had = all.wired
        let isNew = all.orchestrator(root: setup.folder) == nil
        let orchestrator = all.open(root: setup.folder, from: tab)
        if isNew {
            // A manager made here brings its own members: whatever it took on by itself as it
            // was made (agents already in the folder) is let go again, and stays out.
            for pane in plan.uninvited(among: orchestrator.team.members.map(\.tile), had: had) { orchestrator.unwire(pane) }
        }
        apply(setup, to: orchestrator, in: all)
        members = members.filter { ClassicPanes.find($0.key) != nil }
        for wire in plan.wires where ClassicPanes.find(wire.pane) != nil {
            orchestrator.wire([wire.pane])
            if let role = wire.role { orchestrator.setRole(role, for: wire.pane) }
            members[wire.pane] = wire.member
            report.joined += 1
        }
        if let note = SavedTeamReport.quiet(plan.wires.compactMap(\.quiet)) { report.notes.append(note) }
        var onUsual: [String] = []
        for start in plan.starts {
            let agent = AgentCLI.catalog.first { $0.binary == start.program }
            let who = start.name ?? SavedTeam.title(ofProgram: start.program)
            guard let pane = orchestrator.spawnWired(agent, role: start.role, task: nil, folder: start.folder, for: orchestrator.id) else {
                report.skipped.append(.init(member: start.member, who: who, why: "its tab couldn't be opened"))
                continue
            }
            name(pane, start.name)
            members[pane] = start.member
            report.started += 1
            // A tab's agent runs on your usual sign-in and model; say so where the team says otherwise.
            if start.account != nil || start.model != nil { onUsual.append(who) }
        }
        if !onUsual.isEmpty {
            report.notes.append("Started on your usual sign-in and model: \(onUsual.joined(separator: ", ")).")
        }
        let own = Set(setup.members.map(\.id))
        let tabs = members.filter { own.contains($0.value) }.map { ($0.value, $0.key) }
        setups.opened(setup.id, in: setup.folder, tabs: Dictionary(tabs, uniquingKeysWith: { first, _ in first }))
        return report
    }

    /// The team's goal and settings, each only where it differs from what the manager has.
    private static func apply(_ setup: SavedTeam, to orchestrator: ClassicOrchestrator, in all: ClassicOrchestrators) {
        let now = settings(of: orchestrator)
        let last = all.lastChoices
        if let manager = setup.manager, manager != managerName(orchestrator) { setManagerName(manager, orchestrator) }
        if let goal = setup.goal, goal != now.goal { orchestrator.setGoal(goal, for: orchestrator.id) }
        if let turns = setup.turns, turns != now.turns { orchestrator.setTurns(turns) }
        if let engine = setup.engine.flatMap(HeadlessAgent.Engine.init(rawValue:)), engine.rawValue != now.engine {
            orchestrator.setEngine(engine)
        }
        if let controls = setup.controls, controls != now.controls { orchestrator.setControls { $0 = controls } }
        // Setting them counts as your latest choice, which every other project's new manager
        // starts with. They're this team's only, so your own latest choices are put back.
        guard settings(of: orchestrator) != now else { return }
        let kept = ClassicOrchestratorRecord(turns: last?.turns, engine: last?.engine, controls: last?.controls)
        all.choicesChanged(ClassicOrchestrator(root: orchestrator.root, record: kept))
    }

    /// Gives a new tab the member's saved name, unless another open tab goes by it. A tab closed a
    /// moment ago doesn't count: its window can linger, and it may be the same member's.
    static func name(_ pane: UUID, _ name: String?, open: [TerminalController] = VerticalTabsProjects.openControllers) {
        guard let name, let controller = ClassicPanes.find(pane)?.controller else { return }
        let taken = Set(open.filter { $0 !== controller }.compactMap(\.titleOverride))
        if !taken.contains(name) { controller.titleOverride = name }
    }

    // MARK: Closing

    /// What closing the manager's team would stop: exactly the tabs it has, by name.
    static func closing(_ orchestrator: ClassicOrchestrator, setups: SavedTeamList = .shared) -> SavedTeamClosing {
        let labels = Dictionary(orchestrator.labels().map { ($0.pane, $0.label) }, uniquingKeysWith: { first, _ in first })
        let items = panes(of: orchestrator).map { pane in
            let kind = pane.program.map(SavedTeam.title(ofProgram:)) ?? "Terminal"
            return SavedTeamClosing.Item(pane: pane.id, label: labels[pane.id] ?? kind, kind: kind, working: pane.working)
        }
        return SavedTeamClosing(team: setups.current(for: orchestrator.root)?.name ?? orchestrator.projectName,
                                        items: items, managerWorking: orchestrator.brain.running)
    }

    /// Asks before a team is closed, listing every tab that will be, and closes it on a yes.
    /// `done` hears whether it was. Over `window` as a sheet when there is one.
    static func askToClose(_ orchestrator: ClassicOrchestrator, over window: NSWindow?, setups: SavedTeamList = .shared,
                           done: ((Bool) -> Void)? = nil) {
        let plan = closing(orchestrator, setups: setups)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = plan.title
        alert.informativeText = plan.message
        alert.addButton(withTitle: plan.button)
        alert.addButton(withTitle: "Cancel")
        let answered: (NSApplication.ModalResponse) -> Void = { [weak orchestrator] response in
            guard response == .alertFirstButtonReturn, let orchestrator else {
                done?(false)
                return
            }
            close(plan, of: orchestrator, setups: setups)
            done?(true)
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: answered)
        } else {
            answered(alert.runModal())
        }
    }

    /// Closes what the question listed, and nothing else: a tab the manager let go of since, or
    /// took on since, stays open. The manager stops; what's kept about it, and the saved team, stay.
    /// `closeTab`: what closes one; tests watch it.
    static func close(_ plan: SavedTeamClosing, of orchestrator: ClassicOrchestrator, setups: SavedTeamList = .shared,
                      closeTab: (UUID) -> Void = { ClassicPanes.find($0).map { TerminalWindows.close($0.surface) } }) {
        orchestrator.brain.stop(quietly: true)
        for item in plan.items where orchestrator.isWired(item.pane) { closeTab(item.pane) }
        orchestrator.owner?.prune()
        // Its manager is still the folder's, but no saved team is open there any more.
        setups.noteCurrent(nil, for: orchestrator.root)
    }
}
#endif
