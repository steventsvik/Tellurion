#if os(macOS)
import AppKit
import Combine

/// One of Tellurion's optional features. Everything is on in a fresh install; Settings
/// and the welcome window turn them off. A feature that's off has no menu item, shortcut,
/// button or palette entry, and does no background work.
enum TellurionFeature: String, CaseIterable, Identifiable {
    case editor
    case visualFix
    case missionControl
    case orchestrator
    case races
    case nightShift
    case localhost
    case review
    case proof
    case undo
    case checks
    case commandHistory
    case activity
    case sessionSearch
    case background
    case usage
    case ports
    case git
    case memory
    case sharedMemory
    case skills
    case environment
    case phone
    case localModels
    case menuBar
    case webTiles
    case ink
    case documents
    case diagrams
    case accounts
    case missionMap
    case conflicts
    case media
    case budgets
    case smallJobs
    case glasses
    case flightRules
    case modelLab
    case experiments
    case proofs
    case dreams
    case studio
    case pentest
    case decepticon
    case agentCommand
    case scheduled
    case inbox
    case simulator
    case journal
    case webTool

    var id: String { rawValue }

    var title: String {
        switch self {
        case .editor: return "Code editor"
        case .visualFix: return "Visual Fix"
        case .missionControl: return "Mission Control"
        case .orchestrator: return "Teams"
        case .races: return "Agent races"
        case .nightShift: return "Night shift"
        case .localhost: return "Localhost sessions"
        case .review: return "Review changes"
        case .proof: return "Proof of work"
        case .undo: return "Undo agent turns"
        case .checks: return "Project checks"
        case .commandHistory: return "Command history"
        case .activity: return "Agent activity"
        case .sessionSearch: return "Search sessions"
        case .background: return "Background processes"
        case .usage: return "Usage meter"
        case .ports: return "Ports"
        case .git: return "Git panel"
        case .memory: return "Project memory"
        case .sharedMemory: return "Shared memory"
        case .skills: return "Skills"
        case .environment: return "Environment"
        case .phone: return "Phone"
        case .localModels: return "Local models"
        case .modelLab: return "Model lab"
        case .experiments: return "Experiment lab"
        case .proofs: return "Proofs"
        case .dreams: return "Dream mode"
        case .studio: return "Creation studio"
        case .menuBar: return "Menu bar"
        case .webTiles: return "Web tiles"
        case .ink: return "Draw on boards"
        case .documents: return "Documents"
        case .diagrams: return "Diagrams"
        case .accounts: return "Accounts"
        case .missionMap: return "Mission Map"
        case .conflicts: return "Conflict radar"
        case .media: return "Media tiles"
        case .budgets: return "Budgets"
        case .flightRules: return "Flight rules"
        case .smallJobs: return "Small jobs on this Mac"
        case .glasses: return "Glasses"
        case .pentest: return "ARTEX Pentest"
        case .decepticon: return "Decepticon"
        case .agentCommand: return "Agents start sessions"
        case .scheduled: return "Scheduled tasks"
        case .inbox: return "Inbox"
        case .journal: return "Journal"
        case .simulator: return "iOS Simulator"
        case .webTool: return "Web tool for agents"
        }
    }

