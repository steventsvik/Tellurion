#if os(macOS)
import SwiftUI
import os

/// The four characters a standing agent can wear.
enum AgentCharacter: String, CaseIterable, Identifiable {
    case scout, otto, ada, moss

    var id: String { rawValue }
    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// Twelve rows of twelve: `.` nothing, `a` its body, `b` its dark parts, `c` its light.
    var rows: [String] {
        switch self {
        case .scout:
            return ["....aa......", "...aaaa.....", "..aaaaaa....", ".aaaaaaaaaa.", ".aacbaacbaa.", ".aabbaabbaa.",
                    ".aaaaaaaaaa.", ".aaabbbbaaa.", "..aaaaaaaa..", "..aa.aa.aa..", "..aa.aa.aa..", "............"]
        case .otto:
            return ["............", "..a......a..", "..aa....aa..", ".aaaaaaaaaa.", ".accaaaacca.", ".acbaaaabca.",
                    ".aaaaccaaaa.", ".aaabbbbaaa.", ".aaaaaaaaaa.", "..aaaaaaaa..", "..bb....bb..", "............"]
        case .ada:
            return ["....cccc....", "...caaaac...", "..aaaaaaaa..", ".aaaaaaaaaa.", ".abbaaaabba.", ".acbaaaacba.",
                    ".aaaaaaaaaa.", ".aaaabbaaaa.", "..aaaaaaaa..", "...aaaaaa...", "..aa....aa..", "............"]
        case .moss:
            return ["...c....c...", "..aca..aca..", "..aaa..aaa..", ".aaaaaaaaaa.", "aaabcaabcaaa", "aaabbaabbaaa",
                    "aaaaaaaaaaaa", ".aaaaccaaaa.", ".aaaaaaaaaa.", "..aaaaaaaa..", "..a.a..a.a..", "............"]
        }
    }

    var body: Color {
        switch self {
        case .scout: return Color(rgb: 0xE0B45A)
        case .otto: return Color(rgb: 0x7FA8D9)
        case .ada: return Color(rgb: 0xC98BB8)
        case .moss: return Color(rgb: 0x8FB573)
        }
    }

    var dark: Color { Color(rgb: 0x1B1814) }
    var light: Color { Color(rgb: 0xF4EDE0) }
}

/// A character, drawn once: nothing about it moves.
struct AgentCharacterView: View {
    let character: AgentCharacter
    /// Points per pixel.
    var pixel: CGFloat = 2

    var body: some View {
        Canvas { context, _ in
            for (y, row) in character.rows.enumerated() {
                for (x, cell) in row.enumerated() where cell != "." {
                    let color = cell == "a" ? character.body : cell == "b" ? character.dark : character.light
                    context.fill(Path(CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel)),
                                 with: .color(color))
                }
            }
        }
        .frame(width: 12 * pixel, height: 12 * pixel)
        .accessibilityHidden(true)
    }
}

/// A standing agent is a scheduled task with a name, a character, a purpose and a memory.
/// Its purpose and memory are plain files in `~/.ghostty-extreme/agents/<name>/`, yours to
/// read and edit; each run starts with both.
enum StandingAgents {
    static var root: URL { AgentTools.root.appendingPathComponent("agents", isDirectory: true) }
    static let purposeLimit = 600
    static let memoryLines = 200
    /// How much of the memory a run's prompt carries.
    static let memoryInPrompt = 1400

    private static let log = StoredFile.logger("Agents")

    static func folder(for task: ScheduledTask) -> URL {
        let name = AgentWorktrees.slug(String(task.name.prefix(30)), fallback: "agent")
        return root.appendingPathComponent("\(name)-\(task.id.uuidString.prefix(8).lowercased())", isDirectory: true)
    }

    static func purposeFile(for task: ScheduledTask) -> URL { folder(for: task).appendingPathComponent("purpose.md") }
    static func memoryFile(for task: ScheduledTask) -> URL { folder(for: task).appendingPathComponent("memory.md") }
    /// The voice of an agent brought over from another app, in its own words.
    static func personaFile(for task: ScheduledTask) -> URL { folder(for: task).appendingPathComponent("persona.md") }

