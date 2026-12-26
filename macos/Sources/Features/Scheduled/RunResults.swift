#if os(macOS)
import Foundation
import os

/// What a run came to, kept in a file you can read, so that its tab can close.
///
/// A finished run's tab, and the agent idle in it, used to stay until you closed them: an
/// agent that runs every few hours left a row of them behind. Now they close when the same
/// task's next run starts, after the agent's last answer and everything its terminal shows
/// are written to `~/.ghostty-extreme/run-results/<task>/`. Nothing here deletes those files.
enum RunResults {
    static var root: URL { AgentTools.root.appendingPathComponent("run-results", isDirectory: true) }
    private static let log = StoredFile.logger("Scheduled")

    /// Built from what the run itself remembers, so a renamed task's older files are still found.
    static func file(for run: ScheduledRun, in root: URL = RunResults.root) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = AgentWorktrees.slug(String(run.name.prefix(30)), fallback: "task")
        return root.appendingPathComponent("\(name)-\(run.task.uuidString.prefix(8).lowercased())", isDirectory: true)
            .appendingPathComponent("\(formatter.string(from: run.date))-\(run.id.uuidString.prefix(8).lowercased()).md")
    }

    /// The file as it was written. Its name has the time in it as it read where the Mac was
    /// then, so after a flight or a change of time zone it's found by the run's own id.
    static func saved(for run: ScheduledRun, in root: URL = RunResults.root) -> URL? {
        let expected = file(for: run, in: root)
        if FileManager.default.fileExists(atPath: expected.path) { return expected }
        let folder = expected.deletingLastPathComponent()
        let ending = "-\(run.id.uuidString.prefix(8).lowercased()).md"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.first { $0.hasSuffix(ending) && !$0.hasPrefix(".") }.map(folder.appendingPathComponent)
    }

    /// The most of a terminal that is kept, in bytes: the end of it. The usual scrollback fits
    /// whole; one set to hold hundreds of megabytes would write that for every run.
    static let screenLimit = 16 * 1024 * 1024

    /// The end of `screen` that fits in `limit` bytes, from the start of a line.
    static func end(of screen: String, limit: Int = screenLimit) -> (text: String, cut: Bool) {
        guard screen.utf8.count > limit else { return (screen, false) }
        let tail = screen.utf8.suffix(limit)
        guard let newline = tail.firstIndex(of: UInt8(ascii: "\n")) else { return (String(decoding: tail, as: UTF8.self), true) }
        return (String(decoding: tail[tail.index(after: newline)...], as: UTF8.self), true)
    }

    /// What the tab still has that the run's record doesn't.
    struct Ending {
        var agent: String
        var transcript: String?
        /// The command that brings the session back, where the agent has one.
        var resume: String?
        /// Everything the terminal holds, what scrolled away included.
        var screen: String
    }

    static func text(_ run: ScheduledRun, _ ending: Ending, answer: String?) -> String {
        var lines = ["# \(ScheduledGitHub.line(run.name, limit: 80)): \(ScheduledGitHub.line(run.why, limit: 160))", ""]
        lines.append("- Started: \(run.date.formatted(date: .abbreviated, time: .shortened))")
        lines.append("- Ended: \(run.state.title.lowercased())\(run.note.isEmpty ? "" : " (\(run.note))")")
        lines.append("- Agent: \(ending.agent)")
        lines.append("- Folder: \(run.folder)")
        if let branch = run.branch { lines.append("- Branch: \(branch)") }
        if let resume = ending.resume { lines.append("- To continue it, in that folder: `\(resume)`") }
        if let transcript = ending.transcript { lines.append("- The agent's own record: \(transcript)") }
        if let answer, !answer.isEmpty { lines += ["", "## Its answer", "", answer] }
        // The screen ends in blank rows.
        let (screen, cut) = end(of: ending.screen)
        let shown = screen.split(separator: "\n", omittingEmptySubsequences: false)
            .reversed().drop { $0.allSatisfy(\.isWhitespace) }.reversed().joined(separator: "\n")
        if !shown.isEmpty {
            // A fence longer than any in the text, so nothing it shows can end it.
            var longest = 0, current = 0
            for character in shown { current = character == "`" ? current + 1 : 0; longest = max(longest, current) }
            let fence = String(repeating: "`", count: max(3, longest + 1))
            lines += ["", "## Its terminal", ""]
            if cut { lines += ["Only the end of it: there was too much to keep it all.", ""] }
            lines += [fence + "text", shown, fence]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Writes it, readable by you only. True once it's on disk. Reads the transcript: call it
    /// off the main thread.
    static func save(_ run: ScheduledRun, _ ending: Ending, in root: URL = RunResults.root) -> Bool {
        let answer = AgentTools.lastAssistantMessage(transcript: ending.transcript)
        do {
            try StoredFile.writePrivately(Data(text(run, ending, answer: answer).utf8), to: saved(for: run, in: root) ?? file(for: run, in: root))
            return true
        } catch {
            log.error("Couldn't save a run's results: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: Closing

    /// What decides whether a finished run's tab may close.
    struct Tab: Equatable {
        /// Its agent is between turns with nothing written in its box.
        var idle: Bool
        /// You typed in it, or it was asked something else after its run was over.
        var takenOver: Bool
        /// It's the tab on show in its window.
        var onShow: Bool
        /// Its tab holds other terminals too.
        var split: Bool
        /// A message is waiting for its agent, or a server it started is up.
        var needed: Bool
        /// A command its agent started is still going.
        var running: Bool
        /// You opened a pane beside it: the editor may hold changes that aren't saved.
        var panes: Bool

        var mayClose: Bool { idle && !takenOver && !onShow && !split && !needed && !running && !panes }
    }

    private static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash"]

    /// Whether the agent has something going that it started for its work. What it starts with
    /// itself (its tool servers) comes up in its first half minute and doesn't count, unless
    /// it's a shell: that is how an agent runs a command, and a quick one starts its first
    /// within seconds. An agent that isn't there any more can't be judged: that counts as yes.
    static func isRunningSomething(agent: Int32, processes: [ProcessProbe.BSDInfo]) -> Bool {
        guard let started = processes.first(where: { $0.pid == agent })?.start else { return true }
        let table = Dictionary(processes.map { ($0.pid, $0.ppid) }) { first, _ in first }
        let below = LocalhostSessions.descendants(of: agent, in: table)
        // The agent may be a script that started the program itself.
        let programs = Set(processes.filter { below.contains($0.pid) && StartableAgent.ids.contains($0.name) }.map(\.pid)).union([agent])
        return processes.contains {
            // Claude Code keeps the Mac awake with this one for a few minutes after a turn.
            guard below.contains($0.pid), $0.name != "caffeinate" else { return false }
            return $0.start.timeIntervalSince(started) > 30 || (shells.contains($0.name) && programs.contains($0.ppid))
        }
    }
}
#endif