    var detail: String {
        switch self {
        case .editor: return "A VS Code–style editor per tab that follows the agent, with the code map and backend views"
        case .visualFix: return "Preview your dev server beside the terminal and point at what to change"
        case .missionControl: return "Every agent in every window as a live card"
        case .orchestrator: return "Managers (orchestrators) that run a team of agents each: your own Claude Code or Codex splits up what you ask, hands it out and follows up"
        case .nightShift: return "Hand over a list of tasks and agents work through it unattended, each in its own worktree under a cap, with a report of what each came to"
        case .races: return "Give one task to several agents in separate copies and keep the best"
        case .localhost: return "Dev servers agents start open in their own tab and keep running"
        case .review: return "An inbox of each agent's finished changes, with comments and commit"
        case .proof: return "Review opens on what there is to show for an agent's work: its check, what in the diff deserves a look, and your page before and after. Uses no paid model; a model on this Mac can describe the change"
        case .undo: return "A snapshot before every agent turn, so you can roll a turn back"
        case .checks: return "When an agent finishes, the project's own check runs, and done means it passed"
        case .commandHistory: return "Every command as a block with its output, and a fix chip when one fails"
        case .activity: return "Active time, prompts, files, tests and tokens per agent"
        case .sessionSearch: return "One search box across every Claude Code and Codex session on this Mac"
        case .background: return "Finds dev servers, VMs and agents left running"
        case .usage: return "Your Claude and ChatGPT plan limits in the sidebar"
        case .ports: return "What's listening on which port in the sidebar, with Stop, and who holds a port a command couldn't get"
        case .git: return "Click a tab's branch: switch branches, stashes, recent commits, and its pull request's checks"
        case .memory: return "See, edit and delete what Claude Code and Codex remember about each project"
        case .sharedMemory: return "Codex sessions start with what Claude Code remembers about the project, and Claude Code sessions with what Codex remembers"
        case .skills: return "Every skill your agents have installed, with updates, and what's trending on skills.sh"
        case .environment: return "A folder's tool versions and variables (mise, direnv), your containers, and local models"
        case .phone: return "Use your terminal from your phone over your own private Tailscale network"
        case .experiments: return "Agree with an advisor on a goal and the one number that shows it; an agent then tries one change after another in a copy of your project, and only what improves the number is kept"
        case .proofs: return "Your agents state theorems in Lean 4 and prove them, and a proof only counts once Lean has checked it. Needs about 7 GB on this Mac: its page downloads it when you say so, not this switch"
        case .dreams: return "Looks back over your sessions for what you correct, repeat and wait for, suggests the one thing worth changing first, and shows later whether it helped. Nothing is saved until you accept it"
        case .modelLab: return "Teach an open model your own examples, or train one from nothing, on this Mac: pick a model, see what's inside it, give it examples or text to read, watch it learn and try the result"
        case .studio: return "Make 3D scenes, pictures, films, sound and 3D scans by describing them or by hand: your Claude Code or Codex plans, and this Mac does the work"
        case .localModels: return "Chat with a model on this Mac (Ollama), offline, or use Venice from your own account: open it from the sidebar, or drag it under a chat"
        case .menuBar: return "Which agents need you, from the menu bar, with your boards and a new sketch a click away"
        case .webTiles: return "Any website or your dev server in a tile on a board, sandboxed, at real device sizes"
        case .ink: return "A pen and labels straight on a board, over tiles and empty space"
        case .documents: return "Project overviews, guides and references your CLI writes from the code, read-only, with PDF export"
        case .diagrams: return "Architecture and flow diagrams your CLI draws from the project, as editable sketches"
        case .accounts: return "More than one Claude Code or Codex sign-in, and which one each tile uses"
        case .missionMap: return "Who runs whom on a board: orchestrators, groups and every agent's status"
        case .conflicts: return "Warns when two agents change the same file in the same folder, and can give each agent of a group its own worktree"
        case .media: return "Video and music files playing in a tile on a board"
        case .flightRules: return "Your own rules for Claude Code and Codex: what is stopped, what asks first, and what runs without a permission prompt"
        case .budgets: return "A cap on what one agent session may cost at API prices or use in tokens, which pauses the agent when it's reached"
        case .smallJobs: return "Short texts Tellurion asks a model for, such as a commit message, are written by a model on this Mac when one can; the rest go to Claude Code or Codex as before"
        case .glasses: return "Even G2 glasses, through phone access: your projects and tabs with each tab's terminal, the orchestrator's screen, the tools, Allow or Deny for a permission prompt, a few keys for an agent's pane, and talking to an agent or the orchestrator"
        case .agentCommand: return "Agents can start tasks and sessions in their own project, see what its other sessions are doing and leave you a note, with the tellurion command. You're asked the first time in each project"
        case .scheduled: return "Start an agent with a prompt you wrote by the clock, or when an issue is labeled or a run fails on GitHub, while Tellurion is open. Each run is an ordinary session, under your flight rules and budgets"
        case .simulator: return "Agents drive the iOS Simulator with tellurion sim, and its screen shows in a pane beside the terminal. Needs Xcode"
        case .journal: return "One record of what happens across every project (what agents were asked and finished, orchestrator commands, standing agents' runs, notes and answers), written on this Mac by no model, and a briefing from it for any agent"
        case .inbox: return "GitHub issues assigned to you and reviews asked of you, for the projects you have open, read through your own gh. One click starts an agent on an issue in a branch named for it"
        case .pentest: return "Autonomous penetration tests of targets you're authorized to test, run by ARTEX in Docker on this Mac with a Venice model, from a window with its tasks, findings and recorded traffic"
        case .decepticon: return "Autonomous red-team engagements with Decepticon, for targets you're authorized to test: one pinned version, installed on your click, started only from a form with a scope, a spending cap and approvals. Its data is in ~/.decepticon and its launcher in ~/.local/bin, not in Tellurion's folders"
        case .webTool: return "One web search and page reader for Claude Code and Codex: Exa without a key, then a SearXNG on this Mac, then the agent's own search. Links to YouTube, GitHub, Reddit and the like go through Agent Reach if you've installed it. Its window connects the agents"
        }
    }

