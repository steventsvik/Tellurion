#if os(macOS)
import AppKit
import Combine
import SwiftUI

// MARK: - Windows

/// Keeps one window per id for Mission Control and races.
enum AgentToolWindows {
    private static var windows: [String: NSWindow] = [:]
    private static var closeObservers: [String: NSObjectProtocol] = [:]

    /// `followsDesign`: the view is rebuilt whenever the design changes (and loses its
    /// state). The Design window passes `false`: it recolors itself and keeps its state.
    static func show<V: View>(id: String, title: String, size: NSSize, followsDesign: Bool = true,
                              @ViewBuilder content: () -> V) {
        if let window = windows[id] {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: Tellurion.chrome.isLight ? .aqua : .darkAqua)
        window.backgroundColor = Tellurion.chrome.ink.nsColor
        window.isReleasedWhenClosed = false
        // Open over a full-screen terminal instead of switching to another Space.
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        let motion = WindowMotion()
        let root = ToolWindowContent(motion: motion, content: content())
        if followsDesign {
            window.contentView = NSHostingView(rootView: DesignRoot { root.tellurionWindow() })
        } else {
            let hosting = NSHostingView(rootView: DesignSkin { root })
            hosting.sizingOptions = []  // the window keeps its size; the content scrolls
            window.contentView = hosting
        }
        // Laid out before it's shown, so its first frame is the finished window and not an
        // empty one that fills in.
        window.contentView?.layoutSubtreeIfNeeded()
        place(window, named: frameName(for: id))
        windows[id] = window
        closeObservers[id] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            windows.removeValue(forKey: id)
            if let observer = closeObservers.removeValue(forKey: id) {
                NotificationCenter.default.removeObserver(observer)
            }
            // Drop the SwiftUI view (and its timers) with the window, then the window itself.
            DispatchQueue.main.async { window.contentView = nil }
        }
        present(window)
        // After it is shown, so the first look finds it on screen.
        motion.attach(window)
    }

    /// The name a kind of window's place on screen is kept under. A window per project or
    /// per race shares one place with the others of its kind, so there's no entry kept for
    /// every folder you ever opened one for.
    static func frameName(for id: String) -> String {
        let kind = id.contains("/") || id.count > 40 || id.contains(where: \.isNumber)
            ? String(id.split(separator: "-").first ?? Substring(id)) : id
        return "TellurionTool-" + kind
    }

    /// Where you left this kind of window last time; the first time, over the window you
    /// opened it from, not wherever the main display's middle happens to be.
    private static func place(_ window: NSWindow, named name: String) {
        if !window.setFrameUsingName(name) {
            if let from = (NSApp.keyWindow ?? NSApp.mainWindow)?.frame, from.width > 0 {
                let size = window.frame.size
                window.setFrameOrigin(NSPoint(x: from.midX - size.width / 2, y: from.midY - size.height / 2))
            } else {
                window.center()
            }
        }
        // From here on its place is kept as it's moved and resized. AppKit puts a window
        // whose display has gone back on a screen that's there.
        window.setFrameAutosaveName(name)
    }

    /// Fades the window in over a moment instead of having it snap onto the screen.
    private static func present(_ window: NSWindow) {
        guard !Motion.isReduced else { return window.makeKeyAndOrderFront(nil) }
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }
    }

    static func close(id: String) {
        windows[id]?.close()
    }

    /// The design changed: the open windows' backing color follows (their views rebuild themselves).
    static func designDidChange() {
        for window in windows.values {
            window.appearance = NSAppearance(named: Tellurion.chrome.isLight ? .aqua : .darkAqua)
            window.backgroundColor = Tellurion.chrome.ink.nsColor
        }
    }

    static func isOpen(_ id: String) -> Bool {
        windows[id]?.isVisible == true
    }
}

