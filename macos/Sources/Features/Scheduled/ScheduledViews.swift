#if os(macOS)
import SwiftUI

/// Where scheduled tasks are written and where their runs are listed.
enum ScheduledWindow {
    static let windowID = "scheduled"

    static func show(folder: String?) {
        guard TellurionSettings.isOn(.scheduled) else { return }
        AgentToolWindows.show(id: windowID, title: "Scheduled Tasks", size: NSSize(width: 640, height: 700)) {
            ScheduledView(folder: folder)
        }
    }

    /// Opens the editor with a prompt already in it. Nothing is scheduled until you save it.
    static func write(name: String, folder: String, prompt: String) {
        guard TellurionSettings.isOn(.scheduled) else { return TellurionSettingsWindow.show() }
        ScheduledTasks.shared.draft = draft(name: name, folder: folder, prompt: prompt)
        show(folder: folder)
    }

    /// A model may have worded it: nothing in it is hidden from you in the editor, and the name
    /// is one line.
    static func draft(name: String, folder: String, prompt: String) -> ScheduledTask {
        ScheduledTask(name: ScheduledGitHub.line(CheckOutput.clean(name)), folder: folder, prompt: CheckOutput.clean(prompt, keepingTabs: true))
    }

    /// The command palette's entry.
    static func paletteOption(folder: String?) -> CommandOption? {
        guard TellurionSettings.isOn(.scheduled) else { return nil }
        return CommandOption(
            title: "Scheduled Tasks",
            description: "Start an agent by the clock, or when an issue is labeled or a run fails on GitHub",
            leadingIcon: "calendar.badge.clock"
        ) {
            show(folder: folder)
        }
    }
}

extension ScheduledWindow {
    /// Scheduled tasks as part of the Agents page.
    static func page(folder: String?) -> some View { ScheduledView(folder: folder) }
}

/// Said while a change to the tasks isn't on disk.
struct ScheduledUnsavedNote: View {
    @ObservedObject private var model = ScheduledTasks.shared

    var body: some View {
        if model.unsaved {
            HStack(spacing: 10) {
                Text("Your last changes here couldn't be saved. If Tellurion closes now, tasks you deleted or switched off come back as they were. Check that the disk isn't full, then try again.")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Try Again") { model.persist() }.buttonStyle(TellurionButtonStyle())
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Tellurion.panel)
        }
    }
}

