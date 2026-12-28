#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Best-of-N: several agents take the same task at once, each in its own git worktree (a
/// separate copy of the project on its own branch), so they can't interfere with each other
/// or with the user's files. Their results are compared side by side, and the chosen one's
/// changes are applied to the real project.
struct AgentRace: Codable, Identifiable, Equatable {
    struct Contestant: Codable, Identifiable, Equatable {
        /// e.g. "claude-1".
        let id: String
        let agent: String
        let worktree: String
        let branch: String
        /// Commit holding the starting point (HEAD plus any uncommitted changes that were copied in).
        let baseline: String

        var kind: VerticalTabAgentKind { VerticalTabAgentKind(id: agent) }
        var name: String {
            let number = id.split(separator: "-").last.map(String.init) ?? ""
            return "\(kind.displayName) \(number)"
        }
    }

    let id: String
    let task: String
    let repoRoot: String
    let directory: String
    let created: Date
    let contestants: [Contestant]

    var repoName: String { (repoRoot as NSString).lastPathComponent }

    /// Whether a race read from `folder` is one this app could have written there. The file
    /// is plain JSON any program running as you can write, and what's in it becomes git
    /// arguments and the folder that Clean Up deletes: its folder is the one it was found
    /// in, the copies are inside that, and commits and branches are what they say they are.
    func isSound(in folder: URL) -> Bool {
        let home = folder.path.hasSuffix("/") ? String(folder.path.dropLast()) : folder.path
        guard id == folder.lastPathComponent, directory == home || directory == home + "/",
              repoRoot.hasPrefix("/"), (1...12).contains(contestants.count),
              Set(contestants.map(\.id)).count == contestants.count else { return false }
        return contestants.allSatisfy { contestant in
            AgentWorktrees.isCommit(contestant.baseline) && AgentWorktrees.isValidBranch(contestant.branch)
                && AgentWorktrees.isInside(contestant.worktree, home)
                && contestant.id.range(of: #"^[a-z0-9]+-[0-9]{1,3}\z"#, options: .regularExpression) != nil
        }
    }
}

/// Changes one contestant has made since the baseline.
struct AgentRaceDiff: Equatable {
    var files: [(path: String, added: Int, removed: Int)] = []
    var text = ""
    var error: String?

    var added: Int { files.reduce(0) { $0 + $1.added } }
    var removed: Int { files.reduce(0) { $0 + $1.removed } }

    static func == (a: AgentRaceDiff, b: AgentRaceDiff) -> Bool {
        a.text == b.text && a.error == b.error && a.files.map(\.path) == b.files.map(\.path)
    }
}

final class AgentRaces: ObservableObject {
    static let shared = AgentRaces()

    @Published private(set) var races: [AgentRace] = []
    /// Contestant terminals (tabs, or tiles on a board) opened in this run of the app, by race
    /// id + contestant id.
    private var tabs: [String: Weak<Ghostty.SurfaceView>] = [:]
    /// The kind of task each race is, where the user corrected it in the race window.
    @Published private(set) var corrected: [String: AgentRaceCategory] = [:]
    /// What the wording of each race's task says it is, worked out once.
    private var classified: [String: AgentRaceCategory] = [:]
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.races", qos: .userInitiated)

    static var directory: URL { AgentTools.root.appendingPathComponent("races", isDirectory: true) }

    private init() {
        load()
    }

    /// Races survive restarts (their worktrees are on disk), so they can still be compared and cleaned up.
    /// Read on the race queue: a folder per race, and this runs as the app starts.
    private func load() {
        queue.async {
            let saved = Self.saved()
            DispatchQueue.main.async {
                // A race started before the read finished is already in the list.
                let known = Set(self.races.map(\.id))
                self.races = (self.races + saved.filter { !known.contains($0.id) }).sorted { $0.created > $1.created }
            }
        }
    }

