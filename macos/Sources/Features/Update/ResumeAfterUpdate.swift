#if os(macOS)
import CryptoKit
import AppKit

/// Brings back what was running when Tellurion restarts to install an update.
///
/// Right before the relaunch, every pane's Claude Code or Codex session and every localhost
/// server is written to a small file, and macOS is told to keep the windows for this one
/// quit (it restores tabs, splits and folders). After the relaunch, each agent is resumed in
/// its own pane (`claude --resume <id>`, `codex resume <id>`) and each server is started
/// again in its tab. A pane whose window didn't come back gets a new tab instead. A project's
/// orchestrator that was working carries on with its run once its agents are back.
enum ResumeAfterUpdate {
    struct Entry: Codable {
        enum Kind: String, Codable { case claude, codex, localhost, orchestrator }
        let kind: Kind
        /// The pane it ran in; restored windows keep their panes' ids. Empty for an orchestrator.
        let surface: String
        /// Where it ran; for an orchestrator, its project's root.
        let cwd: String?
        /// The agent's session id, the server's command, or the orchestrator's run.
        let value: String
        /// The Venice model a Codex pane ran on, so it comes back on Venice and not on another
        /// provider ("" if it was given on its command line).
        var venice: String?
        /// The model on this Mac a Codex pane ran on, and Codex's name for its host ("ollama"),
        /// so it comes back there and not on another provider.
        var localModel: String?
        var localProvider: String?
    }

    private struct Plan: Codable {
        let saved: Date
        let entries: [Entry]
    }

    static let sealKey = "ResumeAfterUpdateSeal"

    /// A plan's fingerprint.
    static func seal(_ plan: Data) -> String {
        SHA256.hash(data: plan).map { String(format: "%02x", $0) }.joined()
    }

    private static var file: URL { AgentTools.root.appendingPathComponent("resume-after-update.json") }

    /// A plan older than this is from an update that never finished; it's ignored.
    private static let maxAge: TimeInterval = 30 * 60
    /// The most orchestrators carried on from one plan: one per project you had going.
    static let mostOrchestrators = 12
    /// How long the agents typed back into their panes get to start before their
    /// orchestrator is told where they are.
    private static let orchestratorDelay: TimeInterval = 6

    // MARK: Before the relaunch

    /// What's running now, pane by pane.
    static func entries() -> [Entry] {
        var result: [Entry] = []
        for controller in TerminalController.all {
            if TellurionSettings.isOn(.localhost), let session = LocalhostSessions.shared.session(for: controller),
               let surface = controller.surfaceTree.first {
                result.append(Entry(kind: .localhost, surface: surface.id.uuidString, cwd: session.cwd, value: session.command))
                continue
            }
            for surface in controller.surfaceTree {
                // A session known only by name so far: its file may be there by now.
                VerticalTabsAgents.shared.settleAwaitedTranscript(for: surface)
                guard let info = VerticalTabsAgents.shared.info(for: surface), let id = session(for: info) else { continue }
                let kind: Entry.Kind = info.kind == .claude ? .claude : .codex
                result.append(Entry(kind: kind, surface: surface.id.uuidString, cwd: surface.pwd, value: id, venice: info.veniceModel,
                                    localModel: info.localCodex?.model, localProvider: info.localCodex?.provider))
            }
        }
        if TellurionSettings.isOn(.orchestrator) { result += orchestrators(ClassicOrchestrators.shared.workingRuns) }
        return result
    }

    /// The orchestrators that were working, as entries: each project's root and its run.
    static func orchestrators(_ working: [(root: String, run: UUID)]) -> [Entry] {
        working.prefix(mostOrchestrators).map { Entry(kind: .orchestrator, surface: "", cwd: $0.root, value: $0.run.uuidString) }
    }

    /// The session id a Claude Code or Codex pane can be resumed with.
    static func session(for info: VerticalTabAgentInfo) -> String? {
        switch info.kind {
        case .claude:
            // Claude Code names its transcript after the session: <id>.jsonl.
            guard let path = info.transcriptPath else { return nil }
            let id = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return UUID(uuidString: id) != nil ? id : nil
        case .codex:
            guard let id = info.codexSessionID, UUID(uuidString: id) != nil else { return nil }
            return id
        default:
            return nil
        }
    }

    /// Called right before the app quits to relaunch into the update.
    static func prepare() {
        let entries = entries()
        if !entries.isEmpty {
            // Without it the agents aren't resumed after the relaunch, so a failure is logged.
            StoredFile.write(json: Plan(saved: Date(), entries: entries), to: file, what: "the agents to resume after the update",
                             log: StoredFile.logger("Update"), encoder: JSONEncoder())
            // The plan is a file other programs can write, and it's carried out at the
            // next launch. Its fingerprint goes in the app's own settings, so only the
            // plan written here is.
            UserDefaults.standard.set((try? Data(contentsOf: file)).map(seal), forKey: sealKey)
        }
        // Keep the windows for this quit whatever the system setting says; the next launch
        // sets this back from `window-save-state`.
        UserDefaults.ghostty.setValue(true, forKey: "NSQuitAlwaysKeepsWindows")
        NSApp.invalidateRestorableState()
        for window in NSApp.windows { window.invalidateRestorableState() }
    }

