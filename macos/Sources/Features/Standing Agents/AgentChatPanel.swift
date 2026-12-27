#if os(macOS)
import AppKit
import SwiftUI

/// What sits beside an agent's chat: what it has on its plate and its automations, what it
/// remembers, and the files in its folder.
struct AgentChatPanel: View {
    let task: ScheduledTask
    @ObservedObject var chat: AgentChat
    @ObservedObject private var model = ScheduledTasks.shared
    /// Says when the programs on this Mac have been looked up (see `ProtocolAgent.installed`).
    @ObservedObject private var everyChat = AgentChats.shared
    @ObservedObject private var care = StandingAgentCare.shared
    @AppStorage("ExtremeAgentChatPanelTab") private var tab = Tab.home.rawValue
    @State private var notes: [String] = []
    @State private var files: [Entry] = []

    static let width: CGFloat = 300

    enum Tab: String, CaseIterable, Identifiable {
        case home, chats, memory, files, settings

        var id: String { rawValue }
        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        var symbol: String {
            switch self {
            case .home: return "house"
            case .chats: return "bubble.left.and.bubble.right"
            case .memory: return "bookmark"
            case .files: return "folder"
            case .settings: return "gearshape"
            }
        }
    }

    /// One thing in the agent's folder.
    struct Entry: Identifiable, Equatable {
        let url: URL
        let isFolder: Bool
        var id: String { url.path }
    }

