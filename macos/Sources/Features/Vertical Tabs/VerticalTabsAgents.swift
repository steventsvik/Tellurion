#if os(macOS)
import AppKit
import os

/// What a coding agent running in a pane is doing, as reported by its hooks.
enum VerticalTabAgentActivity: Equatable {
    case ready
    case working
    case needsPermission
    case needsInput
    case done
    case failed

    var label: String {
        switch self {
        case .ready: return "Ready"
        case .working: return "Working"
        case .needsPermission: return "Needs permission"
        case .needsInput: return "Needs input"
        case .done: return "Done"
        case .failed: return "Error"
        }
    }

    var badge: VerticalTabBadge {
        switch self {
        case .ready: return .none
        case .working: return .working
        case .needsPermission: return .permission
        case .needsInput: return .input
        case .done: return .done
        case .failed: return .error
        }
    }
}

struct VerticalTabAgentInfo: Equatable {
    let kind: VerticalTabAgentKind
    var activity: VerticalTabAgentActivity
    /// The prompt the agent is working on.
    var task: String?
    /// What it's blocked on: the tool awaiting permission, or the question asked.
    var detail: String?
    /// A finished or blocked agent the user hasn't looked at yet.
    var unseen: Bool
    /// The session transcript, which the code editor tails to show the agent live.
    var transcriptPath: String?
    /// When `activity` last changed, for "working for 3m" in Mission Control.
    var since = Date()
    /// The most recent tool the agent used, e.g. "Edit: src/app.ts".
    var lastAction: String?
    /// Codex's exact session identity; prevents cross-talk between same-folder panes.
    var codexSessionID: String?
    /// The model, for Tellurion's local chat ("qwen3:4b").
    var localModel: String?
    /// The agent is on Venice, and the model it was started with ("" if given on its command line).
    var veniceModel: String?
    /// The agent is Codex on a model on this Mac.
    var localCodex: LocalCodexBackend?

    /// Codex's name for the model's host ("ollama") and the model it was started with.
    struct LocalCodexBackend: Equatable {
        let provider: String
        let model: String
    }

    /// The local model's name, or the agent's.
    var name: String { localModel ?? kind.displayName + (veniceModel != nil ? " · Venice" : localCodex != nil ? " · Local" : "") }
    /// A chat on a model that isn't on this Mac: the chat ends its session's name in " · cloud".
    var isCloudChat: Bool { localModel?.hasSuffix(" · cloud") ?? false }
}

/// Receives agent status events and remembers the latest state per pane.
///
/// Events arrive as OSC 777 notifications titled `ghostty-extreme://agent` with a small
/// JSON body, emitted by the agents' hooks (see `agent-hooks/` in the repo root). The
/// core forwards these without rate limiting; we consume them here so they never
/// become desktop notifications.
final class VerticalTabsAgents {
    static let shared = VerticalTabsAgents()

    static let titlePrefix = "ghostty-extreme://"
    /// Posted (object: the surface) whenever a pane's agent state changes.
    static let didChange = Notification.Name("com.steventsvik.ghostty-extreme.agentDidChange")
    static let agentTitle = "ghostty-extreme://agent"

    private final class Box {
        var info: VerticalTabAgentInfo
        init(_ info: VerticalTabAgentInfo) { self.info = info }
    }

    /// Weak keys: a closed pane's agent state disappears with it.
    private let states = NSMapTable<Ghostty.SurfaceView, Box>.weakToStrongObjects()
    /// Panes whose agent runs on Venice ("venice:<model>") or on a model on this Mac
    /// ("local:<provider>:<model>"), from the signed event its start sends. Apart from `states`,
    /// which agents' own events replace (a new session, say).
    private let backends = NSMapTable<Ghostty.SurfaceView, NSString>.weakToStrongObjects()

    private struct Event: Decodable {
        let agent: String?
        let event: String
        let detail: String?
        let session: String?
    }

