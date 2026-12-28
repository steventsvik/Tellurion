#if os(macOS)
import AppKit
import SwiftUI

/// The Orchestrator page: every open project down the left with how its orchestrator stands,
/// and for the one picked, a diagram of its setup (you, the orchestrator and how it's set, the
/// agents it manages and the tabs it doesn't) beside the conversation you command it in.
struct OrchestratorPage: View {
    let owner: TerminalController
    @ObservedObject private var all = ClassicOrchestrators.shared
    @State private var projects: [OrchestratorProject] = []
    @State private var selected: String?
    @State private var orchestrator: ClassicOrchestrator?

    var body: some View {
        HStack(spacing: 0) {
            projectsColumn.frame(width: 190)
            Rectangle().fill(Tellurion.line).frame(width: 1)
            if let orchestrator {
                HStack(spacing: 0) {
                    OrchestratorMap(orchestrator: orchestrator, brain: orchestrator.brain)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    Rectangle().fill(Tellurion.line).frame(width: 1)
                    ClassicOrchestratorView(orchestrator: orchestrator, brain: orchestrator.brain, embedded: true)
                        .frame(width: 340)
                }
                .id(orchestrator.id)
            } else if let selected {
                OrchestratorNone(root: selected, saved: all.has(root: selected)) { setUp(selected) }
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            refresh()
            pick(selected ?? all.root(for: owner))
        }
        .onReceive(VerticalTabsTicker.shared.publisher) { refresh() }
        .onReceive(all.pulses) { refresh() }
    }

    private var projectsColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Projects")
                .font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                .padding(.horizontal, 14).frame(height: 34)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(projects) { project in
                        OrchestratorProjectRow(project: project, selected: project.root == selected,
                                               remove: { OrchestratorRemoval.ask(root: project.root, wired: project.wired) },
                                               action: { pick(project.root) })
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tellurion.panel.opacity(0.4))
    }

    /// Shows the project's orchestrator, if one is open. Looking at a project neither makes one
    /// nor opens a saved one, since both take on every agent there: that takes a button.
    private func pick(_ root: String) {
        selected = root
        if let orchestrator = all.orchestrator(root: root) {
            orchestrator.origin = OrchestratorProject.tabs(in: root, of: all).first ?? owner
        }
        refresh()
    }

    /// Opens the project's orchestrator as it was saved, or makes one. Asked for by a button.
    private func setUp(_ root: String) {
        let tab = OrchestratorProject.tabs(in: root, of: all).first ?? owner
        orchestrator = all.open(root: root, from: tab)
        refresh()
    }

    private func refresh() {
        let next = OrchestratorProject.all(all, including: selected)
        if next != projects { projects = next }
        // Removed, or made by a command from the sidebar, while its project is on show.
        let now = selected.flatMap { all.orchestrator(root: $0) }
        if now !== orchestrator { orchestrator = now }
    }
}

/// A project as the page lists it: where its orchestrator stands, in a line.
struct OrchestratorProject: Identifiable, Equatable {
    let root: String
    let name: String
    /// Agents wired to its orchestrator; 0 when it has none (or no orchestrator yet).
    let wired: Int
    let line: String
    let tone: OrchestratorStatus.Tone
    /// It has an orchestrator, so there's one to remove.
    var hasOrchestrator = false
    var id: String { root }

    /// The open tabs working in `root`.
    static func tabs(in root: String, of all: ClassicOrchestrators) -> [TerminalController] {
        TerminalWindows.all.compactMap { $0 as? TerminalController }.filter { all.root(for: $0) == root }
    }

    /// Every project with an open tab or an orchestrator, by name; `keep` stays listed even
    /// after its last tab closes, while it's the one on show.
    static func all(_ all: ClassicOrchestrators, including keep: String?) -> [OrchestratorProject] {
        let open = TerminalWindows.all.compactMap { $0 as? TerminalController }.map { all.root(for: $0) }
        return list(all, open: open, including: keep)
    }