    /// The ⌃⌘ shortcut letter, if it has one.
    var shortcut: String? {
        switch self {
        case .editor: return "E"
        case .visualFix: return "V"
        case .missionControl: return "M"
        case .orchestrator: return "O"
        case .races: return "R"
        case .nightShift, .modelLab, .experiments, .proofs, .dreams, .studio, .journal: return nil
        case .localhost: return "L"
        case .review: return "I"
        case .commandHistory: return "B"
        case .activity: return "A"
        case .sessionSearch: return nil
        case .background: return "K"
        case .memory: return "Y"
        case .skills: return "U"
        case .environment: return "N"
        case .proof, .undo, .checks, .usage, .ports, .git, .sharedMemory, .phone, .localModels, .menuBar,
             .webTiles, .ink, .documents, .diagrams, .accounts, .missionMap, .conflicts, .media, .budgets, .smallJobs, .glasses, .flightRules, .pentest, .decepticon, .agentCommand, .scheduled, .inbox, .simulator, .webTool: return nil
        }
    }

    var key: String { "ExtremeFeature." + rawValue }
}

/// A starting set of features, offered by the welcome window and Settings.
enum TellurionPreset: String, CaseIterable, Identifiable {
    case everything, essentials, sidebar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .everything: return "Everything"
        case .essentials: return "Agent essentials"
        case .sidebar: return "Just the sidebar"
        }
    }

    var detail: String {
        switch self {
        case .everything: return "Every feature on"
        case .essentials: return "Editor, Mission Control, review, undo, localhost, ports, git, memory, skills, environment, usage, phone, local models and the menu bar"
        case .sidebar: return "Vertical tabs with agent status, nothing else"
        }
    }

    var features: Set<TellurionFeature> {
        switch self {
        case .everything: return Set(TellurionFeature.allCases)
        case .essentials: return [.editor, .missionControl, .localhost, .review, .undo, .usage, .ports, .git, .memory, .sharedMemory, .skills, .environment, .phone, .localModels, .menuBar, .glasses]
        case .sidebar: return []
        }
    }
}

/// How much the chrome moves.
enum TellurionMotionLevel: String, CaseIterable, Identifiable {
    /// The sigil, sprites, glints and the terminal frame's breathing, plus status.
    case full
    /// Only what tells you something: spinners and pulsing status dots.
    case status

    var id: String { rawValue }

    var title: String {
        switch self {
        case .full: return "Full"
        case .status: return "Status only"
        }
    }
}

/// Tellurion's own settings (Ghostty's are in its config file).
final class TellurionSettings: ObservableObject {
    static let shared = TellurionSettings()

    /// Posted on the main thread whenever a feature is turned on or off.
    static let featuresDidChange = Notification.Name("com.steventsvik.ghostty-extreme.featuresDidChange")

    static let motionKey = "ExtremeMotionLevel"

    /// Where the hooks look to see a feature is off (they can't read the app's defaults).
    static var flagsFolder: URL {
        AgentTools.root.appendingPathComponent("features", isDirectory: true)
    }

    private init() {}

    /// Off until you turn them on, whatever the preset: they change where something is done,
    /// or (ARTEX, proof of work) do something nobody should find switched on for them. The web
    /// tool is added to agents' own settings, which is theirs to ask for.
    /// Every tool the Dark Side lists is one of them, by being listed.
    static let optIn: Set<TellurionFeature> = Set([.smallJobs, .proof, .proofs, .experiments, .dreams, .studio, .webTool]).union(DarkSide.features)