    /// The quit that `prepare` was for was called off: the plan goes, and windows are kept as
    /// `window-save-state` says again.
    static func forget() {
        UserDefaults.standard.removeObject(forKey: sealKey)
        try? FileManager.default.removeItem(at: file)
        if let app = NSApp.delegate as? AppDelegate { AppDelegate.keepWindows(app.ghostty.config.windowSaveState) }
    }

    // MARK: After the relaunch

    /// Called once at launch. Waits for restored windows, then resumes what ran in them.
    @MainActor
    static func resumeIfNeeded() {
        let expected = UserDefaults.standard.string(forKey: sealKey)
        UserDefaults.standard.removeObject(forKey: sealKey)
        guard let data = try? Data(contentsOf: file) else { return }
        try? FileManager.default.removeItem(at: file)
        guard let expected, seal(data) == expected else { return }
        guard let plan = try? JSONDecoder().decode(Plan.self, from: data),
              (0..<maxAge).contains(Date().timeIntervalSince(plan.saved)), !plan.entries.isEmpty else { return }
        let orchestrators = Array(plan.entries.filter { $0.kind == .orchestrator }.prefix(mostOrchestrators))
        resume(plan.entries.filter { $0.kind != .orchestrator }, attempt: 0, orchestrators: orchestrators)
    }

    private static func surface(_ id: String) -> (Ghostty.SurfaceView, TerminalController)? {
        for controller in TerminalController.all {
            for surface in controller.surfaceTree where surface.id.uuidString == id {
                return (surface, controller)
            }
        }
        return nil
    }

    @MainActor
    private static func resume(_ entries: [Entry], attempt: Int, orchestrators: [Entry]) {
        // Restored windows show up shortly after launch; give their shells a moment too.
        let pending = entries.filter { entry in
            guard let (surface, _) = surface(entry.surface) else { return true }
            return surface.surfaceModel == nil || surface.pwd == nil
        }
        if !pending.isEmpty && attempt < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { resume(entries, attempt: attempt + 1, orchestrators: orchestrators) }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated {
            var resumed = 0
            for entry in entries {
                if let (surface, controller) = surface(entry.surface) {
                    switch entry.kind {
                    case .localhost:
                        if let server = command(for: entry),
                           LocalhostSessions.shared.restart(command: server, in: entry.cwd ?? surface.pwd ?? NSHomeDirectory(),
                                                            tab: controller) { resumed += 1 }
                    case .claude, .codex:
                        // A leading space keeps it out of shell history.
                        if let model = surface.surfaceModel, let line = command(for: entry) {
                            Self.run(" \(line)", in: model)
                            resumed += 1
                        }
                    case .orchestrator:
                        break
                    }
                } else {
                    // The window didn't come back: open the session in a new tab.
                    resumed += reopen(entry) ? 1 : 0
                }
            }
            DemoDirector.note("resume after update: \(resumed) of \(entries.count)")
            carryOn(orchestrators)
        } }
    }

    /// Orchestrators carry on last, a moment after their agents were typed back in. What
    /// each may carry on is decided where its own records are (`carryOnAfterUpdate`): this
    /// file only says which projects to look at.
    @MainActor
    private static func carryOn(_ orchestrators: [Entry]) {
        guard !orchestrators.isEmpty, TellurionSettings.isOn(.orchestrator) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + orchestratorDelay) {
            for entry in orchestrators {
                guard let root = entry.cwd else { continue }
                ClassicOrchestrators.shared.carryOnAfterUpdate(root: root, run: entry.value)
            }
        }
    }

    /// Types a command at the shell prompt and presses Enter. Text arrives as a paste, so
    /// a newline inside it wouldn't run it.
    @MainActor
    static func run(_ command: String, in model: Ghostty.Surface) {
        model.sendText(command)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            MainActor.assumeIsolated {
                model.sendKeyEvent(.init(key: .enter, action: .press, text: "\r"))
                model.sendKeyEvent(.init(key: .enter, action: .release))
            }
        }
    }

    /// What an entry types (or, for a server, runs), or nil for one that isn't brought back.
    /// The plan is plain JSON that any program running as you can write, so an agent's
    /// session id must be a real one, and a server's command can't hide control characters.
    static func command(for entry: Entry) -> String? {
        switch entry.kind {
        case .claude:
            return AgentResume.command(.claude, session: entry.value)
        case .codex:
            if entry.localModel != nil || entry.localProvider != nil {
                return AgentResume.command(.codex, session: entry.value, on: .local(provider: entry.localProvider, model: entry.localModel))
            }
            return AgentResume.command(.codex, session: entry.value, on: entry.venice.map { AgentResume.Backend.venice(model: $0) } ?? .plain)
        case .localhost:
            return Ghostty.Shell.containsControlCharacters(entry.value) ? nil : entry.value
        case .orchestrator:
            // Nothing is typed for one: it's carried on inside the app.
            return nil
        }
    }

    private static func reopen(_ entry: Entry) -> Bool {
        let owner = TerminalController.all.first { $0.window?.isVisible == true } ?? TerminalController.all.first
        guard let line = command(for: entry) else { return false }
        if entry.kind == .localhost {
            return LocalhostSessions.shared.start(command: line, in: entry.cwd ?? NSHomeDirectory(), from: owner) != nil
        }
        guard let owner else { return false }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = entry.cwd
        config.initialInput = " \(line)\n"
        return TerminalController.newTab(owner.ghostty, from: owner.window, withBaseConfig: config) != nil
    }
}
#endif
