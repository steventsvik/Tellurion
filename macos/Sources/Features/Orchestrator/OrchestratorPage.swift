#if os(macOS)
import AppKit
import SwiftUI

/// The Orchestrator page: every open project down the left with how its orchestrator stands,
/// and for the one picked, a map of the orchestrator and the agents it manages above the
/// conversation you command it in.
struct OrchestratorPage: View {
    let owner: TerminalController
    @ObservedObject private var all = ClassicOrchestrators.shared
    @State private var projects: [OrchestratorProject] = []
    @State private var selected: String?
    @State private var orchestrator: ClassicOrchestrator?

    var body: some View {
        HStack(spacing: 0) {
            projectsColumn.frame(width: 220)
            Rectangle().fill(Tellurion.line).frame(width: 1)
            if let orchestrator {
                VStack(spacing: 0) {
                    OrchestratorMap(orchestrator: orchestrator, brain: orchestrator.brain)
                    Rectangle().fill(Tellurion.line).frame(height: 1)
                    ClassicOrchestratorView(orchestrator: orchestrator, brain: orchestrator.brain, embedded: true)
                }
                .id(orchestrator.root)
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
                        OrchestratorProjectRow(project: project, selected: project.root == selected) { pick(project.root) }
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tellurion.panel.opacity(0.4))
    }

    /// Opens the project's orchestrator (it's made the first time, as its window makes it).
    private func pick(_ root: String) {
        selected = root
        let tab = OrchestratorProject.tabs(in: root, of: all).first ?? owner
        orchestrator = all.open(root: root, from: tab)
        refresh()
    }

    private func refresh() {
        let next = OrchestratorProject.all(all, including: selected)
        if next != projects { projects = next }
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
    var id: String { root }

    /// The open tabs working in `root`.
    static func tabs(in root: String, of all: ClassicOrchestrators) -> [TerminalController] {
        TerminalWindows.all.compactMap { $0 as? TerminalController }.filter { all.root(for: $0) == root }
    }

    /// Every project with an open tab or an orchestrator, by name; `keep` stays listed even
    /// after its last tab closes, while it's the one on show.
    static func all(_ all: ClassicOrchestrators, including keep: String?) -> [OrchestratorProject] {
        var roots = Set(TerminalWindows.all.compactMap { $0 as? TerminalController }.map { all.root(for: $0) })
        roots.formUnion(all.list.map(\.root))
        if let keep { roots.insert(keep) }
        return roots.map { root in
            let status = all.orchestrator(root: root)?.status
            return OrchestratorProject(root: root, name: ProjectPath.displayName(root), wired: status?.wired ?? 0,
                                       line: line(status), tone: needsYou(status) ? .needsYou : status?.tone ?? .idle)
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

/// The orchestrator at the top, a line down to each agent it manages, and a place to add one.
/// Still: it's redrawn when an agent's state changes, never on a clock of its own.
struct OrchestratorMap: View {
    @ObservedObject var orchestrator: ClassicOrchestrator
    @ObservedObject var brain: OrchestratorBrain
    @State private var agents: [OrchestratorMapAgent] = []
    @State private var choices: [OrchestratorWireGroup] = []
    @State private var status = OrchestratorStatus()

    private static let cardWidth: CGFloat = 212
    private static let gap: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            node.padding(.top, 16)
            // The stem from the orchestrator down to the line its agents hang from.
            Rectangle().fill(Tellurion.lineStrong).frame(width: 1, height: 14)
            GeometryReader { geometry in
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(agents.enumerated()), id: \.element.id) { index, agent in
                        branch(first: index == 0, last: false, lit: agent.needsYou) {
                            OrchestratorMapCard(agent: agent,
                                                focus: { focus(agent.id) },
                                                role: { OrchestratorRoleMenu.popUp(current: agent.role) { orchestrator.setRole($0, for: agent.id) } },
                                                unwire: { orchestrator.unwire(agent.id) })
                        }
                    }
                    branch(first: agents.isEmpty, last: true, lit: false) { addCard }
                }
                .padding(.horizontal, 16)
                // Centered under the orchestrator while it fits; scrolls sideways when it doesn't.
                .frame(minWidth: geometry.size.width)
              }
            }
            .frame(height: 13 + OrchestratorMapCard.height)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
        .onAppear(perform: refresh)
        .onReceive(VerticalTabsTicker.shared.publisher) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsAgents.didChange)) { _ in refresh() }
        .onChange(of: orchestrator.team) { _ in refresh() }
        .onChange(of: brain.running) { _ in refresh() }
        .onChange(of: brain.busy) { _ in refresh() }
    }

    /// The orchestrator itself: the project, its goal and where it stands.
    private var node: some View {
        HStack(spacing: 12) {
            BoardAssistantOrb(busy: brain.busy, listening: false).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(verbatim: orchestrator.projectName)
                        .font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                    HStack(spacing: 5) {
                        let waiting = OrchestratorProject.needsYou(status)
                        if waiting { Circle().fill(Tellurion.gold).frame(width: 5, height: 5) }
                        Text(OrchestratorProject.line(status)).font(Tellurion.font(.caption))
                            .foregroundColor(waiting ? Tellurion.gold : Tellurion.muted).lineLimit(1)
                    }
                }
                Text(verbatim: orchestrator.team.goal ?? "No goal yet. Give it a command below.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(orchestrator.team.goal == nil ? Tellurion.dim : Tellurion.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.lineStrong, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    /// A card hanging from the line: half the line to each side (none past the ends), and a drop.
    private func branch<Card: View>(first: Bool, last: Bool, lit: Bool, @ViewBuilder card: () -> Card) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Rectangle().fill(first ? Color.clear : Tellurion.lineStrong).frame(height: 1)
                Rectangle().fill(last ? Color.clear : Tellurion.lineStrong).frame(height: 1)
            }
            Rectangle().fill(lit ? Tellurion.gold : Tellurion.lineStrong).frame(width: 1, height: 12)
            card().frame(width: Self.cardWidth).padding(.horizontal, Self.gap / 2)
        }
        .frame(width: Self.cardWidth + Self.gap)
    }

    /// Where the next agent goes: start a fresh one, or wire a tab that's already open.
    /// (A SwiftUI menu drops its label's drawing on macOS, so this pops up an NSMenu.)
    private var addCard: some View {
        Button(action: popUpAdd) {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                Text(agents.isEmpty ? "Add the first agent" : "Add an agent").font(Tellurion.font(.label))
            }
            .foregroundColor(Tellurion.muted)
            .frame(width: Self.cardWidth, height: OrchestratorMapCard.height)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                .strokeBorder(Tellurion.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Start an agent wired to this orchestrator, or wire a tab you already have")
    }

    /// A menu's section title: a disabled item (section headers need a newer macOS).
    private static func heading(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func popUpAdd() {
        let menu = NSMenu()
        menu.addItem(Self.heading("Start in a new tab"))
        for agent in brain.installed {
            menu.addItem(ClosureMenuItem(agent.kind.displayName, image: nil) {
                _ = orchestrator.spawnWired(agent, role: nil, task: nil, folder: nil, for: orchestrator.id)
            })
        }
        menu.addItem(ClosureMenuItem("Terminal", image: nil) {
            _ = orchestrator.spawnWired(nil, role: nil, task: nil, folder: nil, for: orchestrator.id)
        })
        for group in choices {
            menu.addItem(.separator())
            menu.addItem(Self.heading("Wire from \(group.name)"))
            if group.agents.count > 1 {
                menu.addItem(ClosureMenuItem("All \(group.agents.count) agents", image: nil) { orchestrator.wire(group.agents) })
            }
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

/// An agent on the map: who it is, what it's for, what it's at. Click to go to its terminal.
private struct OrchestratorMapCard: View {
    let agent: OrchestratorMapAgent
    let focus: () -> Void
    let role: () -> Void
    let unwire: () -> Void
    @State private var hovering = false

    static let height: CGFloat = 104

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AgentSprite(kind: agent.kind, pixel: 1.5).frame(width: 20, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: agent.name).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                    Text(verbatim: agent.detail).font(Tellurion.font(.micro)).foregroundColor(Tellurion.muted).lineLimit(1)
                }
                Spacer(minLength: 2)
                if hovering {
                    HStack(spacing: 0) {
                        cardButton("person.text.rectangle", help: "Role…", action: role)
                        cardButton("xmark", help: "Unwire: it keeps running, the orchestrator stops managing it", action: unwire)
                    }
                } else if let since = agent.since {
                    Text(OrchestratorMapCard.elapsed(since)).font(Tellurion.font(.micro)).monospacedDigit().foregroundColor(Tellurion.muted)
                }
            }
            Text(verbatim: agent.task ?? "No task yet")
                .font(Tellurion.font(.label))
                .foregroundColor(agent.task == nil ? Tellurion.dim : Tellurion.text.opacity(0.9))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                TaskStateMark(badge: agent.activity?.badge ?? .none, palette: .fallback)
                Text(verbatim: agent.now ?? "At its prompt")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(agent.needsYou ? Tellurion.gold : Tellurion.muted)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(height: Self.height)
        .background(shape.fill(hovering ? Tellurion.raised : Tellurion.panel))
        .overlay(shape.strokeBorder(agent.needsYou ? Tellurion.gold.opacity(0.7) : Tellurion.lineStrong, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: focus)
        .onHover { hovering = $0 }
        .help("Go to \(agent.name)'s terminal")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func cardButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .medium)).foregroundColor(Tellurion.muted)
                .frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    static func elapsed(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "\(max(1, seconds))s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }
}
#endif
