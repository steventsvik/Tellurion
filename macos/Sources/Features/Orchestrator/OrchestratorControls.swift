#if os(macOS)
import Foundation

/// What you've set for an orchestrator besides its goal and turn limit: the model its brain
/// runs on, and which agents it may start by itself. Kept with its team (the project's
/// record), so everything in it is checked where it's used: those files are
/// plain JSON that any program running as you can write.
struct OrchestratorControls: Codable, Equatable {
    /// The model per engine (`HeadlessAgent.Engine`'s name). An engine that isn't here runs
    /// its usual one.
    var models: [String: String]?
    /// What it may start by itself: agents by their program's name, and `shell` for a plain
    /// terminal. Nil: anything installed.
    var starts: [String]?
    /// Whether a command starts with a plan for you to approve before anything is done.
    var reviewsPlan: Bool?

    static let shell = "shell"
    /// Everything that can be allowed, in the order it's listed.
    static var startable: [String] { AgentCLI.catalog.map(\.binary) + [shell] }

    var isEmpty: Bool { models == nil && starts == nil && reviewsPlan != true }

    /// A model's name as either CLI takes it: an alias or a full name, never an option.
    static func isModelName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.utf8.count <= 80 else { return false }
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let inside = plain.union(CharacterSet(charactersIn: "._:/[]-"))
        return plain.contains(first) && name.unicodeScalars.allSatisfy(inside.contains)
    }

    /// The model chosen for an engine; nil when none was, or what's stored isn't a model's name.
    func model(for engine: HeadlessAgent.Engine) -> String? {
        models?[engine.rawValue].flatMap { Self.isModelName($0) ? $0 : nil }
    }

    mutating func setModel(_ model: String?, for engine: HeadlessAgent.Engine) {
        let name = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = models ?? [:]
        next[engine.rawValue] = name.flatMap { Self.isModelName($0) ? $0 : nil }
        models = next.isEmpty ? nil : next
    }

    /// Whether it may start this by itself (an agent's program name, or `shell`).
    func mayStart(_ name: String) -> Bool {
        starts.map { $0.contains(name) } ?? true
    }

    /// Allows or stops one. `all` is everything on offer (the installed agents and `shell`):
    /// with all of it allowed there's no list any more, so an agent installed later is allowed too.
    mutating func setMayStart(_ allowed: Bool, _ name: String, among all: [String]) {
        var next = Set(starts ?? all)
        if allowed { next.insert(name) } else { next.remove(name) }
        starts = Set(all).isSubset(of: next) ? nil : Self.startable.filter(next.contains)
    }

    /// What it starts when its brain doesn't say which: Claude Code if that's allowed, or
    /// the first thing that is.
    var usualStart: String? {
        guard let starts else { return "claude" }
        return starts.contains("claude") ? "claude" : Self.startable.first(where: starts.contains)
    }

    /// As it's safe to keep: engines and programs we know, names that are names.
    var checked: OrchestratorControls {
        var next = OrchestratorControls()
        let kept = (models ?? [:]).filter { HeadlessAgent.Engine(rawValue: $0.key) != nil && Self.isModelName($0.value) }
        next.models = kept.isEmpty ? nil : kept
        next.starts = starts.map { list in Self.startable.filter(list.contains) }
        next.reviewsPlan = reviewsPlan == true ? true : nil
        return next
    }

    /// What the brain is told it can start, each turn.
    static func startLine(installed: [String], controls: OrchestratorControls?) -> String {
        guard let starts = controls?.starts else {
            return "Installed agents: " + (installed.isEmpty ? "none found" : installed.joined(separator: ", ")) + "."
        }
        let allowed = installed.filter(starts.contains) + (starts.contains(shell) ? [shell] : [])
        if allowed.isEmpty {
            return "The user has turned off starting agents here: don't spawn, work with the wired ones."
        }
        return "You may start only: " + allowed.joined(separator: ", ") + ". That's the user's choice; a spawn of anything else is refused."
    }

    /// Who makes an agent, for the list of what may be started.
    static func maker(of kind: VerticalTabAgentKind) -> String? {
        switch kind {
        case .claude: return "Anthropic"
        case .codex: return "OpenAI"
        case .gemini: return "Google"
        case .qwen: return "Alibaba"
        case .copilot: return "GitHub"
        case .mistral: return "Mistral"
        case .kimi: return "Moonshot"
        case .amp: return "Sourcegraph"
        case .droid: return "Factory"
        case .goose: return "Block"
        default: return nil
        }
    }
}

