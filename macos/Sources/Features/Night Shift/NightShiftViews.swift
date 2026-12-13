#if os(macOS)
import SwiftUI

/// Where a night shift is put together, watched, and read the next morning.
enum NightShiftWindow {
    static let windowID = "night-shift"

    static func show(folder: String?) {
        guard TellurionSettings.isOn(.nightShift) else { return }
        AgentToolWindows.show(id: windowID, title: "Night Shift", size: NSSize(width: 640, height: 720)) {
            NightShiftView(folder: folder)
        }
    }

    /// The command palette's entry.
    static func paletteOption(folder: String?) -> CommandOption? {
        guard TellurionSettings.isOn(.nightShift) else { return nil }
        return CommandOption(
            title: "Night Shift",
            description: "Hand over a list of tasks; agents work through it unattended, each in its own worktree",
            leadingIcon: "moon.stars"
        ) {
            show(folder: folder)
        }
    }
}

extension NightShiftWindow {
    /// The night shift as part of the Agents page.
    static func page(folder: String?) -> some View { NightShiftView(folder: folder) }
}

private struct NightShiftView: View {
    let folder: String?
    @ObservedObject private var runner = NightShiftRunner.shared
    /// Writing a new list, rather than looking at a shift.
    @State private var composing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .inbox, title: "Night Shift",
                                     subtitle: "A list of tasks, worked through while you're away")
                Spacer()
                if !runner.history.isEmpty, !runner.isRunning {
                    Menu("Earlier shifts") {
                        ForEach(runner.history) { shift in
                            Button("\(shift.repoName) · \(Self.when(shift)) · \(shift.headline)") {
                                runner.show(shift.id)
                                composing = false
                            }
                        }
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let shift = runner.shift, !composing {
                NightShiftProgress(shift: shift) { composing = true }
            } else {
                NightShiftCompose(folder: folder, cancel: runner.shift == nil ? nil : { composing = false }) {
                    composing = false
                }
            }
        }
        .frame(minWidth: 520, minHeight: 420)
    }

    private static func when(_ shift: NightShift) -> String {
        guard let started = shift.started else { return "not started" }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: started)
    }
}

// MARK: - Writing the list

private struct NightShiftCompose: View {
    let folder: String?
    let cancel: (() -> Void)?
    let started: () -> Void

    @State private var text = ""
    @State private var settings = NightShift.Settings()
    @State private var capTask = true
    @State private var taskDollars = "5"
    @State private var capTotal = false
    @State private var totalDollars = "25"
    @State private var capHours = false
    @State private var hours = "8"
    @State private var root: String?
    @State private var looked = false
    @State private var owner: BaseTerminalController? = TerminalWindows.front