    private var shown: Tab { Tab(rawValue: tab) ?? .home }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(Tab.allCases) { item in
                    Button { tab = item.rawValue } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.symbol).font(.system(size: 10))
                            if shown == item { Text(item.title) }
                        }
                        .font(Tellurion.font(.label, weight: shown == item ? .semibold : .medium))
                        .foregroundColor(shown == item ? Tellurion.text : Tellurion.muted)
                        .padding(.horizontal, 9).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                            .fill(shown == item ? Tellurion.text.opacity(0.1) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.title)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(shown == item ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 40)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch shown {
                    case .home: home
                    case .chats: chats
                    case .memory: memory
                    case .files: folder
                    case .settings: settings
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: Self.width)
        .background(Tellurion.panel)
        .onAppear(perform: load)
        .onChange(of: tab) { _ in load() }
        .onChange(of: care.tidied[task.id]) { _ in load() }
    }

    private func load() {
        notes = StandingAgentCare.notes(in: StandingAgents.memory(of: task)).reversed()
        files = Self.entries(in: StandingAgents.folder(for: task))
        if shown == .chats { chat.loadEarlier() }
    }

    /// The folder's own contents, folders first, without hidden files. `limit` keeps a folder
    /// somebody filled from being listed whole.
    static func entries(in folder: URL, limit: Int = 200) -> [Entry] {
        let keys: [URLResourceKey] = [.isDirectoryKey]
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return found.prefix(limit).map { Entry(url: $0, isFolder: (try? $0.resourceValues(forKeys: Set(keys)).isDirectory) ?? false) }
            .sorted { ($0.isFolder ? 0 : 1, $0.url.lastPathComponent.lowercased()) < ($1.isFolder ? 0 : 1, $1.url.lastPathComponent.lowercased()) }
    }

    // MARK: Home

    @ViewBuilder
    private var home: some View {
        let runs = model.runs.filter { $0.task == task.id }
        let open = runs.filter { $0.state == .started }
        let workers = model.workers(of: task.id)
        let suggestions = care.suggestions(for: task)
        if let proposal = model.proposals[task.id] {
            VStack(alignment: .leading, spacing: 6) {
                Text("Needs you").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.gold)
                Text("\(task.name) proposes an automation: \(proposal.trigger.summary().lowercased()).")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.text).fixedSize(horizontal: false, vertical: true)
                Button("Review…") { StandingAgentsWindow.show(folder: nil, agent: task.id) }.buttonStyle(TellurionButtonStyle(prominent: true))
                    .help("Its page shows the exact prompt, with Approve, Edit and Dismiss")
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.gold.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card).stroke(Tellurion.gold.opacity(0.35), lineWidth: 1))
        }
        VStack(alignment: .leading, spacing: 6) {
            TellurionSectionLabel("On its plate")
            if open.isEmpty && workers.isEmpty && suggestions.isEmpty {
                Text("Nothing yet. When \(task.name) takes something on, it shows up here with what it is doing and what it needs from you.")
                    .font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(open) { run in ScheduledRunRow(run: run, surface: model.surface(for: run)) }
            ForEach(workers) { worker in
                let status = StandingAgents.workerStatus(worker.surface.value.flatMap { VerticalTabsAgents.shared.info(for: $0)?.activity })
                Button {
                    if let surface = worker.surface.value { TerminalWindows.show(surface) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(worker.title).font(Tellurion.font(.label)).foregroundColor(Tellurion.text).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(status.text).font(Tellurion.font(.caption)).foregroundColor(status.needsYou ? Tellurion.gold : Tellurion.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Go to this worker's tab")
            }
            ForEach(suggestions) { suggestion in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: suggestion.text).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if !suggestion.why.isEmpty {
                        Text(verbatim: suggestion.why).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        Button("Start") { model.start(suggestion, of: task.id) }.buttonStyle(TellurionButtonStyle())
                            .help("Starts a run of \(task.name) with this as its job")
                        Button("Dismiss") { care.dismiss(suggestion, of: task) }.buttonStyle(TellurionButtonStyle())
                    }
                }
                .padding(.vertical, 3)
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            TellurionSectionLabel("Automations")
            if task.hasAutomation {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "clock").font(.system(size: 10)).foregroundColor(Tellurion.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(task.trigger.summary()).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let next = nextRun { Text(next).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim) }
                    }
                    Spacer(minLength: 4)
                    Toggle("On", isOn: Binding(get: { task.enabled }, set: { model.setEnabled($0, for: task.id) }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                        .accessibilityLabel("Automation on")
                }
            }
            careRow("eye", care.busy[task.id] == .looking ? "Looking around…" : "Look around",
                    help: task.folder.isEmpty ? "Once \(task.name) has a project, it can look around it without changing anything"
                                              : "A read-only run in \(task.project): it suggests up to three next steps",
                    disabled: task.folder.isEmpty || care.busy[task.id] != nil) { care.look(task) }
            careRow("moon", care.busy[task.id] == .tidying ? "Tidying its memory…" : "Tidy memory",
                    help: "Merges notes that say the same thing and drops stale ones. It can only make the list shorter, and you can undo it.",
                    disabled: care.busy[task.id] != nil) { care.tidy(task) }
            if let problem = care.problems[task.id] {
                Text(verbatim: problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            Text("Ask \(task.name) in chat to run something on a schedule, or set it on its page.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
            Button("\(task.name)'s Page") { StandingAgentsWindow.show(folder: nil, agent: task.id) }.buttonStyle(TellurionButtonStyle())
                .help("Its settings, automation, runs and memory")
        }
    }

    private var nextRun: String? {
        guard task.enabled, let next = task.nextRun() else { return nil }
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Next " + formatter.string(from: next).lowercased()
    }

    private func careRow(_ symbol: String, _ title: String, help: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10)).foregroundColor(Tellurion.muted).frame(width: 12)
                Text(title).font(Tellurion.font(.label)).foregroundColor(disabled ? Tellurion.dim : Tellurion.text)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    // MARK: Chats

    @ViewBuilder
    private var chats: some View {
        VStack(alignment: .leading, spacing: 6) {
            TellurionSectionLabel("Chats") {
                Button("New Chat") { chat.clear() }.buttonStyle(.plain)
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .disabled(chat.busy || chat.messages.isEmpty)
                    .help("Puts this chat away here and starts a new one")
            }
            if !chat.messages.isEmpty {
                chatRow(AgentChat.title(of: chat.messages), "Open now", current: true)
            }
            ForEach(chat.earlier) { old in
                Button { chat.resume(old) } label: {
                    chatRow(old.title, "\(StandingAgents.ago(old.date)) · \(old.count) messages", current: false)
                }
                .buttonStyle(.plain)
                .disabled(chat.busy)
                .help("Go back to this chat")
                .contextMenu {
                    Button("Delete This Chat", role: .destructive) { chat.delete(old) }
                }
            }
            if chat.earlier.isEmpty {
                Text(chat.messages.isEmpty ? "No chats yet." : "New Chat puts this one away here, where you can come back to it.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chatRow(_ title: String, _ detail: String, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(Tellurion.font(.label, weight: current ? .semibold : .regular)).foregroundColor(Tellurion.text).lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(detail).font(Tellurion.font(.caption)).foregroundColor(current ? Tellurion.gold : Tellurion.dim)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Memory

    @ViewBuilder
    private var memory: some View {
        VStack(alignment: .leading, spacing: 8) {
            TellurionSectionLabel("What it remembers") {
                Button("Open the File") { ProjectFileOpen.open(StandingAgents.memoryFile(for: task).path) }.buttonStyle(.plain)
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .help("memory.md, next to purpose.md: plain files you can edit")
            }
            if let tidied = care.tidied[task.id] {
                HStack(spacing: 8) {
                    Text("Tidied: \(tidied.before) notes became \(tidied.after).").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    if care.canUndoTidy(task) {
                        Button("Undo") {
                            care.undoTidy(task)
                            load()
                        }
                        .buttonStyle(.plain).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.gold)
                    }
                }
            }
            if notes.isEmpty {
                Text("Nothing yet. \(task.name) keeps a line when it learns something worth knowing next time.")
                    .font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                Text(verbatim: note).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.text.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    // MARK: Settings

    /// The programs an agent can run on, each said once: the ones that chat here first.
    static func engines(current: String, installed: [ProtocolAgent] = ProtocolAgent.installed()) -> [(id: String, title: String)] {
        let all = StartableAgent.all.map { (id: $0.id, title: $0.title) }
            + ProtocolAgent.all.filter { agent in
                StartableAgent.named(agent.id) == nil && (agent.id == current || installed.contains(agent))
            }.map { (id: $0.id, title: $0.title) }
        return all.filter { AgentChatEngine(rawValue: $0.id) != nil || $0.id == current }
            + all.filter { AgentChatEngine(rawValue: $0.id) == nil && $0.id != current }
    }

    @ViewBuilder
    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            setting("Runs on", "Codex chats in a terminal tab; the others chat here in the window.") {
                Picker("Runs on", selection: Binding(get: { task.agent }, set: { chosen in
                    guard chosen != task.agent, !chat.busy else { return }
                    var changed = task
                    changed.agent = chosen
                    // Another program can't pick up this one's conversation: it is put away.
                    guard chat.changedProgram() else { return }
                    model.save(changed)
                    // One that only chats in a terminal goes there.
                    if AgentChatEngine(rawValue: chosen) == nil {
                        SidebarPages.shared.close()
                        model.chat(task.id)
                    }
                })) {
                    ForEach(Self.engines(current: task.agent), id: \.id) { Text($0.title).tag($0.id) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize().disabled(chat.busy)
            }
            setting("Access", AgentChatEngine(rawValue: task.agent)?.detail(chat.access) ?? "What it may do in this chat without asking.") {
                Picker("Access", selection: $chat.access) {
                    ForEach(AgentChatEngine.Access.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            setting("Project", task.folder.isEmpty ? "None: it works in a folder of its own. Its page sets one."
                                                   : "It works in \(task.project). Its page changes that.") { EmptyView() }
            if task.hasAutomation {
                setting("Automation", task.trigger.summary()) {
                    Toggle("Automation on", isOn: Binding(get: { task.enabled }, set: { model.setEnabled($0, for: task.id) }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
            }
            if !task.folder.isEmpty {
                setting("Looks after itself", "Looks around once a day and tidies its memory past \(StandingAgentCare.tidyAbove) notes. Both count against its usage.") {
                    Toggle("Looks after itself", isOn: Binding(get: { task.care }, set: { model.setCare($0, for: task.id) }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
            }
            Button("Everything Else…") { StandingAgentsWindow.show(folder: nil, agent: task.id) }.buttonStyle(TellurionButtonStyle())
                .help("Its page: name, look, purpose, project, schedule, budget, and Delete")
        }
    }

    private func setting<Control: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                Spacer(minLength: 4)
                control()
            }
            Text(detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Files

    @ViewBuilder
    private var folder: some View {
        VStack(alignment: .leading, spacing: 4) {
            TellurionSectionLabel("Its folder") {
                Button("Show in Finder") { NSWorkspace.shared.open(StandingAgents.folder(for: task)) }.buttonStyle(.plain)
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
            if files.isEmpty {
                Text("Empty so far. Its purpose and memory are kept here once it has them.")
                    .font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(files) { entry in
                // The agent wrote these: one that would run is shown in the Finder, not opened.
                Button { ProjectFileOpen.open(entry.url.path) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: entry.isFolder ? "folder" : "doc.text").font(.system(size: 10))
                            .foregroundColor(Tellurion.muted).frame(width: 14)
                        Text(verbatim: entry.url.lastPathComponent).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \(entry.url.lastPathComponent)")
            }
            if !task.folder.isEmpty {
                Text("It works in \(task.project).").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).padding(.top, 6)
            }
        }
    }
}
#endif
