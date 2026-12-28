#if os(macOS)
import Foundation

/// Whether a finished turn needs the project's check run again, or the pass it already has
/// still stands.
///
/// A pass is kept only when it's certain the command would see the same thing: the files are
/// exactly as they were when it passed, or the user has said which files the check depends on
/// (`ProjectCheck.paths`) and none of the files changed since is among them. Anything else
/// runs the check: no result yet, a result that wasn't a pass, a changed command, files git
/// couldn't list, no paths saved, a pattern that isn't understood. A run asked for by hand is
/// always a full run.
enum CheckReuse {
    /// The result a project has, as far as the decision needs it.
    struct Last: Equatable {
        var state: CheckResult.State
        var command: String
        var paths: [String]
    }

    /// Why the check runs.
    enum Rerun: Equatable {
        /// Asked for by hand.
        case forced
        case noResult
        /// The last run failed, timed out or is still going: only a run says whether that's over.
        case notPassed
        /// The command or its paths aren't the ones the result is about.
        case checkChanged
        /// Git couldn't say which files changed.
        case filesUnknown
        /// Files changed and the check has no paths saved: any of them could matter.
        case noPaths
        /// One of the check's paths isn't a pattern this understands.
        case unreadablePattern(String)
        /// A changed file the check depends on.
        case affected(String)
    }

    enum Decision: Equatable {
        case rerun(Rerun)
        /// The pass stands. With the files that changed since it, none of which the check
        /// depends on; empty when nothing changed at all.
        case reuse(unaffected: [String])
    }

    /// `changed`: the files that differ from when `last` ran (see `CheckFiles.changed`); nil
    /// when that isn't known.
    static func decide(forced: Bool, last: Last?, check: ProjectCheck, changed: [String]?) -> Decision {
        if forced { return .rerun(.forced) }
        guard let last else { return .rerun(.noResult) }
        guard last.state == .passed else { return .rerun(.notPassed) }
        guard last.command == check.command, last.paths == check.paths else { return .rerun(.checkChanged) }
        guard let changed else { return .rerun(.filesUnknown) }
        if changed.isEmpty { return .reuse(unaffected: []) }
        if check.paths.isEmpty { return .rerun(.noPaths) }
        if let odd = check.paths.first(where: { !CheckPaths.understands($0) }) { return .rerun(.unreadablePattern(odd)) }
        if let hit = changed.first(where: { file in check.paths.contains { CheckPaths.matches($0, file) } }) {
            return .rerun(.affected(hit))
        }
        return .reuse(unaffected: changed)
    }

    /// Why a pass was kept, for the card's tooltip and the log window:
    /// "only files it doesn't depend on changed (README.md, docs/a.md and 3 more)".
    static func reason(unaffected: [String]) -> String {
        guard !unaffected.isEmpty else { return "the files are as they were when it passed" }
        let named = unaffected.prefix(2).map { CheckOutput.short($0, 40) }.joined(separator: ", ")
        let more = unaffected.count > 2 ? " and \(unaffected.count - 2) more" : ""
        return "only files it doesn't depend on changed (\(named)\(more))"
    }
}

/// The files a check depends on, as the user typed them in the Checks window: patterns
/// separated by commas, each relative to the project's top folder.
///
/// - `*` is any run of characters in one name, `?` one character, `**` any number of folders.
/// - A pattern without a slash is a name at any depth: `*.swift`, `Package.swift`, `Tests`.
/// - One with a slash starts at the top folder: `src/**`, `tests/*.py`, `/Makefile`.
/// - A pattern that names a folder covers everything in it.
///
/// Upper and lower case count as the same, since most Macs' disks treat them so. Brackets,
/// braces, `!` and backslashes aren't understood; a check with such a pattern always runs.
enum CheckPaths {
    /// The patterns in what was typed, without the space around them or empty ones.
    static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func understands(_ pattern: String) -> Bool {
        !parts(of: pattern).names.isEmpty && !pattern.contains(where: { "[]{}!\\".contains($0) })
    }

    /// Whether `pattern` covers `path` (relative to the project's top folder, as git gives it).
    /// Only meaningful for a pattern `understands` accepts.
    static func matches(_ pattern: String, _ path: String) -> Bool {
        let (names, anchored) = parts(of: pattern)
        let file = path.lowercased().split(separator: "/").map(String.init)
        guard !names.isEmpty, !file.isEmpty else { return false }
        if anchored { return covers(names[...], file[...]) }
        return file.contains { glob(Array(names[0]), Array($0)) }
    }

