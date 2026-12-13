#if os(macOS)
import Foundation

/// An agent you already have in another app, found on this Mac, to connect as a standing
/// agent here: Hermes (its own folder and each of its profiles) and, in
/// `AgentImportSources.swift`, Claude Code's subagents and OpenCode's agents.
///
/// Connecting doesn't copy the agent. The standing agent runs on Hermes itself (on the same
/// profile), so its persona, memory and skills come with every run and chat as they are.
/// What is read here is only what Tellurion shows and tells its own helpers: a few lines of
/// the persona for the purpose, and the agent's notes for its memory page. Three plain files
/// are opened (`SOUL.md`, `memories/MEMORY.md`, `memories/USER.md`); settings, keys, logins
/// and databases never are, and a line that looks like it holds a secret is left out.
enum AgentImports {
    struct Found: Identifiable, Equatable {
        /// The app's name, as shown.
        var app = "Hermes"
        /// The profile it is, or nil for the app's own default agent.
        var profile: String?
        var name: String
        var purpose: String
        /// Its notes, one line each: what it knows about you first, then what it learned.
        var notes: [String]
        /// How many of `notes` are about you.
        var aboutYou = 0
        /// Its persona in full, less any line that looks like a secret.
        var soul = ""
        var skills: [Skill] = []

        var id: String { app + "/" + (profile ?? "") }
    }

    /// One of the agent's abilities: a folder with a `SKILL.md`.
    struct Skill: Identifiable, Equatable {
        var name: String
        /// The folder it is filed under, or "" at the top.
        var group: String
        var folder: URL
        /// It came with the app, not from you.
        var stock = false
        /// Claude Code on this Mac already has one of this name.
        var shared = false

        var id: String { group + "/" + name }
    }

    static let mostSkills = 400
    /// The most of one ability that is copied.
    static let mostSkillFiles = 200
    static let mostSkillBytes = 2 * 1024 * 1024

    static let mostProfiles = 24
    static let mostNotes = 40
    private static let mostRead = 64 * 1024

    /// Hermes's folder: `HERMES_HOME` (less a profile it may name), else `~/.hermes`.
    static func hermesHome(home: String = NSHomeDirectory(), environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let set = environment["HERMES_HOME"], set.hasPrefix("/") {
            let url = URL(fileURLWithPath: set).standardizedFileURL
            return url.deletingLastPathComponent().lastPathComponent == "profiles" ? url.deletingLastPathComponent().deletingLastPathComponent() : url
        }
        return URL(fileURLWithPath: home).appendingPathComponent(".hermes", isDirectory: true)
    }

