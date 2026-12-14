#if os(macOS)
import SwiftUI

/// The window for standing agents: all of them, or one's profile.
enum StandingAgentsWindow {
    static let windowID = "standing-agents"
    /// The agent to open on, set just before the window is shown.
    fileprivate static var opening: UUID?
    static let select = Notification.Name("com.steventsvik.ghostty-extreme.standingAgentSelect")
    /// Opens the import plan for the `AgentImports.Found` it carries.
    static let importing = Notification.Name("com.steventsvik.ghostty-extreme.standingAgentImport")
    /// Opens the form for a new agent.
    static let creating = Notification.Name("com.steventsvik.ghostty-extreme.standingAgentNew")

    static func show(folder: String?, agent: UUID? = nil) {
        guard TellurionSettings.isOn(.scheduled) else { return }
        opening = agent
        // In a window of tabs the agents are a page.
        if let tabs = SidebarPages.frontTabs, !AgentToolWindows.isOpen(windowID) {
            SidebarPages.shared.open(.agents, section: "standing", over: tabs.window)
            NotificationCenter.default.post(name: select, object: agent)
            return
        }
        AgentToolWindows.show(id: windowID, title: "Agents", size: NSSize(width: 640, height: 720)) {
            StandingAgentsView(folder: folder)
        }
        // Already open: take it to that agent.
        NotificationCenter.default.post(name: select, object: agent)
    }

    static func paletteOption(folder: String?) -> CommandOption? {
        guard TellurionSettings.isOn(.scheduled) else { return nil }
        return CommandOption(
            title: "Agents",
            description: "Standing agents: each with a name, a purpose, a schedule and a memory",
            leadingIcon: "person.2"
        ) {
            show(folder: folder)
        }
    }
}

/// The sidebar's Agents section: each standing agent with what it's for and how it stands,
/// and one line for the plain scheduled tasks. Nothing here moves or ticks.
struct StandingAgentsSection: View {
    let folder: String?
    @ObservedObject private var model = ScheduledTasks.shared
    @ObservedObject private var panes = AgentChats.shared