    func info(for surface: Ghostty.SurfaceView) -> VerticalTabAgentInfo? {
        guard var info = states.object(forKey: surface)?.info else { return nil }
        if let backend = backends.object(forKey: surface) as String? {
            if backend.hasPrefix("venice:") {
                info.veniceModel = String(backend.dropFirst("venice:".count))
            } else if backend.hasPrefix("local:") {
                let rest = backend.dropFirst("local:".count)
                let provider = rest.prefix { $0 != ":" }
                info.localCodex = .init(provider: String(provider), model: String(rest.dropFirst(provider.count + 1)))
            }
        }
        return info
    }

    /// How many live panes have an agent matching `predicate`.
    func count(where predicate: (VerticalTabAgentInfo) -> Bool) -> Int {
        (states.objectEnumerator()?.allObjects as? [Box] ?? []).filter { predicate($0.info) }.count
    }

    /// Labels a pane with an agent that doesn't report status itself (e.g. a Hermes tab).
    func setStaticAgent(_ kind: VerticalTabAgentKind, task: String?, on surface: Ghostty.SurfaceView) {
        states.setObject(Box(VerticalTabAgentInfo(kind: kind, activity: .ready, task: task, detail: nil, unseen: false)),
                         forKey: surface)
        VerticalTabsTicker.shared.tickNow()
    }

    /// Clears the "unseen" flag once the user is looking at the pane.
    func markSeen(_ surface: Ghostty.SurfaceView) {
        guard let box = states.object(forKey: surface), box.info.unseen else { return }
        box.info.unseen = false
    }

    private static let log = StoredFile.logger("Events")
    /// Printed text can look like an event as often as it likes; the log gets a few a minute.
    private var ignoredLog = LogBudget(limit: 5, window: 60)

    /// Logs that an event was ignored and why: never its body, which isn't ours and may
    /// hold a token.
    private func noteIgnored(_ why: String, title: String) {
        guard let skipped = ignoredLog.take() else { return }
        let kind = title == Self.agentTitle ? "agent" : title == LocalhostSessions.eventTitle ? "localhost"
            : title == AgentControl.eventTitle ? "control" : "unknown"
        Self.log.error("Ignored an event (\(kind, privacy: .public)): \(why, privacy: .public); \(skipped) more not logged before it")
    }

    /// Returns true if the notification was an agent event (and so should not be shown).
    func handle(title: String, body: String, surface: Ghostty.SurfaceView) -> Bool {
        guard title.hasPrefix(Self.titlePrefix) else { return false }
        // Only events from this app's own hooks; printed text can't fake one (see EventToken).
        guard EventToken.verify(body) else {
            noteIgnored("it doesn't carry this launch's token", title: title)
            return true
        }
        if title == LocalhostSessions.eventTitle {
            LocalhostSessions.shared.handle(body: body, from: surface)
            return true
        }
        // What the `tellurion` command asks for an agent: a task, a session, a note.
        if title == AgentControl.eventTitle {
            AgentControl.shared.handle(body: body, from: surface)
            return true
        }
        guard title == Self.agentTitle,
              let data = body.data(using: .utf8),
              let event = try? JSONDecoder().decode(Event.self, from: data) else {
            // Unknown or malformed custom event: swallow it rather than show raw JSON.
            noteIgnored("it couldn't be understood", title: title)
            return true
        }
        // `tellurion doctor`'s test event: proves the hooks reach the app, changes nothing.
        if event.event == "check" {
            SetupChecks.shared.liveCheckArrived()
            return true
        }
        SetupChecks.shared.eventArrived()
        let before = info(for: surface)?.activity
        apply(event, to: surface)
        AgentConflicts.shared.note(event: event.event, detail: event.detail, session: event.session, on: surface)
        AgentAlerts.shared.agentChanged(on: surface, from: before, to: info(for: surface))
        VerticalTabsTicker.shared.tickNow()
        NotificationCenter.default.post(name: Self.didChange, object: surface)
        return true
    }

