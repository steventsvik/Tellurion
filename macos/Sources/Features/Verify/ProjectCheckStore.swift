#if os(macOS)
import Foundation
import os

/// One project's check: the command that has to pass before its agents' work counts as done.
struct ProjectCheck: Codable, Equatable {
    /// The shell line, exactly as it was typed in the Checks window.
    var command: String
    /// Seconds the command gets before it's stopped.
    var timeout: TimeInterval = ProjectCheck.defaultTimeout
    /// A failed check goes back to the agent whose turn set it off, without asking.
    var autoSend = false
    /// The files it depends on, as patterns (see `CheckPaths`). With them, a turn that changed
    /// only other files keeps the pass the project has. Empty: any change runs the check.
    var paths: [String] = []

    static let defaultTimeout: TimeInterval = 600
    static let timeoutRange: ClosedRange<TimeInterval> = 10...7200

    init(command: String, timeout: TimeInterval = ProjectCheck.defaultTimeout, autoSend: Bool = false, paths: [String] = []) {
        self.command = command
        self.timeout = min(max(timeout, Self.timeoutRange.lowerBound), Self.timeoutRange.upperBound)
        self.autoSend = autoSend
        self.paths = paths
    }

    private enum CodingKeys: String, CodingKey { case command, timeout, autoSend, paths }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(command: try container.decode(String.self, forKey: .command),
                  timeout: try container.decodeIfPresent(TimeInterval.self, forKey: .timeout) ?? Self.defaultTimeout,
                  autoSend: try container.decodeIfPresent(Bool.self, forKey: .autoSend) ?? false,
                  paths: try container.decodeIfPresent([String].self, forKey: .paths) ?? [])
    }
}

/// The checks the user has saved, by project root, in Tellurion's own folder.
///
/// A check is only ever set here, from the Checks window. Nothing inside a repository is read
/// for it, so opening a clone can't make the app run something.
struct ProjectCheckStore {
    /// `~/.ghostty-extreme/checks/checks.json`.
    static var defaultURL: URL { folder.appendingPathComponent("checks.json") }
    static var folder: URL { AgentTools.root.appendingPathComponent("checks", isDirectory: true) }

    private struct File: Codable {
        var projects: [String: ProjectCheck]
    }

    private static let log = StoredFile.logger("Checks")

    let url: URL
    private(set) var checks: [String: ProjectCheck] = [:]
    /// The saved file was there and couldn't be read; it was set aside and the list starts empty.
    private(set) var wasUnreadable = false

    init(url: URL = ProjectCheckStore.defaultURL) {
        self.url = url
        switch StoredFile.load(File.self, from: url, what: "the project checks", log: Self.log) {
        case .loaded(let file): checks = file.projects.filter { !$0.value.command.isEmpty }
        case .unreadable: wasUnreadable = true
        case .missing: break
        }
    }

    /// A project root as it's keyed: no trailing slash, no `.` or `..` parts.
    static func key(_ root: String) -> String {
        (root as NSString).standardizingPath
    }

    func check(for root: String) -> ProjectCheck? {
        checks[Self.key(root)]
    }

    /// Saves `check` for `root`. Nil, or a command that's only spaces, removes it. The command
    /// keeps everything between its first and last visible character as typed.
    @discardableResult
    mutating func set(_ check: ProjectCheck?, for root: String) -> Bool {
        let command = check?.command.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if var check, !command.isEmpty {
            check.command = command
            checks[Self.key(root)] = check
        } else {
            checks.removeValue(forKey: Self.key(root))
        }
        return StoredFile.write(json: File(projects: checks), to: url, what: "the project checks", log: Self.log)
    }

    /// The saved project that `folder` is in: itself or the nearest one above it.
    func root(containing folder: String) -> String? {
        let folder = Self.key(folder)
        return checks.keys
            .filter { folder == $0 || folder.hasPrefix($0 == "/" ? "/" : $0 + "/") }
            .max { $0.count < $1.count }
    }
}

/// Which saved check covers a repository, and so where a check runs and whose settings it
/// takes. A check always runs in the repository's own top folder (a worktree's, for a session
/// in a worktree), and its run and its log belong to that folder; its command, timeout and
/// whether failures go back come from the project it was saved for.
enum CheckOwner {
    /// A worktree Tellurion made: the project it was made from, and its own folder.
    struct Worktree: Equatable {
        let project: String
        let path: String

        init(project: String, path: String) {
            self.project = ProjectCheckStore.key(project)
            self.path = ProjectCheckStore.key(path)
        }
    }

    /// The worktree `folder` is in, itself or below it.
    static func worktree(containing folder: String, in worktrees: [Worktree]) -> Worktree? {
        let folder = ProjectCheckStore.key(folder)
        return worktrees.filter { folder == $0.path || folder.hasPrefix($0.path + "/") }.max { $0.path.count < $1.path.count }
    }

    /// The projects `folder`'s worktree was made from, the nearest first: more than one when a
    /// worktree was made from another. Empty for a folder in none.
    static func projects(above folder: String, in worktrees: [Worktree]) -> [String] {
        var found: [String] = []
        var place = ProjectCheckStore.key(folder)
        // The list is read from a file, so one that leads back to itself has to end too.
        while let project = worktree(containing: place, in: worktrees)?.project, project != place, !found.contains(project) {
            found.append(project)
            place = project
        }
        return found
    }

    /// The folder whose saved check covers the repository whose top folder is `top`: `top`
    /// when one is saved for it; else, for a worktree, its project's (from the worktrees
    /// Tellurion knows, or `main`, the checkout git names as the worktree's own); else none.
    /// A race's copy or a night shift's worktree (`refereed`) never takes its project's: the
    /// race and the shift run that check themselves, and a failure sent to one racer would
    /// change the race.
    static func project(of top: String, saved: (String) -> Bool, worktrees: [Worktree], main: String? = nil,
                        refereed: Bool = false) -> String? {
        let top = ProjectCheckStore.key(top)
        if saved(top) { return top }
        if refereed { return nil }
        if let known = projects(above: top, in: worktrees).first(where: saved) { return known }
        if let main = main.map(ProjectCheckStore.key), main != top, saved(main) { return main }
        return nil
    }

    /// Whether `folder` is one of `folders` or inside one.
    static func isInside(_ folder: String, anyOf folders: [String]) -> Bool {
        let folder = ProjectCheckStore.key(folder)
        return folders.map(ProjectCheckStore.key).contains { folder == $0 || folder.hasPrefix($0 + "/") }
    }

    /// The checkout that owns git's common directory, as `git rev-parse --git-common-dir`
    /// gives it for a worktree: "/work/app/.git" is "/work/app". Nil for one that isn't a
    /// `.git` folder (a bare repository has no checkout of its own).
    static func mainCheckout(commonDir: String) -> String? {
        let dir = ProjectCheckStore.key(commonDir.trimmingCharacters(in: .whitespacesAndNewlines))
        guard (dir as NSString).lastPathComponent == ".git" else { return nil }
        let main = (dir as NSString).deletingLastPathComponent
        return main.isEmpty ? nil : main
    }
}
#endif