    var body: some View {
        let agents = model.tasks.filter(\.isAgent)
        let plain = model.tasks.filter { !$0.isAgent }
        if TellurionSettings.isOn(.scheduled), !(agents.isEmpty && plain.isEmpty) {
            VStack(alignment: .leading, spacing: 2) {
                if !plain.isEmpty {
                    Button { ScheduledWindow.show(folder: folder) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "calendar.badge.clock")
                                .font(.system(size: 11, weight: .medium)).foregroundColor(Tellurion.muted).frame(width: 24)
                            Text("Scheduled").font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                            Spacer(minLength: 4)
                            Text(Self.summary(plain)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Scheduled tasks")
                }
                if !agents.isEmpty {
                    TellurionSectionLabel("Agents") {
                        Button { StandingAgentsWindow.show(folder: folder) } label: {
                            Image(systemName: "ellipsis").font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.muted)
                                .frame(width: 18, height: 14).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Every agent: its automations, memory and runs, and New Agent")
                        .accessibilityLabel("All agents")
                    }
                    .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 2)
                    ForEach(agents) { agent in
                        let chat = model.chatSurface(for: agent.id).map { StandingAgents.chatStatus(VerticalTabsAgents.shared.info(for: $0)?.activity) }
                        let pane = panes.status(of: agent), said = panes.preview(of: agent)
                        // Its chat: in the window, or the terminal one that's open.
                        Button { model.chat(agent.id) } label: {
                            HStack(spacing: 8) {
                                AgentCharacterView(character: agent.look, pixel: 2)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(agent.name).font(Tellurion.font(.label, weight: .semibold))
                                        .foregroundColor(Tellurion.text).lineLimit(1)
                                    if let line = said?.text ?? (agent.purpose.isEmpty ? nil : agent.purpose) {
                                        Text(verbatim: line).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 4)
                                let proposes = model.proposals[agent.id] != nil && chat?.needsYou != true
                                let status = proposes ? "Proposes a schedule" : chat?.text ?? pane ?? StandingAgents.status(of: agent, runs: model.runs, said: said?.date)
                                Text(status).font(Tellurion.font(.caption))
                                    .foregroundColor(proposes || chat?.needsYou == true || status.hasSuffix("open") ? Tellurion.gold
                                                     : chat != nil || pane != nil ? Tellurion.text.opacity(0.85) : Tellurion.muted)
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(chat != nil ? "Go to your chat with \(agent.name)" : "Chat with \(agent.name)")
                        .contextMenu {
                            Button("Its Automations, Memory and Runs") { StandingAgentsWindow.show(folder: folder, agent: agent.id) }
                        }
                        .accessibilityLabel("\(agent.name): \(agent.purpose)")
                        // The sessions it started, under it.
                        ForEach(model.workers(of: agent.id)) { worker in
                            let state = StandingAgents.workerStatus(worker.surface.value.flatMap { VerticalTabsAgents.shared.info(for: $0)?.activity })
                            Button {
                                if let surface = worker.surface.value { TerminalWindows.show(surface) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.turn.down.right").font(.system(size: 8, weight: .semibold))
                                        .foregroundColor(Tellurion.muted).frame(width: 12)
                                    Text(verbatim: worker.title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.text.opacity(0.85)).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(state.text).font(Tellurion.font(.caption))
                                        .foregroundColor(state.needsYou ? Tellurion.gold : Tellurion.muted).lineLimit(1).layoutPriority(1)
                                }
                                .padding(.leading, 34).padding(.trailing, 14).padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("A session \(agent.name) started: \(worker.title)")
                            .accessibilityLabel("\(agent.name)'s worker: \(worker.title), \(state.text)")
                        }
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    /// "3 on, next 09:00".
    static func summary(_ tasks: [ScheduledTask], calendar: Calendar = .current) -> String {
        let on = tasks.filter(\.enabled)
        guard !on.isEmpty else { return "All off" }
        guard let next = on.compactMap({ $0.nextRun(calendar: calendar) }).min() else { return "\(on.count) on" }
        let parts = calendar.dateComponents([.hour, .minute], from: next)
        return String(format: "%d on, next %02d:%02d", on.count, parts.hour ?? 0, parts.minute ?? 0)
    }
}

extension StandingAgentsWindow {
    /// The agents as a page in the terminal window.
    static func page(folder: String?) -> some View { StandingAgentsView(folder: folder, page: true) }
}

private struct StandingAgentsView: View {
    let folder: String?
    /// As a page: the agents down the left, the picked one's home beside them.
    var page = false
    @ObservedObject private var model = ScheduledTasks.shared
    @State private var selected: UUID? = StandingAgentsWindow.opening
    @State private var editing: ScheduledTask?
    /// Agents in other apps on this Mac that aren't connected yet, and the one being connected.
    @State private var found: [AgentImports.Found] = []
    /// The agent whose import plan is open.
    @State private var planning: AgentImports.Found?

    private var agents: [ScheduledTask] { model.tasks.filter(\.isAgent) }

    var body: some View {
        Group { if page { wide } else { window } }
            .onAppear(perform: look)
    }

    // MARK: The page

    private var wide: some View {
        HStack(spacing: 0) {
            if !agents.isEmpty {
                roster.frame(width: 240)
                Rectangle().fill(Tellurion.line).frame(width: 1)
            }
            Group {
                if let source = planning {
                    plan(source)
                } else if let task = editing {
                    ScheduledEditor(task: task, isNew: !model.tasks.contains { $0.id == task.id }, cancel: { editing = nil }, save: { saved in
                        let fresh = !model.tasks.contains { $0.id == saved.id }
                        model.save(saved)
                        // A new agent's first chat is where it finds out what it's for.
                        if fresh { model.chat(saved.id) }
                        selected = saved.id
                        editing = nil
                    })
                } else if let agent = agents.first(where: { $0.id == selected }) {
                    StandingAgentProfile(agent: agent, wide: true, edit: { editing = $0 }, removed: { selected = nil })
                        .id(agent.id)
                } else {
                    home
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear(perform: pickFirst)
        .onChange(of: agents.map(\.id)) { _ in pickFirst() }
        .onReceive(NotificationCenter.default.publisher(for: StandingAgentsWindow.creating)) { _ in
            planning = nil
            editing = blank()
        }
        .onReceive(NotificationCenter.default.publisher(for: StandingAgentsWindow.importing)) { note in
            if let agent = note.object as? AgentImports.Found { begin(agent) }
        }
        .onReceive(NotificationCenter.default.publisher(for: StandingAgentsWindow.select)) { note in
            guard let id = note.object as? UUID else { return }
            editing = nil
            planning = nil
            selected = id
        }
    }

    /// The page always shows somebody: the one with a run open, else the first.
    private func pickFirst() {
        guard !agents.contains(where: { $0.id == selected }) else { return }
        let open = Set(model.runs.filter { $0.state == .started }.map(\.task))
        selected = (agents.first { open.contains($0.id) } ?? agents.first)?.id
    }

    /// Its chat's state while one is open, else how its runs stand.
    private func rosterStatus(_ agent: ScheduledTask) -> String {
        guard let surface = model.chatSurface(for: agent.id) else { return StandingAgents.status(of: agent, runs: model.runs) }
        return StandingAgents.chatStatus(VerticalTabsAgents.shared.info(for: surface)?.activity).text
    }

    private var roster: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(agents) { agent in
                        StandingAgentRosterRow(agent: agent, status: rosterStatus(agent),
                                               selected: editing == nil && agent.id == selected) {
                            editing = nil
                            selected = agent.id
                        }
                    }
                }
                .padding(6)
            }
            Rectangle().fill(Tellurion.line).frame(height: 1)
            Button { editing = blank() } label: {
                Label("New Agent", systemImage: "plus").font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ForEach(waiting.prefix(Self.mostOffered)) { agent in
                Button { begin(agent) } label: {
                    Label("Import \(agent.name)…", systemImage: "square.and.arrow.down").font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.muted)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Bring your \(agent.app) agent over: you see what comes and what stays behind before anything is made")
            }
            if waiting.count > Self.mostOffered {
                Menu {
                    ForEach(waiting.dropFirst(Self.mostOffered)) { agent in
                        Button("\(agent.name) (\(agent.app))") { begin(agent) }
                    }
                } label: {
                    Label("\(waiting.count - Self.mostOffered) More to Import", systemImage: "ellipsis").font(Tellurion.font(.label, weight: .medium))
                        .foregroundColor(Tellurion.muted)
                }
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 14).frame(height: 30)
            }
        }
        .background(Tellurion.panel.opacity(0.4))
    }

    // MARK: The window

    private var window: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .target, title: "Agents",
                                     subtitle: "Each has a name, a purpose and a memory. Talk to one, or give it something to do by itself")
                Spacer()
                if editing == nil {
                    if selected != nil { Button("All Agents") { selected = nil }.buttonStyle(TellurionButtonStyle()) }
                    Button("New Agent") { editing = blank() }.buttonStyle(TellurionButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let source = planning {
                plan(source)
            } else if let task = editing {
                ScheduledEditor(task: task, isNew: !model.tasks.contains { $0.id == task.id }, cancel: { editing = nil }, save: { saved in
                    let fresh = !model.tasks.contains { $0.id == saved.id }
                    model.save(saved)
                    // A new agent's first chat is where it finds out what it's for.
                    if fresh { model.chat(saved.id) }
                    selected = saved.id
                    editing = nil
                })
            } else if let agent = agents.first(where: { $0.id == selected }) {
                StandingAgentProfile(agent: agent, edit: { editing = $0 }, removed: { selected = nil })
            } else {
                home
            }
        }
        .frame(minWidth: 520, minHeight: 440)
        .onReceive(NotificationCenter.default.publisher(for: StandingAgentsWindow.creating)) { _ in
            planning = nil
            editing = blank()
        }
        .onReceive(NotificationCenter.default.publisher(for: StandingAgentsWindow.importing)) { note in
            if let agent = note.object as? AgentImports.Found { begin(agent) }
        }
        .onReceive(NotificationCenter.default.publisher(for: StandingAgentsWindow.select)) { note in
            guard let id = note.object as? UUID else { return }
            editing = nil
            planning = nil
            selected = id
        }
    }

    /// How many found agents get a button of their own; the rest are in a menu.
    private static let mostOffered = 4

    /// The agents found that have no standing agent here yet.
    private var waiting: [AgentImports.Found] { found.filter { !AgentImports.isConnected($0, in: model.tasks) } }

    private func look() {
        DispatchQueue.global(qos: .utility).async {
            let agents = AgentImports.everything(project: folder)
            DispatchQueue.main.async { found = agents }
        }
    }

    /// Opens the plan for bringing `agent` over: what comes, what stays, to look over first.
    private func begin(_ agent: AgentImports.Found) {
        editing = nil
        planning = agent
    }

    private func plan(_ source: AgentImports.Found) -> some View {
        let seed = blank()
        var draft = AgentImports.draft(source, folder: "", character: seed.look, takenNames: agents.map(\.name))
        draft.connected = source.app
        // As its maker meant it: on its own app when that is on this Mac. "Runs on" in the plan changes it.
        draft.agent = AgentImports.engine(for: source)
        return AgentImportPlanView(source: source, task: draft, cancel: { planning = nil }, done: { saved, chosen in
            planning = nil
            model.save(saved)
            selected = saved.id
            // Its voice and notes are in place before its first chat reads them.
            DispatchQueue.global(qos: .userInitiated).async {
                AgentImports.carry(source, chosen: chosen, into: saved)
                DispatchQueue.main.async { model.chat(saved.id) }
            }
        })
        .id(source.id)
    }

    private func blank() -> ScheduledTask {
        // No project and nothing to run: somebody to talk to, in a folder of its own.
        var task = ScheduledTask(name: "", folder: "", prompt: "")
        task.enabled = false
        // The first character nobody wears yet.
        let free = AgentCharacter.allCases.first { character in !agents.contains { $0.character == character.rawValue } } ?? .scout
        task.character = free.rawValue
        task.name = agents.contains { $0.name == free.name } ? "" : free.name
        return task
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if agents.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            ForEach(AgentCharacter.allCases) { AgentCharacterView(character: $0, pixel: 3) }
                        }
                        Text("No agents yet").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                            .padding(.top, 6)
                        Text("A standing agent has one job it comes back to: watching CI, triaging new issues, checking dependencies every morning. It runs on a schedule or when something happens on GitHub, starts each run knowing what its earlier runs noted, asks you when it needs a decision, and leaves a note with what it found. Each run is an ordinary session under your flight rules and budgets.")
                            .font(Tellurion.font(.body)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("New Agent") { editing = blank() }.buttonStyle(TellurionButtonStyle(prominent: true))
                            ForEach(waiting.prefix(2)) { agent in
                                Button("Import \(agent.name)…") { begin(agent) }.buttonStyle(TellurionButtonStyle())
                                    .help("Bring your \(agent.app) agent over: you see what comes and what stays behind before anything is made")
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(.top, 20)
                    .frame(maxWidth: 480, alignment: .leading)
                } else {
                    ForEach(agents) { agent in
                        Button { selected = agent.id } label: { card(agent) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func card(_ agent: ScheduledTask) -> some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        return HStack(spacing: 12) {
            AgentCharacterView(character: agent.look, pixel: 3).opacity(agent.enabled || !agent.hasAutomation ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 3) {
                Text(agent.name).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                Text(agent.purpose).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(2)
                Text("\(agent.trigger.summary()) in \(agent.project)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            }
            Spacer(minLength: 8)
            Text(StandingAgents.status(of: agent, runs: model.runs)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
        .padding(12)
        .background(shape.fill(Tellurion.raised))
        .overlay(shape.strokeBorder(Tellurion.line, lineWidth: 1))
        .contentShape(shape)
    }
}

/// One agent's card: who it is, what it's for, when it runs, what it remembers, what it did.
private struct StandingAgentProfile: View {
    let agent: ScheduledTask
    /// On the page: its runs and its memory side by side.
    var wide = false
    let edit: (ScheduledTask) -> Void
    let removed: () -> Void
    @ObservedObject private var model = ScheduledTasks.shared
    @ObservedObject private var care = StandingAgentCare.shared
    @State private var memory: [String] = []
    @State private var confirming = false

    /// "Next run tomorrow at 09:00", when it's on and runs on a clock.
    private var nextRun: String? {
        guard agent.enabled, let next = agent.nextRun() else { return nil }
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Next run " + formatter.string(from: next).lowercased()
    }

    var body: some View {
        let runs = model.runs.filter { $0.task == agent.id }
        ScrollView {
            if wide {
                VStack(alignment: .leading, spacing: 20) {
                    identity
                    proposalCard
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 18) {
                            itemsList(runs)
                            suggestionsList
                            let open = runs.filter { $0.state == .started }
                            if !open.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    TellurionSectionLabel("Running now")
                                    ForEach(open) { run in ScheduledRunRow(run: run, surface: model.surface(for: run)) }
                                }
                            }
                            runsList(runs.filter { $0.state != .started }, title: open.isEmpty ? "Runs" : "Earlier runs")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        memoryList.frame(width: 300, alignment: .leading)
                    }
                }
                .padding(20)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    identity
                    proposalCard
                    itemsList(runs)
                    suggestionsList
                    memoryList
                    runsList(runs, title: "Runs")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear(perform: load)
        .onChange(of: model.runs) { _ in load() }
        .onChange(of: care.tidied[agent.id]) { _ in load() }
        .alert("Delete \(agent.name)?", isPresented: $confirming) {
            Button("Delete", role: .destructive) {
                model.remove(agent.id)
                removed()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its schedule goes. Its purpose and memory files stay in ~/.ghostty-extreme/agents, and its sessions and branches are untouched.")
        }
    }

    private var identity: some View {
                HStack(alignment: .top, spacing: 14) {
                    AgentCharacterView(character: agent.look, pixel: 6)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous).fill(Tellurion.raised))
                        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(agent.name).font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text)
                        Text(agent.purpose).font(Tellurion.font(.body)).foregroundColor(Tellurion.text.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(agent.hasAutomation
                             ? "\(agent.trigger.summary()) in \(agent.project), with \(StartableAgent.named(agent.agent)?.title ?? "a plain terminal")"
                             : "Runs on \(StartableAgent.named(agent.agent)?.title ?? "a plain terminal"). Nothing runs by itself yet: Edit gives it an automation.")
                            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                        if let app = agent.connected {
                            Text(agent.agent == (AgentImports.engineID(ofApp: app) ?? "hermes")
                                 ? "Runs on your \(app) agent\(agent.profile.map { " (\($0))" } ?? "") itself: what it is there comes with every run and chat."
                                 : "Brought over from \(app): its voice, notes and abilities are in its own folder here.")
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
                        }
                        if let nextRun {
                            Text(nextRun).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                        }
                        HStack(spacing: 8) {
                            Button(model.chatSurface(for: agent.id) == nil ? "Chat" : "Go to Chat") { model.chat(agent.id) }
                                .buttonStyle(TellurionButtonStyle(prominent: true))
                                .help(model.chatSurface(for: agent.id) == nil
                                      ? "Starts \(agent.name) in a terminal: talk to it there, and it stays until you close the tab"
                                      : "Your open chat with \(agent.name)")
                            if agent.hasAutomation {
                                Button("Run Now") { model.runNow(agent.id) }.buttonStyle(TellurionButtonStyle())
                                Toggle("Automation on", isOn: Binding(get: { agent.enabled }, set: { model.setEnabled($0, for: agent.id) }))
                                    .toggleStyle(.switch).controlSize(.small).font(Tellurion.font(.label))
                            }
                            Button("Edit") { edit(agent) }.buttonStyle(TellurionButtonStyle())
                            Button("Delete") { confirming = true }.buttonStyle(TellurionButtonStyle())
                        }
                        .padding(.top, 4)
                        if let problem = model.chatProblem, problem.agent == agent.id {
                            Text(verbatim: "The chat couldn't start. " + problem.message)
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
    }

    private var memoryList: some View {
                VStack(alignment: .leading, spacing: 6) {
                    TellurionSectionLabel("Memory") {
                        HStack(spacing: 12) {
                            if care.busy[agent.id] == .tidying {
                                Button("Tidying… Stop") { care.stop(agent.id) }.buttonStyle(.plain)
                            } else {
                                Button("Tidy Up") { care.tidy(agent) }.buttonStyle(.plain)
                                    .disabled(care.busy[agent.id] != nil)
                                    .help("Your own Claude Code or Codex, with no tools, merges notes that say the same thing and drops stale ones. It can only make the list shorter, and you can undo it.")
                            }
                            Button("Open the File") { NSWorkspace.shared.open(StandingAgents.memoryFile(for: agent)) }.buttonStyle(.plain)
                                .help("memory.md, next to purpose.md: plain files you can edit")
                        }
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    }
                    if let tidied = care.tidied[agent.id] {
                        HStack(spacing: 8) {
                            Text("Tidied: \(tidied.before) notes became \(tidied.after).").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            if care.canUndoTidy(agent) {
                                Button("Undo") {
                                    care.undoTidy(agent)
                                    load()
                                }
                                .buttonStyle(.plain).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.gold)
                            }
                        }
                    }
                    if memory.isEmpty {
                        Text("Nothing yet. \(agent.name) adds a line when a run learns something the next one should know.")
                            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(Array(memory.enumerated()), id: \.offset) { _, line in
                            Text(line).font(Tellurion.font(.label)).foregroundColor(Tellurion.text.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
    }

    /// The automation it asked for in chat, with the exact prompt, until approved or dismissed.
    @ViewBuilder
    private var proposalCard: some View {
        if let proposal = model.proposals[agent.id] {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Needs you").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.gold)
                    Text("\(agent.name) proposes an automation: \(proposal.trigger.summary().lowercased())")
                        .font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                }
                ScrollView {
                    Text(verbatim: proposal.prompt).font(Tellurion.font(.label)).foregroundColor(Tellurion.text.opacity(0.9))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                Text(agent.folder.isEmpty
                     ? "This is what it would be told each time. Approve opens the form, to choose the project it works in."
                     : agent.hasAutomation
                        ? "This is what it would be told each time, in \(agent.project). It replaces the automation it has now."
                        : "This is what it would be told each time, in \(agent.project). Nothing is scheduled until you approve.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(agent.folder.isEmpty ? "Approve…" : "Approve") {
                        if let draft = model.approveProposal(of: agent.id) { edit(draft) }
                    }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    Button("Edit…") { edit(proposal.applied(to: agent)) }.buttonStyle(TellurionButtonStyle())
                        .help("Opens the form with this filled in; nothing changes until you save")
                    Button("Dismiss") { model.dismissProposal(of: agent.id) }.buttonStyle(TellurionButtonStyle())
                }
            }
            .padding(12)
            .frame(maxWidth: 640, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Tellurion.gold.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Tellurion.gold.opacity(0.35), lineWidth: 1))
            .accessibilityElement(children: .contain)
        }
    }

    /// What it suggested on its last looks around, and the way to have it look again.
    private var suggestionsList: some View {
        let suggestions = care.suggestions(for: agent)
        return VStack(alignment: .leading, spacing: 6) {
            TellurionSectionLabel("Suggestions") {
                Group {
                    if care.busy[agent.id] == .looking {
                        Button("Looking around… Stop") { care.stop(agent.id) }.buttonStyle(.plain)
                    } else if !agent.folder.isEmpty {
                        Button("Look Around") { care.look(agent) }.buttonStyle(.plain)
                            .disabled(care.busy[agent.id] != nil)
                            .help("A read-only run of \(agent.name) in \(agent.project): it can look, not change anything, and suggests up to three next steps")
                    }
                }
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
            if suggestions.isEmpty {
                Text(agent.folder.isEmpty
                     ? "None yet. Once \(agent.name) has a project (Edit), it can look around it, without changing anything, and suggest what to do next."
                     : "None waiting. \(agent.name) can look around \(agent.project), without changing anything, and suggest what to do next.")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(suggestions) { suggestion in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: suggestion.text).font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                                .fixedSize(horizontal: false, vertical: true)
                            if !suggestion.why.isEmpty {
                                Text(verbatim: suggestion.why).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        Button("Start") { model.start(suggestion, of: agent.id) }.buttonStyle(TellurionButtonStyle())
                            .help("Starts a run of \(agent.name) with this as its job")
                        Button("Dismiss") { care.dismiss(suggestion, of: agent) }.buttonStyle(TellurionButtonStyle())
                    }
                    .padding(.vertical, 4)
                }
            }
            if let problem = care.problems[agent.id] {
                Text(verbatim: problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !agent.folder.isEmpty {
            Toggle("Looks after itself: looks around once a day, and tidies its memory past \(StandingAgentCare.tidyAbove) notes",
                   isOn: Binding(get: { agent.care }, set: { model.setCare($0, for: agent.id) }))
                .toggleStyle(.checkbox).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                .help("Both use your own Claude Code or Codex, so they count against its usage. Off, they only happen when you ask.")
                .padding(.top, 2)
            }
        }
    }

    /// What it has on its plate, needs-you first. Nothing is shown while there is nothing.
    @ViewBuilder
    private func itemsList(_ runs: [ScheduledRun]) -> some View {
        let workers = model.workers(of: agent.id)
        let chat = model.chatSurface(for: agent.id)
        let items = AgentItem.items(
            chat: chat.map { VerticalTabsAgents.shared.info(for: $0)?.activity },
            workers: workers.map { worker in
                AgentItem.Worker(id: worker.id, title: worker.title, activity: worker.surface.value.flatMap { VerticalTabsAgents.shared.info(for: $0)?.activity })
            },
            runs: runs, suggestions: care.suggestions(for: agent))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                TellurionSectionLabel("Items") {
                    Text("\(items.count)").font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
                }
                ForEach(items) { item in
                    let surface: Ghostty.SurfaceView? = {
                        switch item.source {
                        case .chat: return chat
                        case .worker(let id): return workers.first { $0.id == id }?.surface.value
                        case .run(let id): return runs.first { $0.id == id }.flatMap { model.surface(for: $0) }
                        case .suggestion: return nil
                        }
                    }()
                    Button {
                        if let surface { TerminalWindows.show(surface) }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.state.title).font(Tellurion.font(.caption, weight: .semibold))
                                .foregroundColor(item.state == .needsYou ? Tellurion.gold : Tellurion.muted)
                                .frame(width: 78, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: item.title).font(Tellurion.font(.label)).lineLimit(1)
                                    .foregroundColor(item.state == .closed ? Tellurion.muted : Tellurion.text)
                                Text(verbatim: item.detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if surface != nil {
                                Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.muted)
                            }
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(surface == nil)
                    .help(surface != nil ? "Go to its tab" : item.detail)
                    .accessibilityLabel("\(item.state.title): \(item.title)")
                }
            }
        }
    }

    private func runsList(_ runs: [ScheduledRun], title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TellurionSectionLabel(title)
            if runs.isEmpty {
                Text(title == "Runs" ? "It hasn't run yet." : "None before this one.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            } else {
                ForEach(runs.prefix(20)) { run in ScheduledRunRow(run: run, surface: model.surface(for: run)) }
            }
        }
    }

    /// The newest notes, newest first. The file is small, and read only when this card shows.
    private func load() {
        // What it wrote for itself in its first chat becomes what the page says it's for.
        if agent.purpose.isEmpty {
            let written = StandingAgents.purpose(of: agent)
            if !written.isEmpty {
                var updated = agent
                updated.purpose = written
                model.save(updated)
            }
        }
        memory = StandingAgents.memory(of: agent).split(separator: "\n").filter { $0.hasPrefix("- ") }
            .suffix(12).reversed().map { String($0.dropFirst(2)) }
    }
}
/// An agent in the page's list: its face, its name and how it stands.
private struct StandingAgentRosterRow: View {
    let agent: ScheduledTask
    let status: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let open = status.hasSuffix("open") || status == "Needs you"
        Button(action: action) {
            HStack(spacing: 9) {
                AgentCharacterView(character: agent.look, pixel: 2).opacity(agent.enabled || !agent.hasAutomation ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.name).font(Tellurion.font(.body, weight: selected ? .semibold : .medium))
                        .foregroundColor(agent.enabled || !agent.hasAutomation ? Tellurion.text : Tellurion.muted).lineLimit(1)
                    Text(status.hasSuffix("open") ? "Running now" : status).font(Tellurion.font(.caption))
                        .foregroundColor(open ? Tellurion.gold : Tellurion.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                .fill(selected ? Tellurion.raised.opacity(0.7) : hovering ? Tellurion.text.opacity(0.05) : .clear))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
                .strokeBorder(selected ? Tellurion.lineStrong : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(agent.purpose)
        .accessibilityLabel("\(agent.name): \(agent.purpose)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