extension OrchestratorHost {
    /// Why a spawn isn't carried out, when what it asks for isn't something you let this
    /// orchestrator start; nil when it may go ahead.
    func spawnRefusal(_ action: OrchestratorAction, for id: UUID) -> String? {
        guard action.type == "spawn", let controls = orchestrator(id)?.controls, controls.starts != nil else { return nil }
        guard let name = OrchestratorSpawn.name(action, controls: controls) else {
            return "Not started: this orchestrator may not start agents (see its controls)"
        }
        // One we don't know is turned away as before, by name.
        guard let program = OrchestratorSpawn.program(name), !controls.mayStart(program) else { return nil }
        let what = AgentCLI.catalog.first { $0.binary == program }?.kind.displayName ?? "plain terminals"
        return "Not started: this orchestrator may not start \(what) (see its controls)"
    }
}

/// What a spawn action asks for.
enum OrchestratorSpawn {
    /// The agent it names, lowercased; when it names none, the orchestrator's usual one.
    static func name(_ action: OrchestratorAction, controls: OrchestratorControls?) -> String? {
        let asked = action.agent?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let asked, !asked.isEmpty { return asked }
        return controls.map(\.usualStart) ?? "claude"
    }

    /// The program a name stands for (`shell` for a plain terminal); nil for one we don't know.
    static func program(_ name: String) -> String? {
        if name == OrchestratorControls.shell { return name }
        return AgentCLI.catalog.first { $0.binary == name || $0.kind.rawValue == name }?.binary
    }

    /// Where a spawn starts.
    enum Place: Equatable {
        /// It asked for no folder: the project's.
        case project
        case folder(String)
        case refused(String)
    }

    /// The folder a spawn asks for, checked. It comes from a model's reply, so it has to be a
    /// folder that's there, with no control characters in its name, and not one of
    /// Tellurion's own, where its hooks, prompts and keys' files are. The worktrees Tellurion
    /// makes for projects are kept in its folder and are projects like any other.
    static func place(_ asked: String?, own: [URL] = [AgentTools.root, AgentTools.supportFolder],
                      worktrees: URL = AgentWorktrees.directory) -> Place {
        guard let asked = asked?.trimmingCharacters(in: .whitespacesAndNewlines), !asked.isEmpty else { return .project }
        guard !asked.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            return .refused("Not started: a folder's name has no line breaks or other control characters in it")
        }
        let path = ((asked as NSString).expandingTildeInPath as NSString).standardizingPath
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            return .refused("Not started: no folder \(OrchestratorTeams.clip(asked, 200))")
        }
        let real = real(path)
        // Exactly as the disk spells it: another spelling of a worktree is refused with the rest.
        if real.hasPrefix(Self.real(worktrees.path) + "/") { return .folder(path) }
        // However it's spelled: the disk doesn't tell capitals apart, and a link can lead
        // there by another name.
        for folder in own.map({ Self.real($0.path).lowercased() }) where real.lowercased() == folder || real.lowercased().hasPrefix(folder + "/") {
            return .refused("Not started: agents aren't started in Tellurion's own folder")
        }
        return .folder(path)
    }

    /// Where a path really leads, every link on the way followed; the path itself when it
    /// can't be followed.
    static func real(_ path: String) -> String {
        guard let found = realpath(path, nil) else { return (path as NSString).standardizingPath }
        defer { free(found) }
        return String(cString: found)
    }
}

/// The models on offer for an orchestrator's brain.
enum OrchestratorModels {
    struct Choice: Identifiable, Equatable {
        /// What the CLI is given.
        let name: String
        let title: String

        var id: String { name }
    }

    /// Claude Code's own names for its latest models. The first is what a brain runs when
    /// nothing was chosen.
    static let claude = [Choice(name: "sonnet", title: "Sonnet"), Choice(name: "opus", title: "Opus"),
                         Choice(name: "fable", title: "Fable"), Choice(name: "haiku", title: "Haiku")]

    /// Mythos, by its full name: Claude Code has no short one for it. Only offered on a Mac
    /// whose Claude Code has it (see `lookUpMythos`); typed in under Other…, it works anywhere
    /// the account allows it.
    static let mythos = Choice(name: "claude-mythos-5-2", title: "Mythos")
    static let mythosSeenKey = "OrchestratorMythosSeen"

    /// Whether this Mac's Claude Code has been seen to run Mythos. Main thread.
    static var hasMythos = UserDefaults.standard.bool(forKey: mythosSeenKey)

    /// Claude Code's models as they're offered here.
    static var claudeChoices: [Choice] { hasMythos ? claude + [mythos] : claude }