    private var tasks: [NightTask] { NightShift.tasks(in: text) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    TellurionSectionLabel("Tasks")
                    TextEditor(text: $text)
                        .font(Tellurion.font(.body))
                        .frame(minHeight: 200)
                        .padding(4)
                        .background(Rectangle().fill(Tellurion.text.opacity(0.05)))
                        .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).stroke(Tellurion.text.opacity(0.15)))
                    Text("One task per line. To write a longer task over several lines, leave a blank line between tasks. \(tasks.count) task\(tasks.count == 1 ? "" : "s").")
                        .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    TellurionSectionLabel("How")
                    row("Agent") {
                        Picker("", selection: $settings.agent) {
                            ForEach(NightShift.Agent.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    row("At the same time") {
                        Stepper("\(settings.atOnce) task\(settings.atOnce == 1 ? "" : "s")", value: $settings.atOnce,
                                in: NightShift.Settings.atOnceRange)
                            .font(Tellurion.font(.label)).fixedSize()
                    }
                    cap("Stop a task at", $capTask, $taskDollars, "dollars at API prices")
                    cap("Start nothing new after", $capTotal, $totalDollars, "dollars spent in all")
                    cap("Start nothing new after", $capHours, $hours, "hours")
                    row("Permission prompts") {
                        Toggle("Don't stop to ask", isOn: $settings.unattended).toggleStyle(.checkbox)
                            .font(Tellurion.font(.label))
                            .help("Starts Claude Code with its permission prompts skipped, and Codex able to write only inside its worktree without asking. Flight rules still stop what they forbid.")
                    }
                    Text(settings.unattended
                         ? "Nobody is asked. Claude Code runs with its permission prompts skipped: it can run any command and reach any file and the network, not only its worktree. Codex can write only inside its worktree. Your flight rules still stop what they forbid; a saved project check runs what the agent wrote."
                         : "Agents ask before running commands unless their own settings or your flight rules allow it, and nobody is there to answer: expect tasks to be set aside as waiting for you.")
                        .font(Tellurion.font(.caption, weight: .regular))
                        .foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(projectLine).font(Tellurion.font(.caption)).foregroundColor(root == nil && looked ? Tellurion.warn : Tellurion.muted)
                Text("""
                Each task gets its own agent, in its own worktree on its own branch, so nothing touches your \
                files or another task's. When an agent finishes, the project's check runs there; a failure goes \
                back to the agent, twice at most. Work is committed on the task's branch and never pushed or \
                merged: in the morning you read what each came to and merge what you want. \
                Worktrees start from your last commit, so changes you haven't committed aren't in them. \
                The Mac is kept from going to sleep by itself while a shift runs; closing the lid still sleeps it. \
                An agent that stops to ask for permission waits ten minutes, then its task is set aside and the \
                next one starts. Nothing here answers a permission prompt for you.
                """)
                .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    if let cancel { Button("Cancel", action: cancel) }
                    Button("Start the shift (\(tasks.count))", action: start)
                        .buttonStyle(TellurionButtonStyle(prominent: canStart))
                        .disabled(!canStart)
                }
            }
            .padding(16)
        }
        .onAppear(perform: findRoot)
    }

    private var canStart: Bool { root != nil && !tasks.isEmpty }

    private var projectLine: String {
        if let root { return "Project: \((root as NSString).abbreviatingWithTildeInPath)" }
        return looked ? "Open this from a tab inside a git repository: each task needs a worktree of it."
            : "Looking for the project…"
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).font(Tellurion.font(.label)).foregroundColor(Tellurion.text).frame(width: 170, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func cap(_ title: String, _ on: Binding<Bool>, _ value: Binding<String>, _ unit: String) -> some View {
        row(title) {
            Toggle("", isOn: on).labelsHidden().toggleStyle(.checkbox)
            TextField("", text: value).textFieldStyle(.roundedBorder).frame(width: 64).disabled(!on.wrappedValue)
            Text(unit).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
    }

    private static func amount(_ on: Bool, _ text: String) -> Double? {
        guard on, let value = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)),
              value > 0 else { return nil }
        return value
    }

    private func findRoot() {
        guard let folder else {
            looked = true
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let found = AgentTools.repoRoot(of: folder)
            DispatchQueue.main.async {
                root = found
                looked = true
            }
        }
    }

    private func start() {
        guard let root else { return }
        var settings = self.settings
        settings.taskDollars = Self.amount(capTask, taskDollars)
        settings.totalDollars = Self.amount(capTotal, totalDollars)
        settings.hours = Self.amount(capHours, hours)
        NightShiftRunner.shared.start(root: root, tasks: tasks, settings: settings, from: owner)
        started()
    }
}

// MARK: - Watching it, and the morning after

private struct NightShiftProgress: View {
    let shift: NightShift
    let compose: () -> Void
    @ObservedObject private var runner = NightShiftRunner.shared
    @State private var message: String?