    /// Whether `feature` is on. Safe from any thread.
    static func isOn(_ feature: TellurionFeature) -> Bool {
        isOn(feature, stored: UserDefaults.standard.object(forKey: feature.key) as? Bool)
    }

    /// What was chosen stands, on or off; with nothing chosen, a feature is on unless it is opt-in.
    static func isOn(_ feature: TellurionFeature, stored: Bool?) -> Bool {
        stored ?? !optIn.contains(feature)
    }

    func isOn(_ feature: TellurionFeature) -> Bool { Self.isOn(feature) }

    func set(_ feature: TellurionFeature, on: Bool) {
        guard Self.isOn(feature) != on else { return }
        objectWillChange.send()
        // Decepticon's services outlive the switch: it asks about them first, and comes back
        // here once that is answered.
        if feature == .decepticon, !on, !DecepticonTurnOff.passing {
            Task { @MainActor in DecepticonTurnOff.begin() }
            return
        }
        // Closed while still on: a feature that's off can close but never open.
        if !on {
            SidebarPages.shared.turningOff(feature)
            Self.close(feature)
        }
        UserDefaults.standard.set(on, forKey: feature.key)
        Self.setClock(of: feature, on: on)
        Self.writeFlags()
        NotificationCenter.default.post(name: Self.featuresDidChange, object: feature)
    }

    func apply(_ preset: TellurionPreset) {
        let wanted = Self.presetFeatures(preset)
        for feature in TellurionFeature.allCases {
            if let on = wanted[feature] { set(feature, on: on) }
        }
    }

    /// What applying `preset` sets, and to what. An opt-in feature is never among them.
    static func presetFeatures(_ preset: TellurionPreset) -> [TellurionFeature: Bool] {
        var result: [TellurionFeature: Bool] = [:]
        for feature in TellurionFeature.allCases where !optIn.contains(feature) { result[feature] = preset.features.contains(feature) }
        return result
    }

    /// The preset matching the current switches, if any.
    var preset: TellurionPreset? {
        let on = Set(TellurionFeature.allCases.filter(Self.isOn)).subtracting(Self.optIn)
        return TellurionPreset.allCases.first { $0.features.subtracting(Self.optIn) == on }
    }

    static var motion: TellurionMotionLevel {
        TellurionMotionLevel(rawValue: UserDefaults.standard.string(forKey: motionKey) ?? "") ?? .full
    }