    /// The races on disk.
    private static func saved() -> [AgentRace] {
        OffMain.require("reading the saved races")
        let dirs = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("race.json")),
                  let race = try? decoder.decode(AgentRace.self, from: data), race.isSound(in: dir) else { return nil }
            return race
        }
    }

    /// The contestant's terminal, while it's open.
    func surface(for race: AgentRace, _ contestant: AgentRace.Contestant) -> Ghostty.SurfaceView? {
        guard let surface = tabs["\(race.id)/\(contestant.id)"]?.value,
              TerminalWindows.controller(for: surface) != nil else { return nil }
        return surface
    }

    func activity(for race: AgentRace, _ contestant: AgentRace.Contestant) -> VerticalTabAgentInfo? {
        surface(for: race, contestant).flatMap { VerticalTabsAgents.shared.info(for: $0) }
    }

    /// The kind of task the race is, for the scoreboard: the user's correction, or else what
    /// the task's wording says.
    func category(of race: AgentRace) -> AgentRaceCategory {
        if let category = corrected[race.id] ?? classified[race.id] { return category }
        let category = AgentRaceCategory.classify(race.task)
        classified[race.id] = category
        return category
    }

    func setCategory(_ category: AgentRaceCategory, for race: AgentRace) {
        corrected[race.id] = category
    }

    /// What's known about each contestant right now, by contestant id, for the scoreboard.
    private func facts(of race: AgentRace) -> [String: AgentRaceFacts] {
        var facts: [String: AgentRaceFacts] = [:]
        for contestant in race.contestants {
            guard let surface = surface(for: race, contestant) else { continue }
            // The check as it ran in this contestant's own copy; a pane's own result is about
            // the project the race was started from, not this copy.
            let passed = AgentRaceReferee.shared.check(for: race, contestant)?.passed
            facts[contestant.id] = AgentRaceFacts(info: VerticalTabsAgents.shared.info(for: surface),
                                                  checkPassed: passed ?? AgentRaceScores.checkPassed(surface))
        }
        return facts
    }

    /// The scoreboard's record of the race as it stands. Runs git and reads the ends of the
    /// transcripts, so it's for the race queue.
    private static func scoreRecord(_ race: AgentRace, category: AgentRaceCategory, winner: String?,
                                    facts: [String: AgentRaceFacts]) -> AgentRaceRecord {
        var diffs: [String: AgentRaceDiff] = [:]
        for contestant in race.contestants {
            diffs[contestant.id] = computeDiff(contestant, binary: true).diff
        }
        return AgentRaceRecord(race: race, category: category, winner: winner,
                               facts: facts.mapValues { $0.resolvingModel() }, diffs: diffs)
    }

    /// A race terminal: a purple tab, or a tile when the race was started from a board.
    private func open(_ config: Ghostty.SurfaceConfiguration, title: String, from owner: BaseTerminalController) -> Ghostty.SurfaceView? {
        guard let surface = TerminalWindows.newTerminal(owner.ghostty, from: owner, config: config, title: title) else { return nil }
        (TerminalWindows.controller(for: surface)?.window as? TerminalWindow)?.tabColor = .purple
        return surface
    }

    // MARK: Starting

    /// Creates a worktree per contestant, then opens a tab for each running its agent on the task.
    func start(task: String, folder: String, counts: [VerticalTabAgentKind: Int], includeChanges: Bool,
               from owner: BaseTerminalController, completion: @escaping (Result<AgentRace, RaceError>) -> Void) {
        queue.async {
            let result = Self.prepare(task: task, folder: folder, counts: counts, includeChanges: includeChanges)
            DispatchQueue.main.async {
                if case .success(let race) = result {
                    self.races.insert(race, at: 0)
                    self.openTabs(for: race, from: owner)
                }
                completion(result)
            }
        }
    }

    struct RaceError: Error { let message: String }

    private static func prepare(task: String, folder: String, counts: [VerticalTabAgentKind: Int],
                                includeChanges: Bool) -> Result<AgentRace, RaceError> {
        guard let root = AgentTools.repoRoot(of: folder) else {
            return .failure(RaceError(message: "This folder isn't in a git repository. Races need git to make separate copies (run `git init` and make a commit first)."))
        }
        let head = AgentTools.git(["rev-parse", "HEAD"], in: root)
        guard head.ok else {
            return .failure(RaceError(message: "The repository has no commits yet. Make a first commit, then start the race."))
        }
        let headSHA = head.output.trimmingCharacters(in: .whitespacesAndNewlines)

        // Uncommitted work: tracked changes as a stash commit, untracked files copied over.
        let stash = includeChanges
            ? AgentTools.git(["stash", "create"], in: root).output.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let untracked = includeChanges
            ? AgentTools.git(["ls-files", "--others", "--exclude-standard", "-z"], in: root).output
                .split(separator: "\0").map(String.init) : []

        let stamp = AgentTools.timestamp()
        let id = "\((root as NSString).lastPathComponent)-\(stamp)"
        let dir = directory.appendingPathComponent(id, isDirectory: true)
        let fm = FileManager.default
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            return .failure(RaceError(message: "Couldn't create \(dir.path): \(error.localizedDescription)"))
        }

        var contestants: [AgentRace.Contestant] = []
        for kind in AgentHandoff.targets {
            for n in 0..<(counts[kind] ?? 0) {
                let cid = "\(kind.rawValue)-\(n + 1)"
                let worktree = dir.appendingPathComponent(cid).path
                let branch = "race/\(stamp)/\(cid)"
                let add = AgentTools.git(["worktree", "add", "-q", "-b", branch, worktree, headSHA], in: root)
                guard add.ok else {
                    return .failure(RaceError(message: "git worktree failed: \(add.error)"))
                }
                if !stash.isEmpty {
                    AgentTools.git(["stash", "apply", "--quiet", stash], in: worktree)
                }
                for path in untracked {
                    let target = (worktree as NSString).appendingPathComponent(path)
                    try? fm.createDirectory(atPath: (target as NSString).deletingLastPathComponent,
                                            withIntermediateDirectories: true)
                    try? fm.copyItem(atPath: (root as NSString).appendingPathComponent(path), toPath: target)
                }
                // Commit the starting point so each agent's diff shows only its own work.
                AgentTools.git(["add", "-A"], in: worktree)
                AgentTools.git(["-c", "user.name=Tellurion", "-c", "user.email=race@ghostty-extreme.local",
                                "commit", "-q", "--no-verify", "--allow-empty", "-m", "Race baseline"], in: worktree)
                let baseline = AgentTools.git(["rev-parse", "HEAD"], in: worktree).output
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                contestants.append(.init(id: cid, agent: kind.rawValue, worktree: worktree, branch: branch, baseline: baseline))
            }
        }

        let prompt = """
        \(task)

        (You're one of several agents working on this same task independently, each in a separate copy of the \
        project. Work only inside this folder. When you're done, give a short summary of what you changed and why.)
        """
        try? prompt.write(to: dir.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)

        let race = AgentRace(id: id, task: task, repoRoot: root, directory: dir.path, created: Date(), contestants: contestants)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        StoredFile.write(json: race, to: dir.appendingPathComponent("race.json"), what: "an agent race",
                         log: StoredFile.logger("Race"), encoder: encoder)
        return .success(race)
    }

    private func openTabs(for race: AgentRace, from owner: BaseTerminalController) {
        let promptFile = URL(fileURLWithPath: race.directory).appendingPathComponent("task.md")
        for contestant in race.contestants {
            var config = Ghostty.SurfaceConfiguration()
            config.workingDirectory = contestant.worktree
            config.initialInput = AgentTools.agentCommand(contestant.kind, promptFile: promptFile)
            AgentTrust.prepare(folder: contestant.worktree, agent: contestant.kind, worktreeOf: race.repoRoot)
            guard let surface = open(config, title: "Race · \(contestant.name)", from: owner) else { continue }
            tabs["\(race.id)/\(contestant.id)"] = Weak(surface)
        }
        // Stay on the tab the race was started from; the compare window shows progress.
        owner.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Comparing

    /// Everything the contestant changed since the baseline, including new files. Doesn't touch
    /// git's index, so it's safe while the agent is still working.
    func diff(_ contestant: AgentRace.Contestant, completion: @escaping (AgentRaceDiff) -> Void) {
        queue.async {
            let result = Self.computeDiff(contestant, binary: false)
            DispatchQueue.main.async { completion(result.diff) }
        }
    }

    private static func computeDiff(_ c: AgentRace.Contestant, binary: Bool) -> (diff: AgentRaceDiff, patch: String) {
        var diff = AgentRaceDiff()
        guard FileManager.default.fileExists(atPath: c.worktree) else {
            diff.error = "This copy was deleted."
            return (diff, "")
        }
        let flags = (binary ? ["--binary"] : ["--no-color"]) + AgentTools.diffGuards
        var patch = AgentTools.git(["diff"] + flags + [c.baseline], in: c.worktree).output
        for line in AgentTools.git(["diff"] + AgentTools.diffGuards + ["--numstat", c.baseline], in: c.worktree).output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 2)
            guard parts.count == 3 else { continue }
            diff.files.append((String(parts[2]), Int(parts[0]) ?? 0, Int(parts[1]) ?? 0))
        }
        let untracked = AgentTools.git(["ls-files", "--others", "--exclude-standard", "-z"], in: c.worktree).output
            .split(separator: "\0").map(String.init)
        for path in untracked.prefix(200) {
            let added = AgentTools.git(["diff", "--no-index"] + flags + ["--", "/dev/null", path], in: c.worktree).output
            patch += added
            let lines = added.split(separator: "\n").filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count
            diff.files.append((path, lines, 0))
        }
        diff.text = binary ? "" : AgentTools.clip(patch, 400_000)
        return (diff, patch)
    }

    /// Applies the contestant's changes to the real project's working tree. When that works,
    /// the race is decided and goes on the scoreboard with this contestant as the winner.
    func keep(_ contestant: AgentRace.Contestant, of race: AgentRace, completion: @escaping (String?) -> Void) {
        let facts = self.facts(of: race)
        let category = self.category(of: race)
        queue.async {
            let patch = Self.computeDiff(contestant, binary: true).patch
            guard !patch.isEmpty else {
                DispatchQueue.main.async { completion("\(contestant.name) hasn't changed anything yet.") }
                return
            }
            let file = URL(fileURLWithPath: race.directory).appendingPathComponent("\(contestant.id).patch")
            try? patch.write(to: file, atomically: true, encoding: .utf8)
            let result = AgentTools.git(["apply", "--whitespace=nowarn", file.path], in: race.repoRoot)
            let record = result.ok ? Self.scoreRecord(race, category: category, winner: contestant.id, facts: facts) : nil
            DispatchQueue.main.async {
                if let record { AgentRaceScores.shared.record(record) }
                completion(result.ok ? nil : """
                The changes don't apply cleanly to your project (it probably changed since the race started).

                \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))

                The patch is saved at \(file.path), and the work is on branch \(contestant.branch).
                """)
            }
        }
    }

    /// Opens Claude Code in the project with a prompt to compare every contestant's work.
    func judge(_ race: AgentRace, from owner: BaseTerminalController) {
        let entries = race.contestants.map {
            "- \($0.name): folder \($0.worktree), compare with `git -C \(AgentTools.shellQuote($0.worktree)) diff \($0.baseline)` plus any new untracked files"
        }.joined(separator: "\n")
        let prompt = """
        Several coding agents each solved the same task independently, in separate copies of this project.

        The task:
        \(race.task)

        Their work:
        \(entries)

        Compare the solutions. For each one, say what it does well and what's wrong or risky (bugs, missing edge \
        cases, unnecessary changes). Then recommend which one to keep and why, and anything worth borrowing from \
        the others. Don't modify any files.
        """
        guard let file = AgentTools.writePrompt(prompt, folder: "races/\(race.id)", name: "judge.md") else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = race.repoRoot
        config.initialInput = AgentTools.agentCommand(.claude, promptFile: file)
        _ = open(config, title: "Race · Judge", from: owner)
    }

    /// Closes the race's tabs, deletes its worktrees and branches, and forgets it. A race
    /// nobody was kept from goes on the scoreboard as one without a winner, if anyone finished.
    func cleanUp(_ race: AgentRace) {
        let undecided = !AgentRaceScores.shared.isDecided(race.id)
        let facts = undecided ? self.facts(of: race) : [:]
        let category = self.category(of: race)
        corrected.removeValue(forKey: race.id)
        classified.removeValue(forKey: race.id)
        AgentRaceReferee.shared.forget(race)
        for contestant in race.contestants {
            if let surface = surface(for: race, contestant) { TerminalWindows.close(surface) }
            tabs.removeValue(forKey: "\(race.id)/\(contestant.id)")
        }
        races.removeAll { $0.id == race.id }
        queue.async {
            if undecided, facts.values.contains(where: { $0.activity == .done }) {
                let record = Self.scoreRecord(race, category: category, winner: nil, facts: facts)
                if record.countsWithoutWinner {
                    DispatchQueue.main.async { AgentRaceScores.shared.record(record) }
                }
            }
            for contestant in race.contestants {
                AgentTools.git(["worktree", "remove", "--force", contestant.worktree], in: race.repoRoot)
                AgentTools.git(["branch", "-D", contestant.branch], in: race.repoRoot)
            }
            AgentTools.git(["worktree", "prune"], in: race.repoRoot)
            try? FileManager.default.removeItem(atPath: race.directory)
        }
    }
}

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