/// A tool window's content, told whether the window can be seen (`tellurionOnScreen`): a
/// view that polls rests while its window is covered, minimized or on another Space.
private struct ToolWindowContent<Content: View>: View {
    @ObservedObject var motion: WindowMotion
    let content: Content

    var body: some View {
        content.environment(\.tellurionOnScreen, motion.active || TestHooks.drawsHidden)
    }
}

extension AgentRaces {
    static func showSetup(from owner: BaseTerminalController) {
        guard TellurionSettings.isOn(.races) else { return }
        AgentToolWindows.show(id: "race-setup", title: "Race Agents", size: NSSize(width: 520, height: 600)) {
            AgentRaceSetupView(owner: owner, folder: owner.focusedSurface?.pwd)
        }
    }

    static func show(_ race: AgentRace, from owner: BaseTerminalController?) {
        AgentToolWindows.show(id: "race-\(race.id)", title: "Race · \(race.repoName)", size: NSSize(width: 1180, height: 760)) {
            AgentRaceView(race: race, owner: owner)
        }
    }
}

// MARK: - Setup

private struct AgentRaceSetupView: View {
    /// Weak, as in every window apart from the tab's own: held, its closed tab would go on.
    weak var owner: BaseTerminalController?
    let folder: String?

    @State private var task = ""
    @State private var claude = 1
    @State private var codex = 1
    @State private var includeChanges = true
    @State private var judged = AgentRaceReferee.judgesAutomatically
    @State private var starting = false
    @State private var error: String?
    /// The folder's repository, for its track record; found once the window is up.
    @State private var root: String?
    @State private var advice: AgentRaceScores.Advice?

    private var total: Int { claude + codex }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "flag.checkered.2.crossed").font(Tellurion.font(.large)).foregroundColor(.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Race agents").font(Tellurion.font(.title))
                    Text("Each agent gets its own copy of the project. Compare the results and keep the best.")
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Task").font(Tellurion.font(.label))
                TextEditor(text: $task)
                    .font(Tellurion.font(.body))
                    .frame(height: 110)
                    .padding(4)
                    .background(Rectangle().fill(Tellurion.text.opacity(0.05)))
                    .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).stroke(Tellurion.text.opacity(0.15)))
            }
            HStack(spacing: 18) {
                contestantStepper(.claude, value: $claude)
                contestantStepper(.codex, value: $codex)
            }
            if let advice {
                AgentRaceAdviceLine(advice: advice) {
                    claude = advice.count(.claude)
                    codex = advice.count(.codex)
                }
            }
            Toggle("Include my uncommitted changes", isOn: $includeChanges)
                .font(Tellurion.font(.label))
            Toggle("Judge it when everyone has finished", isOn: $judged)
                .font(Tellurion.font(.label))
                .help("The project's check runs in each copy, then your Claude Code or Codex compares the entries without knowing whose is whose and recommends one. You still choose what to keep.")
                .onChange(of: judged) { AgentRaceReferee.judgesAutomatically = $0 }
            Text("Project: \(folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "unknown folder")")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            if let error {
                Text(error).font(Tellurion.font(.label)).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            AgentRaceTrackRecord(root: root)
            Spacer(minLength: 0)
            HStack {
                Button("Scoreboard…") { AgentRaceScores.showScoreboard() }
                Spacer()
                Button("Cancel") { AgentToolWindows.close(id: "race-setup") }
                    .keyboardShortcut(.cancelAction)
                Button(starting ? "Setting up…" : "Start race (\(total) agents)") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(starting || total < 2 || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || folder == nil)
            }
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 560)
        .onAppear(perform: findRoot)
        // The suggestion follows the task once typing pauses. It never moves the steppers itself.
        .task(id: [task, root ?? ""]) {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            let found = AgentRaceScores.advice(forTask: task, root: root)
            if found != advice { advice = found }
        }
    }

    private func findRoot() {
        guard let folder, root == nil else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let found = AgentTools.repoRoot(of: folder)
            DispatchQueue.main.async { root = found }
        }
    }

    private func contestantStepper(_ kind: VerticalTabAgentKind, value: Binding<Int>) -> some View {
        HStack(spacing: 7) {
            AgentBadge(kind: kind, size: 20)
            Stepper("\(kind.displayName) × \(value.wrappedValue)", value: value, in: 0...3)
                .font(Tellurion.font(.label))
        }
    }

    private func start() {
        guard let folder else { return }
        guard let owner = owner ?? TerminalWindows.front else {
            error = "Open a terminal window first."
            return
        }
        starting = true
        error = nil
        let task = self.task.trimmingCharacters(in: .whitespacesAndNewlines)
        AgentRaces.shared.start(task: task, folder: folder, counts: [.claude: claude, .codex: codex],
                                includeChanges: includeChanges, from: owner) { result in
            starting = false
            switch result {
            case .success(let race):
                AgentToolWindows.close(id: "race-setup")
                AgentRaces.show(race, from: owner)
            case .failure(let failure):
                error = failure.message
            }
        }
    }
}