    var motion: TellurionMotionLevel {
        get { Self.motion }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.motionKey)
        }
    }

    /// Mirrors the switches the hooks need into files. Called at launch and on every change.
    static func writeFlags() {
        for (feature, name) in [(TellurionFeature.localhost, "localhost-off"), (.sharedMemory, "shared-memory-off"),
                                (.agentCommand, "agent-command-off")] {
            setFlag(name, on: !isOn(feature))
        }
        // The rules the hooks apply are there only while the feature is on.
        FlightRules.publish()
    }

    private static let log = StoredFile.logger("Settings")

    /// A flag file in `flagsFolder`, there or not: how the hooks and `tellurion doctor` read a
    /// switch without asking the app.
    static func setFlag(_ name: String, on: Bool, in folder: URL = flagsFolder) {
        let flag = folder.appendingPathComponent(name)
        if on {
            StoredFile.write(Data(), to: flag, what: "the \(name) flag", log: log)
        } else {
            StoredFile.remove(flag, what: "the \(name) flag", log: log)
        }
    }

    /// The only features whose switch starts or stops something by itself.
    static let clocked: Set<TellurionFeature> = [.scheduled, .dreams]

    /// What a feature does by the clock starts and stops with its switch, not at the next launch.
    /// Called once the switch is set: that's what the clocks look at.
    private static func setClock(of feature: TellurionFeature, on: Bool) {
        guard clocked.contains(feature) else { return }
        switch feature {
        case .scheduled: ScheduledTasks.shared.start()
        case .dreams where on: DreamMode.shared.start()
        default: break
        }
    }

    /// Closes whatever a feature has open when it's turned off.
    private static func close(_ feature: TellurionFeature) {
        switch feature {
        case .editor:
            for controller in TerminalWindows.all where EditorPanel.shared.isVisible(controller) {
                EditorPanel.shared.toggle(from: controller)
            }
        case .visualFix:
            for controller in TerminalWindows.all where VisualFixPanel.shared.isVisible(controller) {
                VisualFixPanel.shared.toggle(controller)
            }
        case .commandHistory:
            for controller in TerminalWindows.all where CommandBlocksPanel.shared.isVisible(controller) {
                CommandBlocksPanel.shared.toggle(controller)
            }
        case .missionControl:
            AgentToolWindows.close(id: MissionControl.windowID)
        case .experiments:
            ExperimentLab.shared.quitting()
            AgentToolWindows.close(id: ExperimentWindow.windowID)
        case .proofs:
            ProofsModel.shared.turnedOff()
            AgentToolWindows.close(id: Proofs.windowID)
        case .dreams:
            DreamMode.shared.turnedOff()
            AgentToolWindows.close(id: DreamWindow.windowID)
        case .studio:
            Task { @MainActor in Studio.shared.turnedOff() }
            AgentToolWindows.close(id: StudioWindow.windowID)
        case .modelLab:
            ModelLab.shared.quitting()
            AgentToolWindows.close(id: ModelLabWindow.windowID)
        case .nightShift:
            NightShiftRunner.shared.stop()
            AgentToolWindows.close(id: NightShiftWindow.windowID)
        case .orchestrator:
            ClassicOrchestrators.shared.turnedOff()
        case .background:
            AgentToolWindows.close(id: Housekeeping.windowID)
        case .localhost:
            AgentToolWindows.close(id: LocalhostSessions.windowID)
        case .review:
            AgentToolWindows.close(id: ReviewInbox.windowID)
            ReviewPane.shared.closeAll()
            // Its pictures belong to reviews.
            ProofOfWork.shared.turnedOff()
        case .proof:
            ProofOfWork.shared.turnedOff()
        case .checks:
            AgentToolWindows.close(id: ProjectChecks.windowID)
            AgentToolWindows.close(id: ProjectCheckLog.windowID)
        case .activity:
            AgentToolWindows.close(id: ActivityDashboard.windowID)
        case .sessionSearch:
            AgentToolWindows.close(id: SessionSearch.windowID)
        case .ports:
            PortsMonitor.shared.dismissConflict()
        case .memory:
            AgentToolWindows.close(id: "memory")
        case .skills:
            AgentToolWindows.close(id: SkillsWindow.windowID)
        case .environment:
            AgentToolWindows.close(id: EnvironmentWindow.windowID)
        case .phone:
            AgentToolWindows.close(id: PhoneSetup.windowID)
            if PhoneServer.shared.running { PhoneServer.shared.turnOff() }
        case .localModels:
            AgentToolWindows.close(id: LocalModelsWindow.windowID)
        case .ink:
            for board in BoardController.all where board.model.tool == .pen || board.model.tool == .eraser { board.model.tool = .select }
        case .webTiles:
            for board in BoardController.all where board.model.tool == .web { board.model.tool = .select }
        case .documents:
            for board in BoardController.all { board.model.showDocuments = false }
        case .missionMap:
            for board in BoardController.all { board.model.showMissionMap = false }
        case .accounts:
            for board in BoardController.all { board.model.showAccounts = false }
        case .budgets:
            AgentToolWindows.close(id: BudgetsWindow.windowID)
        case .flightRules:
            AgentToolWindows.close(id: FlightRulesWindow.windowID)
        case .glasses:
            GlassesServer.shared.turnedOff()
        case .scheduled:
            ScheduledTasks.shared.turnedOff()
        case .inbox:
            IssueInbox.shared.turnedOff()
        case .simulator:
            SimulatorPane.shared.closeAll()
        case .pentest:
            AgentToolWindows.close(id: ArtexPentestWindow.windowID)
            Task { @MainActor in ArtexPentestModel.shared.turnedOff() }
        case .decepticon:
            AgentToolWindows.close(id: DecepticonWindow.windowID)
            Task { @MainActor in DecepticonWorkspace.shared.turnedOff() }
        case .journal:
            AgentToolWindows.close(id: JournalWindow.windowID)
        case .webTool:
            WebToolModel.shared.turnedOff()
            AgentToolWindows.close(id: WebTool.windowID)
        case .races, .undo, .usage, .git, .sharedMemory, .menuBar, .diagrams, .conflicts, .media, .smallJobs, .agentCommand:
            break
        }
    }
}
#endif