    /// A transcript's path from a "transcript" event: the path itself, or (when it was too
    /// long to send) a Claude Code session id, found in ~/.claude/projects.
    static func transcriptPath(_ detail: String, agent: String?, in projects: URL? = nil) -> String? {
        if detail.hasPrefix("/") { return detail }
        guard isSessionName(detail, agent: agent) else { return nil }
        if let known = sessionPaths.peek(detail) { return known }
        let root = projects ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects", isDirectory: true)
        for folder in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            let path = root.appendingPathComponent(folder).appendingPathComponent(detail + ".jsonl").path
            if FileManager.default.fileExists(atPath: path) {
                sessionPaths[detail] = path
                return path
            }
        }
        return nil
    }

    private static var sessionPaths = BoundedCache<String, String>(limit: 1024)

    /// Whether a "transcript" event carries a Claude Code session's name in place of a path.
    static func isSessionName(_ detail: String, agent: String?) -> Bool {
        agent == "claude" && (8...64).contains(detail.count)
            && detail.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Sessions reported by name whose file wasn't there yet. Claude Code writes a session's
    /// file with its first message, after it has said the session started, so the name is
    /// kept and looked up again as the session goes on.
    private let awaited = NSMapTable<Ghostty.SurfaceView, NSString>.weakToStrongObjects()

    /// The session a pane's agent has named, while its file isn't there yet.
    func awaitedSession(for surface: Ghostty.SurfaceView) -> String? { awaited.object(forKey: surface) as String? }

    /// When to look again for a session's file after it was named: it's written with the
    /// first message, which is usually seconds away.
    static let awaitedRetries: [TimeInterval] = [2, 5, 12, 30]

    /// Looks for a pane's awaited session now, and takes its transcript if the file is there.
    /// True when it was found. Called on the retries above, and by anything that needs the
    /// session this moment (what an update's restart brings back).
    @discardableResult
    func settleAwaitedTranscript(for surface: Ghostty.SurfaceView) -> Bool {
        guard let path = awaitedTranscript(for: surface), let box = states.object(forKey: surface) else { return false }
        box.info.transcriptPath = path
        NotificationCenter.default.post(name: Self.didChange, object: surface)
        return true
    }

    private func retryAwaited(_ surface: Ghostty.SurfaceView, name: NSString, attempt: Int = 0) {
        guard attempt < Self.awaitedRetries.count else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.awaitedRetries[attempt]) { [weak self, weak surface] in
            // Still the same session waiting, and not found by an event in the meantime.
            guard let self, let surface, self.awaited.object(forKey: surface) == name else { return }
            if !self.settleAwaitedTranscript(for: surface) { self.retryAwaited(surface, name: name, attempt: attempt + 1) }
        }
    }

    /// The transcript of a pane's awaited session, once its file is there.
    private func awaitedTranscript(for surface: Ghostty.SurfaceView) -> String? {
        guard let name = awaited.object(forKey: surface) as String?,
              let path = Self.transcriptPath(name, agent: "claude") else { return nil }
        awaited.removeObject(forKey: surface)
        return path
    }

    private func apply(_ event: Event, to surface: Ghostty.SurfaceView) {
        if event.agent == "codex", let session = event.session {
            let existing = states.object(forKey: surface)?.info
            if let current = existing?.codexSessionID, current != session, event.event != "session_start" {
                return
            }
            if event.event == "session_start", existing?.codexSessionID != session {
                states.setObject(Box(VerticalTabAgentInfo(kind: .codex, activity: .ready,
                    task: nil, detail: nil, unseen: false, transcriptPath: CodexTracking.reportedTranscript(session: session),
                    codexSessionID: session)), forKey: surface)
            } else if let box = states.object(forKey: surface) {
                box.info.codexSessionID = session
                if box.info.transcriptPath == nil { box.info.transcriptPath = CodexTracking.reportedTranscript(session: session) }
            }
        }
        // A local chat loads its model when it starts: the model list shows it loaded.
        if event.agent == "local", event.event == "session_start" || event.event == "session_end" {
            Task { @MainActor in LocalModelsModel.shared.load() }
        }
        if event.event == "backend" {
            if let detail = event.detail, detail.hasPrefix("venice:") || detail.hasPrefix("local:") {
                backends.setObject(detail as NSString, forKey: surface)
            }
            return
        }
        if event.event == "session_end" {
            states.removeObject(forKey: surface)
            awaited.removeObject(forKey: surface)
            // The shell's own event, when the process is gone. Codex's hook also sends one, with
            // its session, for a session ending in a Codex that keeps running: still on its backend.
            if event.session == nil { backends.removeObject(forKey: surface) }
            return
        }
        if event.event == "transcript" {
            guard let path = event.detail.flatMap({ Self.transcriptPath($0, agent: event.agent) }) else {
                if let name = event.detail, Self.isSessionName(name, agent: event.agent) {
                    let known = awaited.object(forKey: surface) as String? == name
                    awaited.setObject(name as NSString, forKey: surface)
                    if !known { retryAwaited(surface, name: name as NSString) }
                }
                return
            }
            awaited.removeObject(forKey: surface)
            if let box = states.object(forKey: surface) {
                box.info.transcriptPath = path
            } else {
                let kind = event.agent.map(VerticalTabAgentKind.init(id:)) ?? .unknown
                states.setObject(Box(VerticalTabAgentInfo(
                    kind: kind, activity: .ready, task: nil, detail: nil, unseen: false,
                    transcriptPath: path)), forKey: surface)
            }
            return
        }

        let activity: VerticalTabAgentActivity
        switch event.event {
        case "session_start": activity = .ready
        case "prompt_submit", "tool_complete": activity = .working
        case "tool_start" where event.agent == "codex": activity = .working
        case "permission_request": activity = .needsPermission
        case "input_needed": activity = .needsInput
        case "stop": activity = .done
        case "stop_failure": activity = .failed
        default: return
        }

        let existing = states.object(forKey: surface)?.info
        let kind = event.agent.map(VerticalTabAgentKind.init(id:)) ?? existing?.kind ?? .unknown
        let eventDetail = event.detail?.isEmpty == false ? event.detail : nil
        let task = event.event == "prompt_submit" ? eventDetail : existing?.task
        let detail = activity == .needsPermission || activity == .needsInput ? eventDetail : nil
        let needsEyes = activity != .working && activity != .ready
        let lastAction = event.event == "tool_complete" || event.event == "permission_request" ||
            (event.event == "tool_start" && kind == .codex)
            ? eventDetail ?? existing?.lastAction : existing?.lastAction
        let info = VerticalTabAgentInfo(
            kind: kind,
            activity: activity,
            task: task,
            detail: detail,
            unseen: needsEyes && !Self.isBeingViewed(surface),
            transcriptPath: awaitedTranscript(for: surface) ?? existing?.transcriptPath,
            since: existing?.activity == activity ? existing?.since ?? Date() : Date(),
            lastAction: lastAction,
            codexSessionID: kind == .codex ? event.session ?? existing?.codexSessionID : nil)

        var labeled = info
        // Tellurion's local chat names its model.
        labeled.localModel = event.agent == "local" ? event.session ?? existing?.localModel : nil
        if let box = states.object(forKey: surface) {
            box.info = labeled
        } else {
            states.setObject(Box(labeled), forKey: surface)
        }
    }

    /// True when the pane is focused in the frontmost window of the active app.
    static func isBeingViewed(_ surface: Ghostty.SurfaceView) -> Bool {
        guard NSApp.isActive, let window = surface.window, window.isKeyWindow else { return false }
        return window.firstResponder === surface
    }
}
#endif