    /// Whether Claude Code on this Mac has Mythos: it's the model its settings name, or one
    /// of its latest sessions ran on it. Only model names are read, and only from the end of
    /// the newest few sessions, within a second or so. Call off the main thread.
    static func mythosSeen(settings: URL, projects: URL, now: Date = Date()) -> Bool {
        if let data = try? Data(contentsOf: settings), data.count <= largest,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (json["model"] as? String)?.lowercased().contains("mythos") == true { return true }
        let fm = FileManager.default
        let deadline = Date().addingTimeInterval(1.5)
        var newest: [(url: URL, changed: Date)] = []
        for folder in ((try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).prefix(2000) {
            guard Date() < deadline else { break }
            // A project nobody has worked in for a month says nothing about today's account.
            guard let touched = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(touched) < 30 * 24 * 3600 else { continue }
            for file in ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).prefix(500)
            where file.pathExtension == "jsonl" {
                if let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                    newest.append((file, changed))
                }
            }
        }
        let marker = Data(#""model":"claude-mythos"#.utf8)
        for entry in newest.sorted(by: { $0.changed > $1.changed }).prefix(12) {
            guard Date() < deadline, let handle = try? FileHandle(forReadingFrom: entry.url) else { continue }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            let tail: UInt64 = 256 * 1024
            try? handle.seek(toOffset: size > tail ? size - tail : 0)
            if let data = try? handle.read(upToCount: Int(tail)), data.range(of: marker) != nil { return true }
        }
        return false
    }

    private static var lookedForMythos = false

    /// Looks once a launch, off the main thread; `done` runs on the main queue when Mythos
    /// was found for the first time. Once seen it stays offered.
    static func lookUpMythos(_ done: @escaping () -> Void) {
        guard !hasMythos, !lookedForMythos else { return }
        lookedForMythos = true
        let home = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude", isDirectory: true)
        DispatchQueue.global(qos: .utility).async {
            let seen = mythosSeen(settings: home.appendingPathComponent("settings.json"), projects: home.appendingPathComponent("projects", isDirectory: true))
            guard seen else { return }
            DispatchQueue.main.async {
                hasMythos = true
                UserDefaults.standard.set(true, forKey: mythosSeenKey)
                done()
            }
        }
    }

    /// The most of Codex's list that's read, and shown.
    static let largest = 4 * 1024 * 1024
    static let most = 40

    /// The models Codex lists for your account, from the list it keeps for its own picker.
    static func codex(from data: Data) -> [Choice] {
        guard data.count <= largest, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        let choices = models.compactMap { model -> Choice? in
            guard let name = model["slug"] as? String, OrchestratorControls.isModelName(name),
                  (model["visibility"] as? String ?? "list") == "list", seen.insert(name).inserted else { return nil }
            let title = (model["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Choice(name: name, title: title.flatMap { $0.isEmpty ? nil : OrchestratorTeams.clip($0, 40) } ?? name)
        }
        return Array(choices.prefix(most))
    }

    /// Where Codex keeps that list.
    static var codexList: URL {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex"
        return URL(fileURLWithPath: home).appendingPathComponent("models_cache.json")
    }

    private static var found: [Choice]?

    /// Codex's models, read off the main thread and shared once there are some (an empty list
    /// is looked up again: Codex may be installed or signed in to later); `done` runs on the
    /// main queue.
    static func lookUp(_ done: @escaping ([Choice]) -> Void) {
        if let found { return done(found) }
        let file = codexList
        DispatchQueue.global(qos: .utility).async {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let data = size > 0 && size <= largest ? (try? Data(contentsOf: file)) : nil
            let choices = data.map(codex(from:)) ?? []
            DispatchQueue.main.async {
                if !choices.isEmpty { found = choices }
                done(choices)
            }
        }
    }

    /// What's on offer for an engine. A model chosen by name that isn't listed is added, so
    /// it shows as chosen.
    static func choices(for engine: HeadlessAgent.Engine, codex: [Choice], chosen: String?) -> [Choice] {
        var choices = engine == .claude ? claudeChoices : codex
        if let chosen, !choices.contains(where: { $0.name == chosen }) {
            // Chosen by name on a Mac that hasn't been seen to have it: it still goes by its name.
            choices.append(engine == .claude && chosen == mythos.name ? mythos : Choice(name: chosen, title: chosen))
        }
        return choices
    }

    /// One line of the model menu: what it's called, what choosing it stores (nil: the
    /// engine's usual model) and whether it's the one in use.
    struct Option: Identifiable, Equatable {
        let title: String
        let model: String?
        let isOn: Bool

        var id: String { model ?? "" }
    }

    static func options(for engine: HeadlessAgent.Engine, codex: [Choice], chosen: String?) -> [Option] {
        let listed = choices(for: engine, codex: codex, chosen: chosen)
        switch engine {
        case .claude:
            let usual = claude[0].name
            return listed.map { Option(title: $0.title, model: $0.name == usual ? nil : $0.name, isOn: (chosen ?? usual) == $0.name) }
        case .codex:
            return [Option(title: "Codex's Own Model", model: nil, isOn: chosen == nil)]
                + listed.map { Option(title: $0.title, model: $0.name, isOn: chosen == $0.name) }
        }
    }

    /// The name a brain's model goes by; `chosen` nil is the engine's usual one.
    static func title(_ chosen: String?, engine: HeadlessAgent.Engine, codex: [Choice]) -> String {
        guard let chosen else { return engine == .claude ? claude[0].title : "its own model" }
        return choices(for: engine, codex: codex, chosen: chosen).first { $0.name == chosen }?.title ?? chosen
    }
}
#endif