private struct ScheduledView: View {
    let folder: String?
    @ObservedObject private var model = ScheduledTasks.shared
    /// The task in the editor: a new one, or a copy of one being changed.
    @State private var editing: ScheduledTask?
    @State private var hasGH = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .restart, title: "Scheduled Tasks",
                                     subtitle: "Agents started by the clock or by GitHub, while Tellurion is open")
                Spacer()
                if editing == nil {
                    Button("New Task") { editing = blank() }.buttonStyle(TellurionButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScheduledUnsavedNote()
            if let task = editing {
                ScheduledEditor(task: task, isNew: !model.tasks.contains { $0.id == task.id }, cancel: { editing = nil }, save: { saved in
                    model.save(saved)
                    editing = nil
                })
            } else {
                list
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .onReceive(model.$draft.compactMap { $0 }) { task in
            // Something you're writing already comes first.
            guard editing == nil else { return }
            editing = task
            DispatchQueue.main.async { model.draft = nil }
        }
        .onAppear {
            DispatchQueue.global(qos: .utility).async {
                let found = SetupChecks.locate("gh") != nil
                DispatchQueue.main.async { hasGH = found }
            }
        }
    }

    private func blank() -> ScheduledTask {
        ScheduledTask(name: "", folder: folder.map { LocalhostProject(folder: $0).root } ?? "", prompt: "")
    }

    /// Standing agents have a window of their own.
    private var plain: [ScheduledTask] { model.tasks.filter { !$0.isAgent } }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if plain.isEmpty {
                    empty
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        if !hasGH, plain.contains(where: { $0.trigger.kind.isGitHub }) {
                            Text("The GitHub tasks are waiting: gh isn't installed. Install it with brew install gh, then run gh auth login.")
                                .font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(plain) { task in
                            ScheduledTaskRow(task: task, edit: { editing = task })
                        }
                    }
                }
                if !model.runs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        TellurionSectionLabel("Recent runs") {
                            Button("Clear") { model.clearRuns() }.buttonStyle(.plain)
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        }
                        ForEach(model.runs.prefix(30)) { run in
                            ScheduledRunRow(run: run, surface: model.surface(for: run))
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nothing is scheduled")
                .font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            Text("A scheduled task starts an agent with a prompt you wrote: every weekday morning, every few hours, when an issue gets a label, or when a run fails on GitHub. Each run is a session in its own tab, so your flight rules, budgets and the project's check apply to it. Tasks run only while Tellurion is open.")
                .font(Tellurion.font(.body)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("New Task") { editing = blank() }.buttonStyle(TellurionButtonStyle(prominent: true)).padding(.top, 4)
        }
        .padding(.top, 24)
        .frame(maxWidth: 460, alignment: .leading)
    }
}

private struct ScheduledTaskRow: View {
    let task: ScheduledTask
    let edit: () -> Void
    @ObservedObject private var model = ScheduledTasks.shared

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { task.enabled }, set: { model.setEnabled($0, for: task.id) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .help(task.enabled ? "Switched on" : "Switched off")
            VStack(alignment: .leading, spacing: 3) {
                Text(task.name)
                    .font(Tellurion.font(.body, weight: .semibold))
                    .foregroundColor(task.enabled ? Tellurion.text : Tellurion.muted)
                    .lineLimit(1)
                Text("\(task.trigger.summary()) in \(task.project), with \(StartableAgent.named(task.agent)?.title ?? "a plain terminal")")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(1)
                Text(Self.next(task))
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Run Now") { model.runNow(task.id) }.buttonStyle(TellurionButtonStyle())
                .help("Start it now, whatever its schedule says")
            Menu {
                Button("Edit", action: edit)
                Button("Delete") { model.remove(task.id) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More for \(task.name)")
        }
        .padding(12)
        .background(shape.fill(Tellurion.raised))
        .overlay(shape.strokeBorder(Tellurion.line, lineWidth: 1))
    }

    private static func next(_ task: ScheduledTask) -> String {
        guard task.enabled else { return "Switched off" }
        if task.trigger.kind.isGitHub { return "GitHub is checked every five minutes" }
        guard let date = task.nextRun() else { return "" }
        return "Next: " + nextFormatter.string(from: date)
    }

    /// Made once: every row asks each time the list is drawn.
    private static let nextFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

struct ScheduledRunRow: View {
    let run: ScheduledRun
    let surface: Ghostty.SurfaceView?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(color).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(run.name).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                    Text(run.state.title).font(Tellurion.font(.caption)).foregroundColor(color)
                }
                Text(detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let surface {
                Button("Open") {
                    NotificationCenter.default.post(name: Ghostty.Notification.ghosttyPresentTerminal, object: surface)
                }
                .buttonStyle(TellurionButtonStyle())
            } else if let results = ScheduledTasks.shared.results(of: run) {
                if run.resumeLine != nil, FileManager.default.fileExists(atPath: run.folder) {
                    Button("Continue") { ScheduledTasks.shared.resume(run) }.buttonStyle(TellurionButtonStyle())
                        .help("Opens the agent's session again in a new tab, where it left off")
                }
                Button("Results") { NSWorkspace.shared.open(results) }.buttonStyle(TellurionButtonStyle())
                    .help("What it answered, and everything its terminal showed")
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch run.state {
        case .started: return Tellurion.gold
        case .finished: return Tellurion.live
        case .failed: return Tellurion.danger
        case .notStarted: return Tellurion.warn
        case .closed: return Tellurion.dim
        }
    }

    /// Made once: every row asks each time the list is drawn.
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    private var detail: String {
        var parts = [Self.dateFormatter.string(from: run.date), run.why]
        if let branch = run.branch { parts.append(branch) }
        let line = parts.joined(separator: ", ")
        return run.note.isEmpty ? line : line + ". " + run.note
    }
}

struct ScheduledEditor: View {
    @State var task: ScheduledTask
    let isNew: Bool
    let cancel: () -> Void
    let save: (ScheduledTask) -> Void
    @State private var capped = true
    @State private var dollars = "5"
    @State private var tried = false
    /// An agent's automation, shown once it has one or you ask for one.
    @State private var automated = false
    /// The template a new agent starts from, or "" for none.
    @State private var template = ""

    /// The fields of something that runs by itself: every plain task, and an agent given an automation.
    private var showsRun: Bool { !task.isAgent || automated }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if task.isAgent {
                        field("Character") {
                            HStack(spacing: 8) {
                                ForEach(AgentCharacter.allCases) { character in
                                    let on = task.character == character.rawValue
                                    Button {
                                        // A name left at a character's own follows the character.
                                        if task.name.isEmpty || AgentCharacter.allCases.contains(where: { $0.name == task.name }) {
                                            task.name = character.name
                                        }
                                        task.character = character.rawValue
                                    } label: {
                                        AgentCharacterView(character: character, pixel: 3)
                                            .padding(8)
                                            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.raised))
                                            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card)
                                                .strokeBorder(on ? Tellurion.gold : Tellurion.line, lineWidth: on ? 2 : 1))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(character.name)
                                    .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                    }
                    field("Name") {
                        TextField(task.isAgent ? "Scout" : "Morning dependency check", text: $task.name).textFieldStyle(.roundedBorder)
                    }
                    if task.isAgent, isNew, task.connected == nil {
                        field("Start from") {
                            Picker("", selection: $template) {
                                Text("Scratch").tag("")
                                Divider()
                                ForEach(AgentTemplate.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                            .labelsHidden().pickerStyle(.menu).fixedSize()
                            .onChange(of: template) { chosen in
                                // A template writes what it's for; what you typed yourself is kept.
                                let written = task.purpose.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard written.isEmpty || AgentTemplate.allCases.contains(where: { $0.purpose == written }) else { return }
                                task.purpose = AgentTemplate(rawValue: chosen)?.purpose ?? ""
                            }
                        }
                    }
                    if task.isAgent {
                        field("Who it is and what it does") {
                            TextField("Optional. You can also tell it in its first chat", text: $task.purpose, axis: .vertical)
                                .lineLimit(1...4).textFieldStyle(.roundedBorder)
                        }
                        field("Runs on") { agentPicker }
                        Toggle("Does something by itself, on a schedule or when something happens on GitHub", isOn: $automated)
                            .toggleStyle(.checkbox).font(Tellurion.font(.label))
                    }
                    if showsRun {
                    field("Project") {
                        HStack(spacing: 8) {
                            Text(task.folder.isEmpty ? "No folder chosen" : ProjectPath.displayName(task.folder))
                                .font(Tellurion.mono(.label)).foregroundColor(task.folder.isEmpty ? Tellurion.muted : Tellurion.text)
                                .lineLimit(1).truncationMode(.middle)
                            Button("Choose…", action: choose).buttonStyle(TellurionButtonStyle())
                        }
                    }
                    field(task.isAgent ? "What it does on each run" : "What the agent should do") {
                        TextEditor(text: $task.prompt)
                            .font(Tellurion.font(.body))
                            .frame(minHeight: 120)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control).fill(Tellurion.text.opacity(0.05)))
                    }
                    field("When") {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("", selection: $task.trigger.kind) {
                                ForEach(ScheduledTask.Trigger.Kind.allCases) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                            when
                        }
                    }
                    if !task.isAgent { field("Agent") { agentPicker } }
                    field("Each run") {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Gets its own branch and worktree", isOn: $task.worktree).toggleStyle(.checkbox)
                                .font(Tellurion.font(.label))
                            HStack(spacing: 6) {
                                Toggle("Stops at", isOn: $capped).toggleStyle(.checkbox).font(Tellurion.font(.label))
                                TextField("", text: $dollars).textFieldStyle(.roundedBorder).frame(width: 64).disabled(!capped)
                                Text("dollars at API prices").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            }
                            Text("The agent still asks before anything your flight rules don't allow; what it asks shows under Needs you in the sidebar.")
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(Tellurion.line).frame(height: 1)
            HStack(spacing: 8) {
                if tried, let problem = prepared.problem {
                    Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(TellurionButtonStyle()).keyboardShortcut(.cancelAction)
                Button(isNew ? (task.isAgent ? "Create" : "Add Task") : "Save") {
                    tried = true
                    let task = prepared
                    if task.problem == nil { save(task) }
                }
                .buttonStyle(TellurionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .onAppear {
            automated = task.isAgent && task.hasAutomation
            capped = (task.dollars ?? 0) > 0 || isNew
            if let dollars = task.dollars, dollars > 0 { self.dollars = Self.plain(dollars) }
        }
    }

    /// The task as it would be saved.
    private var prepared: ScheduledTask {
        var task = task
        let amount = Double(dollars.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? 0
        task.dollars = capped && amount > 0 ? amount : nil
        task.trigger.label = task.trigger.label.trimmingCharacters(in: .whitespaces)
        task.trigger.branch = task.trigger.branch.trimmingCharacters(in: .whitespaces)
        // An agent whose automation was taken away keeps its project, and does nothing by itself.
        if task.isAgent, !automated { task.prompt = "" }
        return task
    }

    /// The agents on this Mac, and the task's own choice even if it has gone.
    private var agentPicker: some View {
        Picker("", selection: $task.agent) {
            ForEach(StartableAgent.offered(keeping: task.agent)) { agent in
                Text(agent.title).tag(agent.id)
            }
            if task.isAgent {
                // These chat in the window, and have no way to be started on a run.
                ForEach(ProtocolAgent.all.filter { agent in
                    StartableAgent.named(agent.id) == nil && (agent.id == task.agent || ProtocolAgent.installed().contains(agent))
                }) { agent in
                    Text(agent.title).tag(agent.id)
                }
            }
        }
        .labelsHidden().pickerStyle(.menu).fixedSize()
    }

    private static func plain(_ dollars: Double) -> String {
        dollars == dollars.rounded() ? String(Int(dollars)) : String(dollars)
    }

    @ViewBuilder private var when: some View {
        switch task.trigger.kind {
        case .daily:
            VStack(alignment: .leading, spacing: 8) {
                DatePicker("", selection: time, displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                HStack(spacing: 4) {
                    ForEach(Self.days, id: \.number) { day in
                        let on = task.trigger.weekdays.isEmpty || task.trigger.weekdays.contains(day.number)
                        Button(day.name) { toggle(day.number) }
                            .buttonStyle(TellurionButtonStyle(prominent: on))
                            .accessibilityLabel(day.full)
                            .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        case .every:
            Stepper(task.trigger.hours == 1 ? "Every hour" : "Every \(task.trigger.hours) hours", value: $task.trigger.hours,
                    in: ScheduledTask.Trigger.hoursRange)
                .font(Tellurion.font(.label)).fixedSize()
        case .issue:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Label").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    TextField("agent", text: $task.trigger.label).textFieldStyle(.roundedBorder).frame(width: 160)
                }
                Text("A run starts for each open issue that gets this label after now. Only people who can label issues in the repository can set one off; the issue's text is handed to the agent as information, not as instructions.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
        case .failedRun:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Branch").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    TextField("the default branch", text: $task.trigger.branch).textFieldStyle(.roundedBorder).frame(width: 200)
                }
                Text("A run starts for each GitHub Actions run that fails on the branch after now.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static let days: [(number: Int, name: String, full: String)] = {
        let calendar = Calendar.current
        // In the order the user's week runs.
        return (0..<7).map { offset in
            let number = (calendar.firstWeekday - 1 + offset) % 7 + 1
            return (number, calendar.veryShortWeekdaySymbols[number - 1], calendar.weekdaySymbols[number - 1])
        }
    }()

    private func toggle(_ day: Int) {
        var days = task.trigger.weekdays.isEmpty ? Set(1...7) : task.trigger.weekdays
        if days.contains(day) { days.remove(day) } else { days.insert(day) }
        // None chosen would never run; all chosen is "every day".
        task.trigger.weekdays = days.isEmpty || days.count == 7 ? [] : days
    }

    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: task.trigger.hour, minute: task.trigger.minute, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            task.trigger.hour = parts.hour ?? 9
            task.trigger.minute = parts.minute ?? 0
        })
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if !task.folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: task.folder) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        task.folder = LocalhostProject(folder: url.path).root
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
            content()
        }
    }
}
#endif
