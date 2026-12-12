#if os(macOS)
import Foundation

/// An agent you already have in another app, found on this Mac, to connect as a standing
/// agent here. For now that is Hermes: its own folder and each of its profiles.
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
        /// Its notes, one line each.
        var notes: [String]

        var id: String { app + "/" + (profile ?? "") }
    }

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
    static func hermes(in root: URL = hermesHome()) -> [Found] {
        var found: [Found] = []
        if isProfile(root) { found.append(read(root, profile: nil)) }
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

    private static func text(_ file: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: mostRead)) ?? Data(), as: UTF8.self)
    }

    private static func read(_ folder: URL, profile: String?) -> Found {
        let memories = folder.appendingPathComponent("memories", isDirectory: true)
        let notes = notes(from: text(memories.appendingPathComponent("USER.md"))) + notes(from: text(memories.appendingPathComponent("MEMORY.md")))
        return Found(profile: profile, name: name(of: profile), purpose: purpose(from: text(folder.appendingPathComponent("SOUL.md"))),
                     notes: Array(notes.prefix(mostNotes)))
    }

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

    /// A standing agent for `found`, to be looked over before it is saved. It arrives off:
    /// the agent may still be running its own schedule in the other app.
    static func draft(_ found: Found, folder: String, character: AgentCharacter, takenNames: [String] = []) -> ScheduledTask {
        var task = ScheduledTask(name: takenNames.contains(found.name) ? "" : found.name, folder: folder,
                                 prompt: "Look at where this project stands and do what your purpose calls for. Finish with what you did and what needs me.")
        task.character = character.rawValue
        task.agent = "hermes"
        task.profile = found.profile
        task.purpose = found.purpose
        task.enabled = false
        return task
    }

    /// Whether `found` already has a standing agent here.
    static func isConnected(_ found: Found, in tasks: [ScheduledTask]) -> Bool {
        tasks.contains { $0.isAgent && $0.agent == "hermes" && $0.profile == found.profile && $0.connected == found.app }
    }

    /// Writes the agent's notes into the standing agent's memory, marked as where they came
    /// from. Returns how many were written.
    @discardableResult
    static func bring(_ found: Found, into task: ScheduledTask, now: Date = Date()) -> Int {
        found.notes.filter { StandingAgents.remember("From \(found.app): \($0)", for: task, now: now) }.count
    }
}
#endif