    /// The Hermes agents in `root`: its own, then each profile. Reads files: call it off the main thread.
    static func hermes(in root: URL = hermesHome(), shared: URL = sharedSkills) -> [Found] {
        var found: [Found] = []
        if isProfile(root) {
            var own = read(root, profile: nil)
            own.skills = skills(in: root.appendingPathComponent("skills", isDirectory: true), shared: shared)
            found.append(own)
        }
        let profiles = root.appendingPathComponent("profiles", isDirectory: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: profiles.path)) ?? []).filter(isProfileName).sorted()
        for name in names.prefix(mostProfiles) where isProfile(profiles.appendingPathComponent(name, isDirectory: true)) {
            found.append(read(profiles.appendingPathComponent(name, isDirectory: true), profile: name))
        }
        return found
    }

    /// A name Hermes takes for a profile, and safe to type after `-p`.
    static func isProfileName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return CharacterSet.alphanumerics.contains(first) && first.isASCII && name.unicodeScalars.allSatisfy(allowed.contains)
    }

    private static func isProfile(_ folder: URL) -> Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: folder.appendingPathComponent("SOUL.md").path)
            || manager.fileExists(atPath: folder.appendingPathComponent("config.yaml").path)
    }

    static func text(_ file: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: mostRead)) ?? Data(), as: UTF8.self)
    }

    private static func read(_ folder: URL, profile: String?) -> Found {
        let memories = folder.appendingPathComponent("memories", isDirectory: true)
        let you = notes(from: text(memories.appendingPathComponent("USER.md")))
        let notes = Array((you + notes(from: text(memories.appendingPathComponent("MEMORY.md")))).prefix(mostNotes))
        let soul = text(folder.appendingPathComponent("SOUL.md"))
        return Found(profile: profile, name: name(of: profile), purpose: purpose(from: soul), notes: notes,
                     aboutYou: min(you.count, notes.count),
                     soul: soul.split(separator: "\n", omittingEmptySubsequences: false).filter { !looksSecret(String($0)) }.joined(separator: "\n"))
    }

    /// Where Claude Code keeps the skills every project has.
    static var sharedSkills: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/skills", isDirectory: true) }

    /// The abilities in a skills folder: each folder with a `SKILL.md`, at the top or one
    /// folder down. Only names are looked at here; nothing in them is opened.
    static func skills(in root: URL, shared: URL) -> [Skill] {
        let manager = FileManager.default
        func folders(_ url: URL) -> [URL] {
            ((try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? [])
                .filter { item in
                    let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    return values?.isDirectory == true && values?.isSymbolicLink != true && !item.lastPathComponent.hasPrefix(".")
                }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        func isSkill(_ url: URL) -> Bool { manager.fileExists(atPath: url.appendingPathComponent("SKILL.md").path) }
        // The ones that came with the app are listed by name, one "name:hash" a line.
        let stock = Set(text(root.appendingPathComponent(".bundled_manifest")).split(separator: "\n")
            .compactMap { $0.split(separator: ":").first.map(String.init) })
        var found: [Skill] = []
        func add(_ url: URL, group: String) {
            let name = url.lastPathComponent
            guard found.count < mostSkills, isSkillName(name) else { return }
            found.append(Skill(name: name, group: group, folder: url, stock: stock.contains(name),
                               shared: manager.fileExists(atPath: shared.appendingPathComponent(name).path)))
        }
        for top in folders(root) {
            if isSkill(top) { add(top, group: "") } else { for inner in folders(top) where isSkill(inner) { add(inner, group: top.lastPathComponent) } }
        }
        return found
    }

    /// A folder name safe to make again elsewhere.
    static func isSkillName(_ name: String) -> Bool { isProfileName(name) }

    /// "Hermes" for its own agent; a profile by its name, "urban-supply" as "Urban supply".
    static func name(of profile: String?) -> String {
        guard let profile else { return "Hermes" }
        let words = profile.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    // MARK: What is read

    /// Whether a line looks like it holds a key, a token or a password.
    static func looksSecret(_ line: String) -> Bool {
        let lower = line.lowercased()
        if lower.range(of: #"(api[_ -]?key|token|secret|password|passwd|bearer|private[_ -]?key)\s*[:=]"#, options: .regularExpression) != nil { return true }
        return line.range(of: #"(sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|eyJ[A-Za-z0-9_-]{20,}\.)"#,
                          options: .regularExpression) != nil
    }

    /// The persona's opening words as a purpose: no comments, headings or list marks, one
    /// line, cut at a sentence when it is long.
    static func purpose(from soul: String, limit: Int = StandingAgents.purposeLimit) -> String {
        let plain = soul.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: " ", options: .regularExpression)
        let lines = plain.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("---") && !looksSecret($0) }
            .map { $0.replacingOccurrences(of: #"^([-*+]|\d+\.)\s+"#, with: "", options: .regularExpression) }
        let line = ScheduledGitHub.line(lines.joined(separator: " "), limit: 4000)
        guard line.count > limit else { return line }
        let head = String(line.prefix(limit))
        // The last whole sentence that fits, when there is one past the middle.
        let stops = head.indices.filter { index in
            let next = head.index(after: index)
            return ".!?".contains(head[index]) && next < head.endIndex && head[next] == " "
        }
        if let stop = stops.last, head.distance(from: head.startIndex, to: stop) >= limit / 2 {
            return String(head[...stop])
        }
        return String(head.prefix(limit - 1)) + "…"
    }

    /// A memory file's entries, one line each. Hermes parts them with a line holding "§";
    /// a file without one is taken a paragraph at a time.
    static func notes(from memory: String, limit: Int = AgentControlRequest.noteLimit - 20) -> [String] {
        let text = memory.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = text.contains("§") ? text.components(separatedBy: "§") : text.components(separatedBy: "\n\n")
        return parts.compactMap { part in
            let kept = part.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && !looksSecret($0) }
            let line = ScheduledGitHub.line(kept.joined(separator: " "), limit: limit)
            return line.isEmpty ? nil : line
        }
    }

    // MARK: Connecting

    /// A standing agent for `found`, to be looked over before it is saved: somebody to chat
    /// with, with no automation of its own (the agent may still run its schedule in the other app).
    static func draft(_ found: Found, folder: String, character: AgentCharacter, takenNames: [String] = []) -> ScheduledTask {
        var task = ScheduledTask(name: takenNames.contains(found.name) ? "" : found.name, folder: folder, prompt: "")
        task.character = character.rawValue
        task.agent = engineID(ofApp: found.app) ?? "claude"
        task.profile = found.profile
        task.purpose = found.purpose
        task.enabled = false
        return task
    }

    /// What an imported agent runs on unless the user says otherwise: the app it comes from,
    /// when that is installed, so it works as it does there; else Claude Code.
    static func engine(for found: Found, installed: (StartableAgent) -> Bool = { $0.isInstalled }) -> String {
        if let own = engineID(ofApp: found.app).flatMap(StartableAgent.named), installed(own) { return own.id }
        return "claude"
    }

    // MARK: The plan

    /// One line of the plan: something that can come over, to tick or leave.
    struct Item: Identifiable, Equatable {
        enum Kind: Equatable { case voice, aboutYou, learned, skills }
        var id: String
        var kind: Kind
        var title: String
        var detail: String
        var skills: [Skill] = []
    }

    /// What can come over from `found`, and what stays behind with why.
    static func plan(for found: Found) -> (items: [Item], behind: [(title: String, detail: String)]) {
        var items: [Item] = []
        if !found.soul.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(Item(id: "voice", kind: .voice, title: "Its voice", detail: "How it talks and what it holds itself to, kept as its persona here."))
        }
        if found.aboutYou > 0 {
            items.append(Item(id: "you", kind: .aboutYou, title: count(found.aboutYou, "note") + " about you", detail: "Added to its memory, marked as from \(found.app)."))
        }
        let learned = found.notes.count - found.aboutYou
        if learned > 0 {
            items.append(Item(id: "learned", kind: .learned, title: count(learned, "thing") + " it learned", detail: "Added to its memory, marked as from \(found.app)."))
        }
        let own = found.skills.filter { !$0.stock && !$0.shared }
        for group in Set(own.map(\.group)).sorted() {
            let skills = own.filter { $0.group == group }
            let label = group.isEmpty ? "" : name(of: group) + " "
            items.append(Item(id: "skills/" + group, kind: .skills,
                              title: skills.count == 1 ? "The \(skills[0].name) ability" : "\(skills.count) \(label)abilities",
                              detail: skills.count == 1 ? "Copied into its own folder." : skills.prefix(4).map(\.name).joined(separator: ", ") + (skills.count > 4 ? " and \(skills.count - 4) more" : ""),
                              skills: skills))
        }
        var behind: [(title: String, detail: String)] = []
        let shared = found.skills.filter(\.shared).count
        if shared > 0 { behind.append((count(shared, "ability", "abilities") + " already on this Mac", "Claude Code here has them, so there is nothing to bring.")) }
        let stock = found.skills.filter { $0.stock && !$0.shared }.count
        if stock > 0 { behind.append((count(stock, "stock ability", "stock abilities"), "They came with \(found.app) and mostly drive its own tools.")) }
        behind.append(("Schedules and tools", "Set up what it should do by itself here, once it's in."))
        behind.append(("Chat history and sessions", "What it learned from them is in its notes."))
        behind.append(("Model and provider settings", "It runs on the agent you pick here."))
        behind.append(("Keys and logins", "Never read or copied. You sign in again here."))
        return (items, behind)
    }

    private static func count(_ number: Int, _ one: String, _ many: String? = nil) -> String {
        number == 1 ? "1 \(one)" : "\(number) \(many ?? one + "s")"
    }

    /// Carries the ticked items into `task`'s own folder: its persona as `persona.md`, its
    /// notes into its memory, and each ability into `.claude/skills`. The old agent is only read.
    /// Returns how many abilities were copied.
    @discardableResult
    static func carry(_ found: Found, chosen: Set<String>, into task: ScheduledTask, now: Date = Date()) -> Int {
        let items = plan(for: found).items.filter { chosen.contains($0.id) }
        StandingAgents.prepare(task)
        let home = StandingAgents.folder(for: task)
        if items.contains(where: { $0.kind == .voice }) {
            try? Data(found.soul.utf8).write(to: StandingAgents.personaFile(for: task), options: .atomic)
        }
        var kept: [String] = []
        if items.contains(where: { $0.kind == .aboutYou }) { kept += found.notes.prefix(found.aboutYou) }
        if items.contains(where: { $0.kind == .learned }) { kept += found.notes.dropFirst(found.aboutYou) }
        for note in kept { StandingAgents.remember("From \(found.app): \(note)", for: task, now: now) }
        let skills = home.appendingPathComponent(".claude/skills", isDirectory: true)
        return items.flatMap(\.skills).filter { copy($0, into: skills) }.count
    }

    /// Whether a file's name says it holds a secret.
    static func isSecretFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix(".env") || lower.hasSuffix(".pem") || lower.hasSuffix(".key") || lower.hasSuffix(".p12")
            || lower.contains("credential") || lower.contains("secret") || lower == "auth.json" || lower.hasPrefix("id_rsa") || lower.hasPrefix("id_ed25519")
    }

    /// Copies one ability's plain files: no links, nothing hidden or named like a secret,
    /// and nothing at all if it is bigger than an ability has any reason to be.
    static func copy(_ skill: Skill, into folder: URL) -> Bool {
        let manager = FileManager.default
        let target = folder.appendingPathComponent(skill.name, isDirectory: true)
        guard isSkillName(skill.name), !manager.fileExists(atPath: target.path) else { return false }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walk = manager.enumerator(at: skill.folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return false }
        let base = skill.folder.standardizedFileURL.path
        var files: [(from: URL, path: String)] = []
        var bytes = 0
        for case let file as URL in walk {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true, values.isRegularFile == true else { continue }
            guard !isSecretFile(file.lastPathComponent) else { continue }
            bytes += values.fileSize ?? 0
            guard files.count < mostSkillFiles, bytes <= mostSkillBytes else { return false }
            files.append((file, String(file.standardizedFileURL.path.dropFirst(base.count + 1))))
        }
        guard files.contains(where: { $0.path == "SKILL.md" }) else { return false }
        for file in files {
            let to = target.appendingPathComponent(file.path)
            try? manager.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? manager.copyItem(at: file.from, to: to)
        }
        return manager.fileExists(atPath: target.appendingPathComponent("SKILL.md").path)
    }

    /// Whether `found` already has a standing agent here.
    static func isConnected(_ found: Found, in tasks: [ScheduledTask]) -> Bool {
tasks.contains { $0.isAgent && $0.profile == found.profile && $0.connected == found.app }
    }
}
#endif