    /// The pattern's names between slashes, and whether it starts at the top folder.
    private static func parts(of pattern: String) -> (names: [String], anchored: Bool) {
        let names = pattern.lowercased().split(separator: "/").map(String.init)
        return (names, pattern.hasPrefix("/") || names.count > 1)
    }

    /// Whether the pattern's names match the start of the path's: whatever is left of the
    /// path is inside a folder the pattern named.
    private static func covers(_ pattern: ArraySlice<String>, _ path: ArraySlice<String>) -> Bool {
        guard let first = pattern.first else { return true }
        if first == "**" {
            let rest = pattern.dropFirst()
            return rest.isEmpty || (0...path.count).contains { covers(rest, path.dropFirst($0)) }
        }
        guard let name = path.first, glob(Array(first), Array(name)) else { return false }
        return covers(pattern.dropFirst(), path.dropFirst())
    }

    /// `*` and `?` in one name.
    private static func glob(_ pattern: [Character], _ name: [Character]) -> Bool {
        var at = (pattern: 0, name: 0)
        var star: (pattern: Int, name: Int)?
        while at.name < name.count {
            if at.pattern < pattern.count, pattern[at.pattern] == "*" {
                star = (at.pattern, at.name)
                at.pattern += 1
            } else if at.pattern < pattern.count, pattern[at.pattern] == "?" || pattern[at.pattern] == name[at.name] {
                at.pattern += 1
                at.name += 1
            } else if let back = star {
                // The last star takes one more character.
                star = (back.pattern, back.name + 1)
                at = (back.pattern + 1, back.name + 1)
            } else {
                return false
            }
        }
        return pattern[at.pattern...].allSatisfy { $0 == "*" }
    }
}

/// A project's files at one moment, enough to tell which of them differ at another: the
/// commit it's on and, for each file git lists as changed, how it's listed with its size and
/// date. Nothing is written to the repository.
struct CheckFiles: Equatable {
    var head: String
    var entries: [String: String]

    /// Call off the main thread. Nil when git can't say.
    static func take(_ root: String) -> CheckFiles? {
        let status = AgentTools.git(["status", "--porcelain=v1", "-z", "--untracked-files=all"], in: root)
        guard status.ok else { return nil }
        let head = AgentTools.git(["rev-parse", "--verify", "--quiet", "HEAD"], in: root).output
        return CheckFiles(head: head.trimmingCharacters(in: .whitespacesAndNewlines), status: status.output) { path in
            let attributes = try? FileManager.default.attributesOfItem(atPath: (root as NSString).appendingPathComponent(path))
            guard let attributes else { return "-" }
            let size = attributes[.size] as? Int ?? 0
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(size):\(modified)"
        }
    }

    init(head: String, entries: [String: String]) {
        self.head = head
        self.entries = entries
    }

    /// From `git status --porcelain=v1 -z` output. A rename's entry is followed by the path it
    /// was renamed from, which is kept too: that file is gone.
    init(head: String, status: String, stamp: (String) -> String) {
        self.head = head
        var entries: [String: String] = [:]
        let fields = status.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
        var index = 0
        while index < fields.count {
            let entry = fields[index]
            index += 1
            guard entry.count > 3 else { continue }
            let path = String(entry.dropFirst(3))
            entries[path] = "\(entry.prefix(2)) \(stamp(path))"
            if entry.prefix(2).contains(where: { $0 == "R" || $0 == "C" }), index < fields.count {
                entries[fields[index]] = "from \(path)"
                index += 1
            }
        }
        self.entries = entries
    }

    /// The files that differ between two moments. `committed`: what git lists as different
    /// between the two commits, needed when they aren't the same one; without it the answer
    /// is nil, not known.
    static func changed(from: CheckFiles, to: CheckFiles, committed: [String]?) -> [String]? {
        var paths = Set(from.entries.keys.filter { to.entries[$0] != from.entries[$0] })
        paths.formUnion(to.entries.keys.filter { from.entries[$0] == nil })
        if from.head != to.head {
            guard let committed else { return nil }
            paths.formUnion(committed)
        }
        return paths.sorted()
    }

    /// `changed(from:to:committed:)`, asking git what was committed in between. Call off the
    /// main thread.
    static func changed(in root: String, from: CheckFiles, to: CheckFiles) -> [String]? {
        var committed: [String]?
        if from.head != to.head, !from.head.isEmpty, !to.head.isEmpty {
            let diff = AgentTools.git(["diff", "--name-only", "--no-renames", "-z", from.head, to.head, "--"], in: root)
            if diff.ok { committed = diff.output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init) }
        }
        return changed(from: from, to: to, committed: committed)
    }
}
#endif