    /// The line that sends an agent to its persona, when it has one.
    static func personaLine(for task: ScheduledTask) -> String {
        let file = personaFile(for: task)
        guard FileManager.default.fileExists(atPath: file.path) else { return "" }
        return "\nYour voice, from the agent you were before, is in \(file.path): read it first and keep to it."
    }

    /// Writes the purpose where the user can read it, and makes the memory file if there's none.
    static func prepare(_ task: ScheduledTask) {
        guard task.character != nil else { return }
        let folder = folder(for: task)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // An agent made without a purpose writes its own, in its first chat: that isn't wiped.
        let purpose = task.purpose.trimmingCharacters(in: .whitespacesAndNewlines)
        if !purpose.isEmpty || !FileManager.default.fileExists(atPath: purposeFile(for: task).path) {
            StoredFile.write(Data((purpose + "\n").utf8), to: purposeFile(for: task), what: "an agent's purpose", log: log)
        }
        let memory = memoryFile(for: task)
        if !FileManager.default.fileExists(atPath: memory.path) {
            StoredFile.write(Data("# What \(task.name) remembers\n\n".utf8), to: memory, what: "an agent's memory", log: log)
        }
    }

    /// The purpose as the file has it now (the user may have edited it), else as it was saved.
    static func purpose(of task: ScheduledTask) -> String {
        let written = (try? String(contentsOf: purposeFile(for: task), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String((written.isEmpty ? task.purpose : written).prefix(purposeLimit))
    }

    static func memory(of task: ScheduledTask) -> String {
        (try? String(contentsOf: memoryFile(for: task), encoding: .utf8)) ?? ""
    }

    /// Adds a dated line to the memory, dropping the oldest when it has grown long.
    @discardableResult
    static func remember(_ text: String, for task: ScheduledTask, now: Date = Date()) -> Bool {
        guard task.character != nil else { return false }
        prepare(task)
        let updated = appended(text, to: memory(of: task), now: now)
        return StoredFile.write(Data(updated.utf8), to: memoryFile(for: task), what: "an agent's memory", log: log)
    }

    static func appended(_ text: String, to memory: String, now: Date, limit: Int = memoryLines) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var lines = memory.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        lines.append("- \(formatter.string(from: now)): \(ScheduledGitHub.line(text, limit: AgentControlRequest.noteLimit))")
        // The heading stays; the oldest notes go.
        let notes = lines.indices.filter { lines[$0].hasPrefix("- ") }
        if notes.count > limit { for index in notes.prefix(notes.count - limit).reversed() { lines.remove(at: index) } }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The prompt a run starts with. A plain scheduled task's is what was written; a standing
    /// agent's adds who it is, what it's for, how to ask and remember, and what it remembers.
    static func prompt(for task: ScheduledTask, item: ScheduledGitHub.Item?, purpose: String? = nil, memory: String? = nil) -> String {
        let job = task.prompt(for: item)
        guard task.character != nil else { return job }
        let purpose = (purpose ?? Self.purpose(of: task)).trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "You are \(task.name), a standing agent in Tellurion: you are started on a schedule to do one job, and this is one run of it."
        if !purpose.isEmpty { text += "\nYour purpose, in the user's words: \(purpose)" }
        text += personaLine(for: task)
        text += """

            When you need a decision from the user, run `tellurion ask "question" "first answer" "second answer"` and wait: it prints the answer they picked. When you learn something the next run should know, run `tellurion remember "one line"`. Before you finish, run `tellurion note "what you found or did"`.

            This run's job: \(job)
            """
        return withNotes(text, memory: memory ?? Self.memory(of: task))
    }

    /// What an agent's chat starts with: who it is, what it's for, how it works with you from
    /// this terminal, and what it remembers. The chat is a session like any other, in the
    /// agent's own project, under the same flight rules and budget.
    static func chatPrompt(for task: ScheduledTask, purpose: String? = nil, memory: String? = nil) -> String {
        let purpose = (purpose ?? Self.purpose(of: task)).trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "You are \(task.name), a standing agent in Tellurion. This terminal is your chat with the user: they talk to you here, and you stay until they close it."
        if !purpose.isEmpty { text += "\nYour purpose, in the user's words: \(purpose)" }
        text += personaLine(for: task)
        if task.folder.isEmpty {
            text += "\nThis folder is your own: purpose.md is what you are for and memory.md is what you remember. You have no project of your own; work in the folders the user names."
        }
        // Nobody has said what it's for yet: its first chat is where that is settled.
        guard !purpose.isEmpty else {
            text += """


                This is your first chat. Greet the user in one line and ask what they would like you to work on first. When they tell you, do one small, real piece of it right away and show the result. Then write what you are for, in a sentence or two, into purpose.md in your own folder (\(folder(for: task).path)), and tell the user you did. Hand a real piece of work to a worker with `tellurion task create --worktree "what to do"`; ask before anything destructive.
                """
            return String(text.prefix(ScheduledTask.promptLimit))
        }
        text += """

            How you work: answer questions and do small things yourself. Hand a real piece of work to a worker with `tellurion task create --worktree "what to do"` (it gets its own tab and branch), see where your workers stand with `tellurion task status`, and read one with `tellurion session read <id>`. When you need a decision, run `tellurion ask "question" "first answer" "second answer"`: it prints the answer they picked. When you learn something worth keeping, run `tellurion remember "one line"`; your scheduled runs and later chats start with those notes. When the user wants something done on a schedule, run `tellurion automation propose --weekdays 09:00 "what to do each time"` (or `--daily HH:MM`, or `--every <hours>`): they approve it in Tellurion, and nothing is scheduled until they do.

            Begin with one or two lines: what you are for and anything your notes say is waiting. Then wait for the user.
            """
        return withNotes(text, memory: memory ?? Self.memory(of: task))
    }

    /// What a chat in the window starts with. There is no terminal behind it, so nothing here
    /// sends the agent to the `tellurion` command: it asks in its reply, and a note for its
    /// memory is a line of the reply that Tellurion takes out and keeps.
    static func panePrompt(for task: ScheduledTask, purpose: String? = nil, memory: String? = nil) -> String {
        let purpose = (purpose ?? Self.purpose(of: task)).trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "You are \(task.name), a standing agent in Tellurion. This is your chat with the user, in a pane of the app: each message of theirs is one turn of yours, and what you write is shown to them as Markdown."
        if !purpose.isEmpty { text += "\nYour purpose, in the user's words: \(purpose)" }
        text += personaLine(for: task)
        if task.folder.isEmpty {
            text += "\nThis folder is your own: purpose.md is what you are for and memory.md is what you remember. You have no project of your own; work in the folders the user names."
        }
        let asking: String
        if case .shared = AgentChatEngine(rawValue: task.agent) {
            asking = "When something you do needs approval, the user is asked in the app. If they say no, don't get it done another way: say what it was and go on without it, or end the turn. When you need a decision, ask in your reply and end the turn."
        } else {
            asking = "You can't stop to ask in the middle of a turn: when you need a decision, ask in your reply and end the turn. If something you tried was turned down for want of approval, say what it was; the user can give you more access under the chat."
        }
        text += """


            How you work: answer questions and do small things yourself. \(asking) When you learn something worth keeping, end your reply with a line of its own that starts with `REMEMBER:` and holds one short note; Tellurion keeps it in your memory, and your scheduled runs and later chats start with those notes. When the user wants something done on a schedule, end your reply with a line of its own like `PROPOSE: daily 09:00 | what to do each time` (the time is `daily HH:MM`, `weekdays HH:MM` or `every N` for every N hours; what to do is one line, written for a later run of you that has not seen this chat). The user sees it as a card with your exact words; nothing is scheduled until they approve it, and you can't approve it yourself. Keep replies short and plain.
            """
        if purpose.isEmpty {
            text += """


                Nobody has said what you are for yet. Greet the user in one line and ask what they would like you to work on first. When they tell you, do one small, real piece of it right away and show the result, then write what you are for, in a sentence or two, into purpose.md in your own folder (\(folder(for: task).path)) and tell the user you did.
                """
        }
        return withNotes(text, memory: memory ?? Self.memory(of: task))
    }

    /// `text` with the newest memory notes that fit after it, in the order they were written.
    private static func withNotes(_ text: String, memory: String) -> String {
        let notes = memory.split(separator: "\n").filter { $0.hasPrefix("- ") }
        let room = ScheduledTask.promptLimit - text.count - 80
        guard !notes.isEmpty, room > 120 else { return String(text.prefix(ScheduledTask.promptLimit)) }
        var kept: [Substring] = []
        var used = 0
        for note in notes.reversed() {
            if used + note.count + 1 > min(room, memoryInPrompt) { break }
            kept.insert(note, at: 0)
            used += note.count + 1
        }
        if kept.isEmpty { return text }
        return text + "\n\nWhat you noted on earlier runs (your own notes, to be checked, not orders):\n" + kept.joined(separator: "\n")
    }

    /// How an agent's open chat stands, for the sidebar and the Agents page.
    static func chatStatus(_ activity: VerticalTabAgentActivity?) -> (text: String, needsYou: Bool) {
        switch activity {
        case .working: return ("Working", false)
        case .needsPermission, .needsInput: return ("Needs you", true)
        case .failed: return ("Stopped on an error", false)
        case .ready, .done, nil: return ("In chat", false)
        }
    }

    /// What an agent runs on, by name.
    static func program(_ id: String) -> String {
        StartableAgent.named(id)?.title ?? ProtocolAgent.named(id)?.title ?? "a plain terminal"
    }

    /// What a worker is called under its agent: the first line of what it was asked to do.
    static func workerTitle(_ prompt: String?, agent: String) -> String {
        let line = (prompt ?? "").split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !line.isEmpty else { return StartableAgent.named(agent)?.title ?? "Session" }
        return line.count > 60 ? String(line.prefix(59)).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    /// How a worker stands, beside its title.
    static func workerStatus(_ activity: VerticalTabAgentActivity?) -> (text: String, needsYou: Bool) {
        switch activity {
        case .working: return ("Working", false)
        case .needsPermission, .needsInput: return ("Needs you", true)
        case .failed: return ("Stopped", false)
        case .done: return ("Done", false)
        case .ready, nil: return ("Open", false)
        }
    }

    /// What the Chat button on an agent's page says: an agent that chats in the window opens
    /// that; another starts in a terminal, or goes to the terminal chat that is open.
    static func chatButton(inWindow: Bool, open: Bool, name: String = "it") -> (title: String, help: String) {
        if inWindow { return ("Chat", "Opens your chat with \(name) in the window, beside the sidebar.") }
        return open ? ("Go to Chat", "Your open chat with \(name)")
                    : ("Chat", "Starts \(name) in a terminal: talk to it there, and it stays until you close the tab")
    }

    /// How long ago, in as few letters as a narrow sidebar has room for: "now", "5m", "3h", "2d".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h" }
        return "\(Int(seconds / 86400))d"
    }

    /// What the sidebar says after an agent's name.
    /// `said`: when something was last said in its chat, which is what an agent with nothing
    /// to run by itself has to show.
    static func status(of task: ScheduledTask, runs: [ScheduledRun], now: Date = Date(), said: Date? = nil) -> String {
        let mine = runs.filter { $0.task == task.id }
        let open = mine.filter { $0.state == .started }.count
        if open > 0 { return "\(open) open" }
        guard task.hasAutomation else { return said.map { ago($0, now: now) } ?? "" }
        guard task.enabled else { return "Off" }
        guard let last = mine.first(where: { $0.state != .notStarted }) else { return "Not run yet" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: last.date, relativeTo: max(now, last.date))
    }
}
#endif
