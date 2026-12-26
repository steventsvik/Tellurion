#if os(macOS)
import Foundation

/// What accepting an idea wrote, and how to take it back. The app decides where a file goes;
/// an idea only brings the words.
struct DreamChange: Codable, Equatable {
    /// The file that was made or added to.
    var path: String
    /// A file of its own, or text added to one that was there.
    var made: Bool
    var text: String
    /// The line added to Claude Code's list of memories.
    var index: String?

    struct Failure: LocalizedError, Equatable {
        var message: String
        var errorDescription: String? { message }
    }

    private static func folder(_ root: String) -> String { root == DreamScope.everywhere ? HookInstaller.home : root }

    /// Where an idea would go, to show before it's accepted.
    static func target(_ kind: DreamIdea.Kind, name: String, root: String, memory: String) -> String {
        switch kind {
        case .memory: return "\(memory)/\(name).md"
        case .skill: return "\(folder(root))/.claude/skills/\(name)/SKILL.md"
        case .task, .habit: return ""
        case .rule:
            // For every project: the file Claude Code reads in all of them.
            if root == DreamScope.everywhere { return "\(folder(root))/.claude/CLAUDE.md" }
            // Where the project keeps its rules already; Claude Code's file when it has none.
            let own = "\(root)/CLAUDE.md", shared = "\(root)/AGENTS.md"
            return !exists(own) && exists(shared) ? shared : own
        }
    }

    /// Nil for an idea that is yours to act on: it saves nothing.
    static func apply(_ idea: DreamIdea, root: String, memory: String) throws -> DreamChange? {
        let text = DreamAnswer.plain(idea.text, keepingLines: idea.kind != .rule)
        guard !text.isEmpty else { throw Failure(message: "There's nothing to save.") }
        let name = DreamAnswer.slug(idea.name, or: idea.title)
        let summary = idea.title.replacingOccurrences(of: "\"", with: "'")
        switch idea.kind {
        case .task, .habit: return nil
        case .rule:
            let path = target(.rule, name: name, root: root, memory: memory)
            try check(path, in: folder(root))
            let current = exists(path) ? try String(contentsOfFile: path, encoding: .utf8) : nil
            let line = "- \(text)\n"
            if let current, current.split(whereSeparator: \.isNewline).contains(where: { $0 == "- \(text)" }) { throw Failure(message: "That rule is already in \((path as NSString).lastPathComponent).") }
            // After a list it goes on with the list; after anything else it's set apart.
            let last = current?.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            let gap = current == nil || current?.isEmpty == true ? "" : (current?.last?.isNewline == true ? "" : "\n") + (last.hasPrefix("- ") ? "" : "\n")
            try write((current ?? "") + gap + line, to: path)
            return DreamChange(path: path, made: current == nil, text: gap + line)
        case .memory, .skill:
            var free = name
            var number = 2
            while exists(target(idea.kind, name: free, root: root, memory: memory)) || (idea.kind == .skill && exists("\(folder(root))/.claude/skills/\(free)")) {
                free = "\(name)-\(number)"
                number += 1
            }
            let path = target(idea.kind, name: free, root: root, memory: memory)
            let index = memory + "/MEMORY.md"
            // Read first: a list that can't be read stops it before anything is written.
            let current = idea.kind == .memory && exists(index) ? try String(contentsOfFile: index, encoding: .utf8) : ""
            let described = summary.replacingOccurrences(of: "\\", with: "\\\\")
            let header = idea.kind == .memory
                ? "---\nname: \(free)\ndescription: \"\(described)\"\nmetadata:\n  type: feedback\n---\n\n"
                : "---\nname: \(free)\ndescription: \"\(described)\"\n---\n\n"
            try write(header + text + "\n", to: path)
            var change = DreamChange(path: path, made: true, text: header + text + "\n")
            guard idea.kind == .memory else { return change }
            let line = "- [\(summary.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")"))](\(free).md)\n"
            do {
                try write(current + (current.isEmpty || current.last?.isNewline == true ? "" : "\n") + line, to: index)
            } catch {
                // Not half of it: a memory that isn't listed isn't found.
                try? FileManager.default.removeItem(atPath: path)
                throw error
            }
            change.index = line
            return change
        }
    }

    /// Takes the change back, unless the text was edited since: then it's yours.
    func undo() throws {
        guard Self.exists(path) else { return try dropIndex() }
        let current = try String(contentsOfFile: path, encoding: .utf8)
        if made, current == text {
            try FileManager.default.removeItem(atPath: path)
            // A skill's folder, when nothing else was put in it.
            let folder = (path as NSString).deletingLastPathComponent
            if path.hasSuffix("/SKILL.md"), try FileManager.default.contentsOfDirectory(atPath: folder).isEmpty { try FileManager.default.removeItem(atPath: folder) }
        } else {
            let parts = current.components(separatedBy: text)
            guard !made || path.hasSuffix("/CLAUDE.md"), parts.count == 2 else {
                throw Failure(message: "\((path as NSString).lastPathComponent) was edited since. Change it there instead.")
            }
            // The space that set it apart stays when something of yours comes after it.
            let gap = parts[1].isEmpty ? "" : String(text.prefix { $0 == "\n" })
            try Self.write(parts.joined(separator: gap), to: path)
        }
        try dropIndex()
    }

    /// Writes back what `undo` just took out, at the end of its file.
    func redo() throws {
        let current = Self.exists(path) ? try String(contentsOfFile: path, encoding: .utf8) : ""
        try Self.write(current + text, to: path)
        guard let index else { return }
        let list = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent("MEMORY.md")
        // One that can't be read is left alone: writing would lose what it says.
        try Self.write((Self.exists(list) ? try String(contentsOfFile: list, encoding: .utf8) : "") + index, to: list)
    }

    private func dropIndex() throws {
        guard let index else { return }
        let file = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent("MEMORY.md")
        guard let current = try? String(contentsOfFile: file, encoding: .utf8), let range = current.range(of: index) else { return }
        try Self.write(current.replacingCharacters(in: range, with: ""), to: file)
    }

    private static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    /// A project's rules file may be a link, and whoever wrote the project chose where to. One
    /// that leaves the project has to end at Markdown: never at a shell's settings.
    private static func check(_ path: String, in folder: String) throws {
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath(), home = URL(fileURLWithPath: folder).resolvingSymlinksInPath()
        guard !file.path.hasPrefix(home.path + "/"), !["md", "markdown", "mdc"].contains(file.pathExtension.lowercased()) else { return }
        throw Failure(message: "\((path as NSString).lastPathComponent) is a link to \(file.lastPathComponent), outside the project. Nothing was saved.")
    }

    /// Through a link to the file it stands for, so a linked CLAUDE.md stays linked.
    private static func write(_ text: String, to path: String) throws {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
#endif