// MARK: - Compare

private struct AgentRaceView: View {
    let race: AgentRace
    weak var owner: BaseTerminalController?

    @ObservedObject private var races = AgentRaces.shared
    @ObservedObject private var referee = AgentRaceReferee.shared
    @State private var diffs: [String: AgentRaceDiff] = [:]
    @State private var message: String?
    @State private var tick = Date()
    @Environment(\.tellurionOnScreen) private var onScreen
    private let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
    private static let started = RelativeDateTimeFormatter()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 1) {
                ForEach(race.contestants) { contestant in
                    column(contestant)
                }
            }
            .background(Tellurion.text.opacity(0.08))
        }
        .frame(minWidth: 700, minHeight: 420)
        .onAppear(perform: refresh)
        .onReceive(timer) { now in
            // Each refresh runs git in every copy: not while nobody can see the result. The
            // referee follows the agents by itself.
            guard onScreen else { return }
            tick = now
            refresh()
        }
        .onChange(of: onScreen) { visible in
            guard visible else { return }
            tick = Date()
            refresh()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "flag.checkered.2.crossed").font(Tellurion.font(.large)).foregroundColor(.purple)
            VStack(alignment: .leading, spacing: 3) {
                Text(race.task).font(Tellurion.font(.heading)).lineLimit(2)
                Text("\(race.repoName) · started \(Self.started.localizedString(for: race.created, relativeTo: tick))")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                if let message {
                    Text(message).font(Tellurion.font(.label)).foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                verdictLine
            }
            Spacer()
            Picker("Kind of task", selection: Binding(get: { races.category(of: race) },
                                                      set: { races.setCategory($0, for: race) })) {
                ForEach(AgentRaceCategory.allCases) { category in
                    Text(category.label).tag(category)
                }
            }
            .fixedSize()
            .help("What the scoreboard counts this race as when you keep a winner. Change it if it's wrong.")
            Button {
                referee.judgeAgain(race)
            } label: { Label(referee.judging.contains(race.id) ? "Judging…" : "Judge", systemImage: "scalemass") }
                .disabled(referee.judging.contains(race.id))
                .help("The project's check and your Claude Code or Codex recommend which entry to keep. The judge isn't told whose entry is whose.")
            if let owner = owner ?? TerminalWindows.front {
                Button {
                    AgentRaces.shared.judge(race, from: owner)
                } label: { Label("Discuss in a tab", systemImage: "bubble.left.and.text.bubble.right") }
                    .help("Opens Claude Code in the project to compare the entries with you")
            }
            Button(role: .destructive) { confirmCleanUp() } label: { Label("Clean up", systemImage: "trash") }
        }
        .padding(.horizontal, 16)
        .padding(.top, 30)
        .padding(.bottom, 12)
    }

    /// The judge's recommendation, or why there isn't one.
    @ViewBuilder private var verdictLine: some View {
        if referee.judging.contains(race.id) {
            Text("Judging the entries…").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
        } else if let verdict = referee.verdicts[race.id] {
            let winner = race.contestants.first { $0.id == verdict.winner }
            let stale = !referee.isCurrent(verdict, for: race)
            VStack(alignment: .leading, spacing: 2) {
                Text((winner.map { "Recommended: \($0.name)" } ?? "No entry recommended")
                     + (stale ? " (before the latest changes)" : ""))
                    .font(Tellurion.font(.body, weight: .semibold))
                    .foregroundColor(stale ? Tellurion.muted : winner == nil ? Tellurion.warn : Tellurion.live)
                Text(verdict.judge.isEmpty ? verdict.reason : "\(verdict.reason) Judged by \(verdict.judge).")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .padding(.top, 3)
        } else if let problem = referee.problems[race.id] {
            Text("Not judged: \(problem)").font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                .lineLimit(3).textSelection(.enabled)
        }
    }

    @ViewBuilder private func checkLine(_ contestant: AgentRace.Contestant) -> some View {
        switch referee.check(for: race, contestant) {
        case .running?:
            Text("Running the project's check…").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        case .passed?:
            Text("Check passed").font(Tellurion.font(.caption)).foregroundColor(Tellurion.live)
        case .failed(let why)?:
            Text("Check failed: \(why)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.danger)
                .lineLimit(2).help(why)
        case .unknown(let why)?:
            Text("Check didn't run: \(why)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
                .lineLimit(2).help(why)
        case nil:
            EmptyView()
        }
    }

    private func column(_ contestant: AgentRace.Contestant) -> some View {
        let diff = diffs[contestant.id]
        let info = races.activity(for: race, contestant)
        let verdict = referee.verdicts[race.id]
        let recommended = referee.recommended(in: race) == contestant.id
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    AgentBadge(kind: contestant.kind, size: 22)
                    Text(contestant.name).font(Tellurion.font(.body))
                    Spacer()
                    AgentStatusPill(activity: info?.activity, closed: races.surface(for: race, contestant) == nil)
                }
                if let diff {
                    Text(diff.files.isEmpty ? "No changes yet" :
                            "\(diff.files.count) file\(diff.files.count == 1 ? "" : "s") · +\(diff.added) −\(diff.removed)")
                        .font(Tellurion.font(.caption).monospacedDigit()).foregroundColor(Tellurion.muted)
                }
                checkLine(contestant)
                if let note = verdict?.notes[contestant.id], !(note.good + note.risks).isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        if !note.good.isEmpty {
                            Text("+ \(note.good)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.text)
                        }
                        if !note.risks.isEmpty {
                            Text("− \(note.risks)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    Button(recommended ? "Keep the recommended one" : "Keep this one") { keep(contestant) }
                        .buttonStyle(TellurionButtonStyle(prominent: recommended))
                        .disabled(diff?.files.isEmpty ?? true)
                    if let surface = races.surface(for: race, contestant) {
                        Button(TerminalWindows.controller(for: surface) is BoardController ? "Show tile" : "Open tab") {
                            TerminalWindows.show(surface)
                        }
                    }
                }
                .controlSize(.small)
            }
            .padding(12)
            Divider()
            AgentDiffView(text: diff?.text ?? "", error: diff?.error)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Tellurion.ink)
    }

    /// The copies whose changes are being read right now.
    @State private var reading: Set<String> = []

    private func refresh() {
        referee.look(at: race)
        // One at a time for each copy: in a big project a diff can take longer than the
        // wait before the next, and they'd queue up ahead of Keep and Clean Up.
        for contestant in race.contestants where !reading.contains(contestant.id) {
            reading.insert(contestant.id)
            AgentRaces.shared.diff(contestant) { diff in
                reading.remove(contestant.id)
                if diffs[contestant.id] != diff { diffs[contestant.id] = diff }
            }
        }
    }

    private func keep(_ contestant: AgentRace.Contestant) {
        let alert = NSAlert()
        alert.messageText = "Keep \(contestant.name)'s changes?"
        alert.informativeText = "Its changes will be applied to \(race.repoName). They'll show up as uncommitted changes you can review before committing."
        alert.addButton(withTitle: "Apply changes")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AgentRaces.shared.keep(contestant, of: race) { error in
            if let error {
                message = error
            } else {
                message = nil
                let done = NSAlert()
                done.messageText = "Applied \(contestant.name)'s changes to \(race.repoName)"
                done.informativeText = "Clean up the race now? This closes its tabs and deletes the other copies."
                done.addButton(withTitle: "Clean up")
                done.addButton(withTitle: "Keep race open")
                if done.runModal() == .alertFirstButtonReturn {
                    AgentRaces.shared.cleanUp(race)
                    AgentToolWindows.close(id: "race-\(race.id)")
                }
            }
        }
    }

    private func confirmCleanUp() {
        let alert = NSAlert()
        alert.messageText = "Clean up this race?"
        alert.informativeText = "Closes the race's tabs and deletes every copy and its branch. Your real project isn't touched. Changes you haven't kept are lost."
        alert.addButton(withTitle: "Clean up")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AgentRaces.shared.cleanUp(race)
        AgentToolWindows.close(id: "race-\(race.id)")
    }
}

/// A unified diff with added lines green, removed lines red and file headers emphasized.
struct AgentDiffView: View {
    let text: String
    let error: String?

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.vertical, .horizontal]) {
                Group {
                    if let error {
                        Text(error).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).padding(12)
                    } else if text.isEmpty {
                        Text("Nothing changed yet.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).padding(12)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                row(line)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                // A two-way scroll view centers smaller content; pin it to the top left.
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
            }
        }
    }

    private var lines: [Substring] {
        Array(text.split(separator: "\n", omittingEmptySubsequences: false).prefix(6000))
    }

    @ViewBuilder
    private func row(_ line: Substring) -> some View {
        if line.hasPrefix("diff --git") {
            let path = line.split(separator: " ").last.map { String($0.dropFirst(2)) } ?? String(line)
            Text(path)
                .font(Tellurion.font(.label))
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Tellurion.text.opacity(0.08))
                .padding(.top, 6)
        } else if line.hasPrefix("index ") || line.hasPrefix("--- ") || line.hasPrefix("+++ ")
                    || line.hasPrefix("new file") || line.hasPrefix("deleted file") {
            EmptyView()
        } else {
            let color: Color? = line.hasPrefix("+") ? .green : line.hasPrefix("-") ? .red : nil
            Text(line.isEmpty ? " " : String(line))
                .font(Tellurion.font(.caption))
                .foregroundColor(line.hasPrefix("@@") ? .purple : color ?? .primary.opacity(0.85))
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .background((color ?? .clear).opacity(0.12))
        }
    }
}

/// Colored status label for an agent, shared by the race view and Mission Control.
struct AgentStatusPill: View {
    let activity: VerticalTabAgentActivity?
    var closed = false
    /// "WORKING", for title bars.
    var caps = false

    var body: some View {
        Text(caps ? label.uppercased() : label)
            .font(Tellurion.font(caps ? .micro : .caption, weight: caps ? .bold : .regular))
            .foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Rectangle().fill(color.opacity(0.15)))
    }

    private var label: String {
        if closed { return "Tab closed" }
        return activity?.label ?? "Starting"
    }

    static func color(_ activity: VerticalTabAgentActivity?) -> Color {
        switch activity {
        case .working: return Color(red: 0.36, green: 0.62, blue: 1.0)
        case .needsPermission: return .orange
        case .needsInput: return .yellow
        case .done: return .green
        case .failed: return .red
        case .ready, .none: return .secondary
        }
    }

    private var color: Color { closed ? .secondary : Self.color(activity) }
}
#endif