    /// The same for the folders with an open tab (`open`). An orchestrator that's only in the
    /// file is listed too: this is where it's opened again, or removed.
    static func list(_ all: ClassicOrchestrators, open: [String], including keep: String?) -> [OrchestratorProject] {
        var roots = all.knownRoots.union(open)
        if let keep { roots.insert(keep) }
        return roots.map { root in
            let status = all.orchestrator(root: root)?.status
            let kept = status == nil && all.has(root: root)
            return OrchestratorProject(root: root, name: ProjectPath.title(root), wired: status?.wired ?? 0,
                                       line: kept ? (open.contains(root) ? "Saved, not open" : "Saved, no terminals open") : line(status), tone: needsYou(status) ? .needsYou : status?.tone ?? .idle,
                                       hasOrchestrator: kept || status != nil)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// While it runs a command, the orchestrator's own line; otherwise what its agents are at,
    /// so a project never reads "Idle" with an agent waiting on you.
    static func line(_ status: OrchestratorStatus?) -> String {
        guard let status else { return "No orchestrator yet" }
        if status.running || status.busy { return status.line }
        if status.wired == 0 { return "No agents wired" }
        var parts: [String] = []
        if !status.needPermission.isEmpty { parts.append(status.needPermission.count == 1 ? "1 needs you" : "\(status.needPermission.count) need you") }
        if status.working > 0 { parts.append("\(status.working) working") }
        return parts.isEmpty ? status.line : parts.joined(separator: " · ")
    }

    static func needsYou(_ status: OrchestratorStatus?) -> Bool {
        guard let status else { return false }
        return status.tone == .needsYou || !status.needPermission.isEmpty
    }
}

private struct OrchestratorProjectRow: View {
    let project: OrchestratorProject
    let selected: Bool
    let remove: () -> Void
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: project.name)
                        .font(Tellurion.font(.body, weight: selected ? .semibold : .medium))
                        .foregroundColor(Tellurion.text.opacity(selected ? 1 : 0.9))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if project.wired > 0 {
                        Text("\(project.wired)").font(Tellurion.font(.caption)).monospacedDigit().foregroundColor(Tellurion.muted)
                            .help(project.wired == 1 ? "1 agent wired" : "\(project.wired) agents wired")
                    }
                }
                HStack(spacing: 5) {
                    if project.tone == .needsYou { Circle().fill(Tellurion.gold).frame(width: 5, height: 5) }
                    Text(verbatim: project.line)
                        .font(Tellurion.font(.caption))
                        .foregroundColor(project.tone == .needsYou ? Tellurion.gold : Tellurion.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                .fill(selected ? Tellurion.raised.opacity(0.7) : hovering ? Tellurion.text.opacity(0.05) : .clear))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                .strokeBorder(selected ? Tellurion.lineStrong : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help((project.root as NSString).abbreviatingWithTildeInPath)
        .contextMenu {
            Button("Remove Orchestrator…", action: remove).disabled(!project.hasOrchestrator)
        }
    }
}

/// A project whose orchestrator isn't open: what one would do and the way to have one, or for a
/// saved one, the ways to open it again or remove it.
private struct OrchestratorNone: View {
    let root: String
    let saved: Bool
    let setUp: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(verbatim: saved ? "The orchestrator for \(ProjectPath.title(root)) isn't open" : "No orchestrator for \(ProjectPath.title(root))").font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
            Text(saved ? "Its goal and settings are saved from before. Opening it takes on the agents already in this folder."
                 : "It hands work to the agents in this folder and reads their answers. Setting one up takes on the agents already here.")
                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
            HStack(spacing: 8) {
                Button(saved ? "Open Orchestrator" : "Set Up Orchestrator", action: setUp).buttonStyle(TellurionButtonStyle())
                if saved {
                    Button("Remove…") { OrchestratorRemoval.ask(root: root, wired: 0) }.buttonStyle(TellurionButtonStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A project's orchestrator in a window of its own, or the way to set one up.
struct OrchestratorWindowView: View {
    let root: String
    weak var tab: TerminalController?
    @ObservedObject private var all = ClassicOrchestrators.shared

    var body: some View {
        if let orchestrator = all.orchestrator(root: root) {
            ClassicOrchestratorView(orchestrator: orchestrator, brain: orchestrator.brain).id(orchestrator.id)
        } else {
            OrchestratorNone(root: root, saved: all.has(root: root)) { all.open(root: root, from: tab) }
        }
    }
}

/// Asks before a project's orchestrator is removed.
enum OrchestratorRemoval {
    /// What the question says will happen to the terminals.
    static func explanation(wired: Int) -> String {
        let agents = wired == 0 ? "No terminal is closed."
            : wired == 1 ? "Its agent keeps running in its tab." : "Its \(wired) agents keep running in their tabs."
        return agents + " The orchestrator stops, and its goal, roles and settings for this folder are forgotten."
    }

    static func ask(root: String, wired: Int) {
        let alert = NSAlert()
        alert.messageText = "Remove the orchestrator for \(ProjectPath.title(root))?"
        alert.informativeText = explanation(wired: wired)
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            ClassicOrchestrators.shared.remove(root: root)
        }
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

// MARK: - The map

/// One agent as the map shows it.
struct OrchestratorMapAgent: Identifiable, Equatable {
    let id: UUID
    let name: String
    let kind: VerticalTabAgentKind?
    let role: String?
    let activity: VerticalTabAgentActivity?
    /// What it's for, and what it's at.
    let task: String?
    let now: String?
    let since: Date?

    var needsYou: Bool { activity == .needsPermission || activity == .needsInput }

    /// The line under the name: its kind and its role.
    var detail: String {
        // A tab named after its agent doesn't say the agent's name twice.
        let kindName = kind?.displayName ?? "Terminal"
        let parts = [name.hasPrefix(kindName) ? nil : kindName, role].compactMap { $0 }
        return parts.isEmpty ? "No role" : parts.joined(separator: " · ")
    }

    static func now(_ info: VerticalTabAgentInfo?) -> String? {
        guard let info else { return nil }
        if let detail = info.detail, !detail.isEmpty { return detail }
        if info.activity == .working, let action = info.lastAction, !action.isEmpty { return action }
        switch info.activity {
        case .ready: return "Waiting for a prompt"
        case .working: return "Thinking"
        case .needsPermission: return "Asking for permission"
        case .needsInput: return "Asking a question"
        case .done: return "Finished"
        case .failed: return "Stopped on an error"
        }
    }
}

/// The setup as a diagram, top to bottom: you and your goal, the orchestrator with how it's
/// set, then a branch to every agent it manages, to the project's tabs it doesn't, and to a
/// place to add one. Still: redrawn when an agent's state changes, never on a clock of its own.
struct OrchestratorMap: View {
    @ObservedObject var orchestrator: ClassicOrchestrator
    @ObservedObject var brain: OrchestratorBrain
    @State private var agents: [OrchestratorMapAgent] = []
    @State private var choices: [OrchestratorWireGroup] = []
    @State private var status = OrchestratorStatus()
    @State private var showsControls = false
    /// When an agent was last let go here. Its Manage button can come up right where Stop
    /// managing was, and a double-click mustn't take it straight on again.
    @State private var letGo = Date.distantPast

    /// The project's own tabs that aren't managed.
    private var loose: [OrchestratorWireChoice] { choices.first { $0.id == orchestrator.root }?.choices ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                you
                link("Your commands")
                node
                link(agents.isEmpty ? "Manages no agents yet"
                     : agents.count == 1 ? "Hands work to 1 agent and reads its answers"
                     : "Hands work to \(agents.count) agents and reads their answers")
                ForEach(agents) { agent in
                    OrchestratorBranch(last: false, dashed: false, lit: agent.needsYou) {
                        OrchestratorAgentRow(agent: agent,
                                             focus: { focus(agent.id) },
                                             role: { OrchestratorRoleMenu.popUp(current: agent.role) { orchestrator.setRole($0, for: agent.id) } },
                                             unwire: {
                                                 letGo = Date()
                                                 orchestrator.unwire(agent.id)
                                             })
                    }
                }
                ForEach(loose) { choice in
                    OrchestratorBranch(last: false, dashed: true, lit: false) {
                        OrchestratorLooseRow(choice: choice) {
                            guard Date().timeIntervalSince(letGo) > max(0.5, NSEvent.doubleClickInterval) else { return }
                            orchestrator.wire([choice.id])
                        }
                    }
                }
                OrchestratorBranch(last: true, dashed: true, lit: false) { addRow }
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onAppear(perform: refresh)
        .onReceive(VerticalTabsTicker.shared.publisher) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsAgents.didChange)) { _ in refresh() }
        .onChange(of: orchestrator.team) { _ in refresh() }
        .onChange(of: brain.running) { _ in refresh() }
        .onChange(of: brain.busy) { _ in refresh() }
    }

    // MARK: You

    private var you: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.fill").font(.system(size: 11)).foregroundColor(Tellurion.muted)
                .frame(width: 26, height: 26)
                .background(Circle().strokeBorder(Tellurion.lineStrong, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text("You").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                Text(verbatim: orchestrator.team.goal.map { "Goal: " + $0 } ?? "No goal yet. Type a command in the conversation.")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(orchestrator.team.goal == nil ? Tellurion.dim : Tellurion.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 1)
        .accessibilityElement(children: .combine)
    }

    /// The line from one part down to the next, saying what travels along it.
    private func link(_ words: String) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(Tellurion.lineStrong).frame(width: 1, height: 26).padding(.leading, OrchestratorTrunk.x)
            Text(words).font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
        }
        .accessibilityHidden(true)
    }

    // MARK: The orchestrator

    private var node: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        let waiting = OrchestratorProject.needsYou(status)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                OrchestratorOrb(busy: brain.busy, listening: false).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Orchestrator").font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                    Text(verbatim: ProjectPath.title(orchestrator.root)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    if waiting { Circle().fill(Tellurion.gold).frame(width: 5, height: 5) }
                    Text(OrchestratorProject.line(status)).font(Tellurion.font(.caption))
                        .foregroundColor(waiting ? Tellurion.gold : Tellurion.muted).lineLimit(1)
                }
            }
            Rectangle().fill(Tellurion.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 6) {
                fact("Thinks with", thinksWith, warn: brain.engines?.isEmpty == true)
                fact("Works for", "Up to \(brain.limit) turns on each command")
                fact("May start", mayStart)
                fact("Before acting", orchestrator.team.controls?.reviewsPlan == true ? "Shows you a plan to approve" : "Starts right away")
            }
            HStack(spacing: 8) {
                Button("Change Setup…") { showsControls.toggle() }
                    .buttonStyle(TellurionButtonStyle())
                    .disabled(brain.engines?.isEmpty != false)
                    .popover(isPresented: $showsControls, arrowEdge: .bottom) {
                        OrchestratorControlsPanel(brain: brain, controls: orchestrator.team.controls,
                                                  setEngine: { orchestrator.setEngine($0) },
                                                  change: { orchestrator.setControls($0) })
                    }
                Menu("Turns") {
                    ForEach(ClassicOrchestratorRecord.turnChoices, id: \.self) { count in
                        Button {
                            orchestrator.setTurns(count)
                        } label: {
                            if brain.limit == count { Label("Up to \(count)", systemImage: "checkmark") } else { Text("Up to \(count)") }
                        }
                    }
                }
                .fixedSize()
                .help("How many turns it takes on its own per command")
                Button("Remove…") { OrchestratorRemoval.ask(root: orchestrator.root, wired: agents.count) }
                    .buttonStyle(TellurionButtonStyle())
                    .help("Remove this orchestrator. Its agents keep running")
            }
        }
        .padding(12)
        .background(shape.fill(Tellurion.raised.opacity(0.7)))
        .overlay(shape.strokeBorder(waiting ? Tellurion.gold.opacity(0.7) : Tellurion.lineStrong, lineWidth: 1))
    }

    private func fact(_ name: String, _ value: String, warn: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).frame(width: 84, alignment: .leading)
            Text(verbatim: value).font(Tellurion.font(.label)).foregroundColor(warn ? Tellurion.warn : Tellurion.text.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var thinksWith: String {
        guard let engines = brain.engines else { return "Looking for Claude Code and Codex…" }
        guard !engines.isEmpty, let engine = brain.engine else { return "Nothing yet: install Claude Code or Codex" }
        let model = OrchestratorModels.title(orchestrator.team.controls?.model(for: engine), engine: engine, codex: brain.codexModels)
        return "Your own \(engine.title), on \(model)"
    }

    private var mayStart: String {
        OrchestratorMap.mayStart(installed: brain.installed.map { (name: $0.kind.displayName, binary: $0.binary) },
                                 controls: orchestrator.team.controls)
    }

    /// What it may start by itself, in words.
    static func mayStart(installed: [(name: String, binary: String)], controls: OrchestratorControls?) -> String {
        guard let controls, controls.starts != nil else { return "Any installed agent, or a terminal, by itself" }
        var names = installed.filter { controls.mayStart($0.binary) }.map(\.name)
        if controls.mayStart(OrchestratorControls.shell) { names.append("a terminal") }
        return names.isEmpty ? "Nothing by itself: it only uses the agents below" : names.joined(separator: ", ") + ", by itself"
    }

    // MARK: Adding

    /// Where the next agent goes: start a fresh one, or wire a tab from another project.
    private var addRow: some View {
        Button(action: popUpAdd) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                Text(agents.isEmpty ? "Add the first agent" : "Add an agent").font(Tellurion.font(.label, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundColor(Tellurion.muted)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                .strokeBorder(Tellurion.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Start an agent this orchestrator manages, in a new tab, or have it manage a tab you already have")
    }

    /// A menu's section title: a disabled item (section headers need a newer macOS).
    private static func heading(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func popUpAdd() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(Self.heading("Start in a new tab"))
        for agent in brain.installed {
            menu.addItem(ClosureMenuItem(agent.kind.displayName, image: nil) {
                _ = orchestrator.spawnWired(agent, role: nil, task: nil, folder: nil, for: orchestrator.id)
            })
        }
        menu.addItem(ClosureMenuItem("Terminal", image: nil) {
            _ = orchestrator.spawnWired(nil, role: nil, task: nil, folder: nil, for: orchestrator.id)
        })
        for group in choices where group.id != orchestrator.root {
            menu.addItem(.separator())
            menu.addItem(Self.heading("Manage a tab from \(group.name)"))
            for choice in group.choices {
                menu.addItem(ClosureMenuItem(choice.detail.map { "\(choice.label) · \($0)" } ?? choice.label, image: nil) {
                    orchestrator.wire([choice.id])
                })
            }
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func focus(_ pane: UUID) {
        guard let surface = orchestrator.surface(of: pane) else { return }
        TerminalWindows.show(surface)
    }

    private func refresh() {
        ClassicOrchestrators.shared.prune()
        let next = orchestrator.labels().map { entry -> OrchestratorMapAgent in
            let info = orchestrator.agentInfo(entry.pane)
            return OrchestratorMapAgent(id: entry.pane, name: entry.label, kind: info?.kind, role: orchestrator.role(of: entry.pane),
                                        activity: info?.activity, task: info?.task, now: OrchestratorMapAgent.now(info),
                                        since: info.flatMap { $0.activity == .ready ? nil : $0.since })
        }
        if next != agents { agents = next }
        let wirable = ClassicOrchestrators.shared.wireChoices(for: orchestrator)
        if wirable != choices { choices = wirable }
        let now = orchestrator.status
        if now != status { status = now }
    }
}

/// Where the diagram's trunk runs, from its leading edge.
private enum OrchestratorTrunk {
    static let x: CGFloat = 13
}

/// One branch off the trunk under the orchestrator: the trunk carries on past it unless it's
/// the last, and an elbow runs across to what hangs there. Dashed for what isn't managed.
private struct OrchestratorBranch<Content: View>: View {
    let last: Bool
    let dashed: Bool
    let lit: Bool
    @ViewBuilder let content: () -> Content

    private static var trunk: CGFloat { OrchestratorTrunk.x }
    private static var elbow: CGFloat { 22 }

    var body: some View {
        content()
            .padding(.vertical, 4)
            .padding(.leading, Self.trunk + Self.elbow + 6)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    let middle = geometry.size.height / 2
                    Path { path in
                        path.move(to: CGPoint(x: Self.trunk + 0.5, y: 0))
                        path.addLine(to: CGPoint(x: Self.trunk + 0.5, y: last ? middle : geometry.size.height))
                    }
                    .stroke(Tellurion.lineStrong, lineWidth: 1)
                    Path { path in
                        path.move(to: CGPoint(x: Self.trunk + 0.5, y: middle))
                        path.addLine(to: CGPoint(x: Self.trunk + Self.elbow, y: middle))
                    }
                    .stroke(lit ? Tellurion.gold : Tellurion.lineStrong, style: StrokeStyle(lineWidth: 1, dash: dashed ? [3, 3] : []))
                }
            }
    }
}

/// A managed agent: who it is and its role, what it's for, what it's at. Clicking that goes to
/// its terminal. The button to stop managing it has a side of its own, always there: when a row
/// goes, the next one moves up under the pointer, and a click meant for its button must never
/// open its terminal instead.
private struct OrchestratorAgentRow: View {
    let agent: OrchestratorMapAgent
    let focus: () -> Void
    let role: () -> Void
    let unwire: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        HStack(alignment: .top, spacing: 0) {
            about
                .padding([.vertical, .leading], 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: focus)
                .help("Go to \(agent.name)'s terminal")
            VStack(alignment: .trailing, spacing: 4) {
                Button(action: unwire) {
                    Text("Stop managing").font(Tellurion.font(.micro))
                        .foregroundColor(hovering ? Tellurion.text : Tellurion.muted)
                        .padding(.horizontal, 8).frame(height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("It keeps running; the orchestrator stops sending it work")
                if let since = agent.since {
                    Text(OrchestratorAgentRow.elapsed(since)).font(Tellurion.font(.micro)).monospacedDigit()
                        .foregroundColor(Tellurion.muted).padding(.horizontal, 8)
                }
            }
            .padding(.vertical, 6).padding(.trailing, 4)
        }
        .background(shape.fill(hovering ? Tellurion.raised : Tellurion.panel))
        .overlay(shape.strokeBorder(agent.needsYou ? Tellurion.gold.opacity(0.7) : Tellurion.lineStrong, lineWidth: 1))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Go to Terminal", action: focus)
            Button("Stop Managing", action: unwire)
        }
        .accessibilityElement(children: .contain)
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                AgentSprite(kind: agent.kind, pixel: 1.5).frame(width: 20, height: 16)
                Text(verbatim: agent.name).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                Button(action: role) {
                    Text(verbatim: agent.role ?? "Set a role")
                        .font(Tellurion.font(.micro, weight: .medium))
                        .foregroundColor(agent.role == nil ? Tellurion.dim : Tellurion.text.opacity(0.85))
                        .padding(.horizontal, 6).frame(height: 17)
                        .background(Capsule().strokeBorder(Tellurion.lineStrong, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("What this agent does for the orchestrator. Click to change.")
            }
            Text(verbatim: agent.task ?? "No task yet")
                .font(Tellurion.font(.label))
                .foregroundColor(agent.task == nil ? Tellurion.dim : Tellurion.text.opacity(0.9))
                .lineLimit(2)
            HStack(spacing: 5) {
                TaskStateMark(badge: agent.activity?.badge ?? .none, palette: .fallback)
                Text(verbatim: agent.now ?? "At its prompt")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(agent.needsYou ? Tellurion.gold : Tellurion.muted)
                    .lineLimit(1)
            }
        }
    }

    static func elapsed(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "\(max(1, seconds))s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }
}

/// A tab in the project the orchestrator doesn't manage, with the way to change that.
private struct OrchestratorLooseRow: View {
    let choice: OrchestratorWireChoice
    let manage: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: choice.isAgent ? "sparkle" : "terminal").font(.system(size: 10, weight: .medium))
                .foregroundColor(Tellurion.dim).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: choice.label).font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.muted).lineLimit(1)
                Text(verbatim: [choice.detail, "Not managed"].compactMap { $0 }.joined(separator: " · "))
                    .font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Manage", action: manage).buttonStyle(TellurionButtonStyle())
                .help("Wire this tab to the orchestrator, so it can send it work and read its answers")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
            .strokeBorder(Tellurion.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }
}
#endif
