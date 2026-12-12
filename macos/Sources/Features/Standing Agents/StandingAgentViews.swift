#if os(macOS)
import SwiftUI

/// The window for standing agents: all of them, or one's profile.
enum StandingAgentsWindow {
    static let windowID = "standing-agents"
    /// The agent to open on, set just before the window is shown.
    fileprivate static var opening: UUID?
    static let select = Notification.Name("com.steventsvik.ghostty-extreme.standingAgentSelect")

    static func show(folder: String?, agent: UUID? = nil) {
        guard TellurionSettings.isOn(.scheduled) else { return }
        opening = agent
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
                        Text("\(agents.count)").font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
                    }
                    .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 2)
                    ForEach(agents) { agent in
                        Button { StandingAgentsWindow.show(folder: folder, agent: agent.id) } label: {
                            HStack(spacing: 8) {
                                AgentCharacterView(character: agent.look, pixel: 2).opacity(agent.enabled ? 1 : 0.45)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(agent.name).font(Tellurion.font(.label, weight: .semibold))
                                        .foregroundColor(agent.enabled ? Tellurion.text : Tellurion.muted).lineLimit(1)
                                    Text(agent.purpose).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                let status = StandingAgents.status(of: agent, runs: model.runs)
                                Text(status).font(Tellurion.font(.caption))
                                    .foregroundColor(status.hasSuffix("open") ? Tellurion.gold : Tellurion.muted).lineLimit(1)
                                    .layoutPriority(1)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(agent.name): \(agent.purpose)")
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
    static func page(folder: String?) -> some View { StandingAgentsView(folder: folder) }
}

private struct StandingAgentsView: View {
    let folder: String?
    @ObservedObject private var model = ScheduledTasks.shared
    @State private var selected: UUID? = StandingAgentsWindow.opening
    @State private var editing: ScheduledTask?

    private var agents: [ScheduledTask] { model.tasks.filter(\.isAgent) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .target, title: "Agents",
                                     subtitle: "Each has a name, a purpose, a schedule and a memory of its earlier runs")
                Spacer()
                if editing == nil {
                    if selected != nil { Button("All Agents") { selected = nil }.buttonStyle(TellurionButtonStyle()) }
                    Button("New Agent") { editing = blank() }.buttonStyle(TellurionButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let task = editing {
                ScheduledEditor(task: task, isNew: !model.tasks.contains { $0.id == task.id }, cancel: { editing = nil }, save: { saved in
                    model.save(saved)
                    selected = saved.id
                    editing = nil
                })
            } else if let agent = agents.first(where: { $0.id == selected }) {
                StandingAgentProfile(agent: agent, edit: { editing = agent }, removed: { selected = nil })
            } else {
                home
            }
        }
        .frame(minWidth: 520, minHeight: 440)
        .onReceive(NotificationCenter.default.publisher(for: StandingAgentsWindow.select)) { note in
            guard let id = note.object as? UUID else { return }
            editing = nil
            selected = id
        }
    }

    private func blank() -> ScheduledTask {
        var task = ScheduledTask(name: "", folder: folder.map { LocalhostProject(folder: $0).root } ?? "", prompt: "")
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
                        Button("New Agent") { editing = blank() }.buttonStyle(TellurionButtonStyle(prominent: true)).padding(.top, 4)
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
            AgentCharacterView(character: agent.look, pixel: 3).opacity(agent.enabled ? 1 : 0.45)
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
    let edit: () -> Void
    let removed: () -> Void
    @ObservedObject private var model = ScheduledTasks.shared
    @State private var memory: [String] = []
    @State private var confirming = false

    var body: some View {
        let runs = model.runs.filter { $0.task == agent.id }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 14) {
                    AgentCharacterView(character: agent.look, pixel: 6)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous).fill(Tellurion.raised))
                        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(agent.name).font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text)
                        Text(agent.purpose).font(Tellurion.font(.body)).foregroundColor(Tellurion.text.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(agent.trigger.summary()) in \(agent.project), with \(agent.agent == "codex" ? "Codex" : "Claude Code")")
                            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                        HStack(spacing: 8) {
                            Toggle("On", isOn: Binding(get: { agent.enabled }, set: { model.setEnabled($0, for: agent.id) }))
                                .toggleStyle(.switch).controlSize(.small).font(Tellurion.font(.label))
                            Button("Run Now") { model.runNow(agent.id) }.buttonStyle(TellurionButtonStyle())
                            Button("Edit", action: edit).buttonStyle(TellurionButtonStyle())
                            Button("Delete") { confirming = true }.buttonStyle(TellurionButtonStyle())
                        }
                        .padding(.top, 4)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    TellurionSectionLabel("Memory") {
                        Button("Open the File") { NSWorkspace.shared.open(StandingAgents.memoryFile(for: agent)) }.buttonStyle(.plain)
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            .help("memory.md, next to purpose.md: plain files you can edit")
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
                VStack(alignment: .leading, spacing: 6) {
                    TellurionSectionLabel("Runs")
                    if runs.isEmpty {
                        Text("It hasn't run yet.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    } else {
                        ForEach(runs.prefix(20)) { run in ScheduledRunRow(run: run, surface: model.surface(for: run)) }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: load)
        .onChange(of: model.runs) { _ in load() }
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

    /// The newest notes, newest first. The file is small, and read only when this card shows.
    private func load() {
        memory = StandingAgents.memory(of: agent).split(separator: "\n").filter { $0.hasPrefix("- ") }
            .suffix(12).reversed().map { String($0.dropFirst(2)) }
    }
}
#endif