    private var stateLine: String {
        switch shift.state {
        case .draft: return "Not started"
        case .running: return "Running"
        case .done: return "Finished"
        case .stopped: return "Stopped"
        case .interrupted: return "Cut short: Tellurion was quit while it ran"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(shift.repoName) · \(stateLine)").font(Tellurion.font(.body, weight: .semibold))
                            .foregroundColor(Tellurion.text)
                        Text("\(shift.headline) · \(NightShiftPlan.money((shift.spent * 100).rounded() / 100)) at API prices")
                            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                        if let held = runner.held, shift.state == .running {
                            Text(held).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        }
                    }
                    Spacer(minLength: 8)
                    if shift.state == .running {
                        Button("Stop the Shift") { runner.stop() }
                    } else {
                        Button("Report") { runner.revealReport(shift) }
                        .help("The same report as a Markdown file")
                        Button("New Shift", action: compose).buttonStyle(TellurionButtonStyle(prominent: true))
                    }
                }
                if let message {
                    Text(message).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading).tellurionPanel()
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(shift.tasks.enumerated()), id: \.element.id) { index, task in
                        NightTaskRow(number: index + 1, task: task, running: shift.state == .running) { message = $0 }
                    }
                }
                if shift.state != .running {
                    HStack {
                        Button("Worktrees…") { AgentWorktreesWindow.show() }
                            .help("Remove the worktrees and branches you're done with")
                        Spacer()
                        Button("Forget This Shift") { runner.forget(shift.id) }
                            .help("Takes it off the list. Its worktrees and branches stay.")
                    }
                }
            }
            .padding(16)
        }
    }
}

extension NightTask.State {
    var color: Color {
        switch self {
        case .waiting, .stopped: return Tellurion.dim
        case .working, .checking: return Tellurion.gold
        case .finished: return Tellurion.live
        case .checkFailed, .needsYou, .overBudget: return Tellurion.warn
        case .failed: return Tellurion.danger
        }
    }
}

private struct NightTaskRow: View {
    let number: Int
    let task: NightTask
    let running: Bool
    let report: (String?) -> Void
    @ObservedObject private var runner = NightShiftRunner.shared
    @State private var merging = false
    @State private var merged = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)").font(Tellurion.mono(.caption)).foregroundColor(Tellurion.dim).frame(width: 18, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                        .fixedSize(horizontal: false, vertical: true)
                    let facts = NightShiftReport.facts(task)
                    if !facts.isEmpty {
                        Text(facts).font(Tellurion.font(.caption).monospacedDigit()).foregroundColor(Tellurion.muted)
                    }
                    if !task.note.isEmpty {
                        Text(task.note).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    if task.checkPassed == false, !task.checkSummary.isEmpty {
                        Text("The check: \(task.checkSummary)").font(Tellurion.font(.caption, weight: .regular))
                            .foregroundColor(Tellurion.warn).lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Text((merged || task.merged ? "Merged" : NightShiftReport.label(task)).uppercased())
                    .font(Tellurion.font(.micro, weight: .bold)).kerning(0.8)
                    .foregroundColor(merged || task.merged ? Tellurion.live : task.state.color)
            }
            if task.worktree != nil || runner.surface(for: task) != nil {
                HStack(spacing: 8) {
                    if let surface = runner.surface(for: task) {
                        Button("Open Tab") { TerminalWindows.show(surface) }
                    }
                    if let record = task.worktree, task.files > 0 || task.state.isActive {
                        Button("Show Changes") { AgentWorktreesWindow.showDiff(record) }
                    }
                    if let record = task.worktree, task.state == .finished || task.state == .checkFailed,
                       task.files > 0, !merged, !task.merged {
                        Button(merging ? "Merging…" : "Merge") { merge() }
                            .disabled(merging)
                            .help("Merges \(record.branch) into the branch checked out in the project. A merge with conflicts is taken back.")
                    }
                    if let record = task.worktree {
                        Text(record.branch).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.dim)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                }
                .controlSize(.small)
                .padding(.leading, 28)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tellurionPanel()
    }

    private func merge() {
        merging = true
        runner.merge(task) { problem in
            merging = false
            merged = problem == nil
            report(problem)
        }
    }
}
#endif
