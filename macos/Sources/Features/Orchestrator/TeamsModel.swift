#if os(macOS)
import Foundation

/// An agent as the Teams page shows it: in a manager's team, or in no team yet.
struct TeamMember: Identifiable, Equatable {
    let id: UUID
    let name: String
    var kind: VerticalTabAgentKind?
    var role: String?
    var activity: VerticalTabAgentActivity?
    /// What you or its manager last asked of it.
    var task: String?
    /// What it's at, in a few words.
    var now: String?
    var since: Date?
    /// The worktree or other folder it works in, when that isn't the team's own.
    var worktree: String?
    /// Its terminal didn't come back: there's nothing to go to or send to.
    var isMissing = false
    /// The agent that started it, when one did.
    var starter: ClassicOrchestratorRecord.Starter?
    /// Listed right under the one that started it.
    var isNested = false
    /// With no team: why, and the manager it would most likely belong to.
    var loose: Loose?
    /// Since when it's been at rest: at its prompt, finished or stopped. Nil while it works or waits for you.
    var quietSince: Date?
    /// When its terminal was first found gone.
    var missingSince: Date?

    struct Loose: Equatable {
        /// The team in its folder.
        var root: String?
        var manager: String?
        /// You took it off that team yourself.
        var wasRemoved = false
        var isFull = false
        /// The agent that started it, if one did.
        var starter: String?

        var why: String {
            guard let manager else { return starter.map { "Started by \($0). No manager in this folder" } ?? "No manager in this folder" }
            // A long name mustn't push what the agent is waiting for off its line.
            let name = OrchestratorTeams.clip(manager, 18)
            if wasRemoved { return "You removed it from \(name)'s team" }
            if let starter { return isFull ? "Started by \(starter). \(name)'s team is full" : "Started by \(starter), which wasn't on a team" }
            return "Not started by \(name), so not on the team"
        }
    }

    var needsYou: Bool { activity == .needsPermission || activity == .needsInput }
    var isWorking: Bool { activity == .working }

    /// The agent's kind, unless its name says it already.
    var kindName: String? {
        let kind = kind?.displayName ?? "Terminal"
        return isMissing || name.hasPrefix(kind) ? nil : kind
    }

    var line: String { isMissing ? "No terminal" : now ?? "At its prompt" }

    static func now(_ info: VerticalTabAgentInfo?) -> String? {
        guard let info else { return nil }
        if let detail = info.detail, !detail.isEmpty { return detail }
        if info.activity == .working, let action = info.lastAction, !action.isEmpty { return action }
        switch info.activity {
        case .ready: return "Waiting for a prompt"
        case .working: return "Thinking"
        case .needsPermission: return "Asking for permission"
        case .needsInput: return "Asking a question"
        case .done: return "Finished"
        case .failed: return "Stopped on an error"
        }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let seconds = Int(seconds)
        if seconds < 60 { return "\(max(1, seconds))s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }
}

/// A manager and its agents.
struct Team: Identifiable, Equatable {
    let root: String
    /// The manager's name.
    let name: String
    let folder: String
    var goal: String?
    /// The last thing the manager said.
    var says: String?
    var status = OrchestratorStatus()
    /// False for one that's only in the file, from before.
    var isOpen = true
    /// When you or its manager last said or did something here.
    var lastActive: Date?
    var members: [TeamMember] = []
    var id: String { root }

    var present: [TeamMember] { members.filter { !$0.isMissing } }
    var missing: [TeamMember] { members.filter(\.isMissing) }
    var needsYou: Bool { status.tone == .needsYou || members.contains(where: \.needsYou) }

    /// While it runs a command, the manager's own line; otherwise what its agents are at, so a
    /// team never reads "Idle" with an agent waiting on you.
    var line: String {
        guard isOpen else { return "Not open" }
        if status.running || status.busy || status.reviewing { return status.line }
        if present.isEmpty { return "No agents yet" }
        let asking = members.filter(\.needsYou).count, working = members.filter(\.isWorking).count
        var parts: [String] = []
        if asking > 0 { parts.append(asking == 1 ? "1 needs you" : "\(asking) need you") }
        if working > 0 { parts.append("\(working) working") }
        return parts.isEmpty ? status.line : parts.joined(separator: " · ")
    }

    var count: String { present.count == 1 ? "1 agent" : "\(present.count) agents" }
}

extension TeamMember.Loose {
    /// The manager of the agent's own folder, or else of the project that folder is a worktree of.
    static func find(folder: String?, project: String, pane: UUID, starter: String? = nil, teams: [Team], leftOut: (String) -> Set<UUID>) -> TeamMember.Loose {
        guard let team = teams.first(where: { $0.root == folder }) ?? teams.first(where: { $0.root == project }) else { return TeamMember.Loose(starter: starter) }
        return TeamMember.Loose(root: team.root, manager: team.name, wasRemoved: leftOut(team.root).contains(pane),
                                isFull: team.present.count >= OrchestratorTeams.maxAgents, starter: starter)
    }
}

/// Agents in a folder that no manager has. A folder's worktrees are listed with it.
struct LooseFolder: Identifiable, Equatable {
    let root: String
    let name: String
    var agents: [TeamMember]
    var id: String { root }
}

/// A line of the page the arrow keys stop at.
enum TeamsRow: Hashable {
    case team(String), folder(String), member(UUID)
    /// The line the idle teams are folded into, and the one for Unassigned's idle sessions.
    case idleTeams, idleSessions
}

/// What the page lists, and in what order.
enum TeamsList {
    /// Teams with something waiting on you first, then the order you put them in, then by name.
    /// `held` is what's on screen while the pointer is over it: nothing there changes places
    /// under the pointer, and a new team goes at the end.
    static func arranged(_ teams: [Team], order: [String], held: [String]? = nil) -> [Team] {
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let sorted = teams.sorted { a, b in
            if a.needsYou != b.needsYou { return a.needsYou }
            let (x, y) = (place[a.root] ?? .max, place[b.root] ?? .max)
            if x != y { return x < y }
            let names = a.name.localizedCaseInsensitiveCompare(b.name)
            return names == .orderedSame ? a.root < b.root : names == .orderedAscending
        }
        guard let held else { return sorted }
        return held.compactMap { root in sorted.first { $0.root == root } } + sorted.filter { !held.contains($0.root) }
    }

    /// `open` in the order they were first seen. The app lists its windows front to back, which
    /// changes with every click, and a row mustn't move from under the pointer.
    static func steady(_ open: [UUID], seen: inout [UUID]) -> [UUID] {
        let here = Set(open), known = Set(seen)
        seen = seen.filter(here.contains) + open.filter { !known.contains($0) }
        return seen
    }

    /// Each session an agent started goes right under that agent, when both are on the team.
    static func nested(_ members: [TeamMember]) -> [TeamMember] {
        let here = Set(members.map(\.id))
        func parent(_ member: TeamMember) -> UUID? {
            member.starter.flatMap { UUID(uuidString: $0.pane) }.flatMap { here.contains($0) && $0 != member.id ? $0 : nil }
        }
        let children = Dictionary(grouping: members.filter { parent($0) != nil }) { parent($0) ?? $0.id }
        var placed = Set<UUID>(), rows: [TeamMember] = []
        func add(_ member: TeamMember, nested: Bool) {
            guard placed.insert(member.id).inserted else { return }
            var member = member
            member.isNested = nested
            rows.append(member)
            for child in children[member.id] ?? [] { add(child, nested: true) }
        }
        for member in members where parent(member) == nil { add(member, nested: false) }
        // The file could say two started each other: they're listed all the same.
        for member in members { add(member, nested: false) }
        return rows
    }

    /// The order after moving a team one place up or down among all of them.
    static func order(_ roots: [String], moving root: String, by step: Int) -> [String] {
        guard let from = roots.firstIndex(of: root), roots.indices.contains(from + step) else { return roots }
        var roots = roots
        roots.swapAt(from, from + step)
        return roots
    }

    /// `ids` with `moving` together, right before `target` or right after it.
    static func placed<T: Hashable>(_ ids: [T], moving: [T], at target: T, after: Bool) -> [T] {
        let set = Set(moving)
        guard !set.contains(target) else { return ids }
        var rest = ids.filter { !set.contains($0) }
        guard let index = rest.firstIndex(of: target) else { return ids }
        // In the order they're listed in, then any that weren't listed yet.
        rest.insert(contentsOf: ids.filter(set.contains) + moving.filter { !ids.contains($0) }, at: after ? index + 1 : index)
        return rest
    }

    /// `ids` with `moving` together, one place up (-1) or down (1) past the next of the others.
    /// Nil when there's nowhere to go.
    static func shifted<T: Hashable>(_ ids: [T], moving: [T], by step: Int) -> [T]? {
        let set = Set(moving)
        guard let first = ids.firstIndex(where: set.contains), let last = ids.lastIndex(where: set.contains) else { return nil }
        var rest = ids.filter { !set.contains($0) }
        let above = ids[..<first].filter { !set.contains($0) }.count, through = ids[...last].filter { !set.contains($0) }.count
        guard step < 0 ? above > 0 : through < rest.count else { return nil }
        rest.insert(contentsOf: ids.filter(set.contains), at: step < 0 ? above - 1 : through + 1)
        return rest
    }

    /// What a search leaves. A team found by its own name, folder or goal keeps all its agents.
    static func found(_ teams: [Team], _ search: String) -> [Team] {
        let words = words(search)
        guard !words.isEmpty else { return teams }
        return teams.compactMap { team in
            if matches(words, [team.name, team.folder, team.goal]) { return team }
            var team = team
            team.members = team.members.filter { matches(words, $0, in: team.name) }
            return team.members.isEmpty ? nil : team
        }
    }

    static func found(_ folders: [LooseFolder], _ search: String) -> [LooseFolder] {
        let words = words(search)
        guard !words.isEmpty else { return folders }
        return folders.compactMap { folder in
            var folder = folder
            folder.agents = folder.agents.filter { matches(words, $0, in: folder.name) }
            return folder.agents.isEmpty ? nil : folder
        }
    }

    private static func words(_ search: String) -> [Substring] { search.split(whereSeparator: \.isWhitespace) }

    private static func matches(_ words: [Substring], _ member: TeamMember, in place: String) -> Bool {
        matches(words, [member.name, member.role, member.task, member.worktree, member.kind?.displayName, member.starter.map { "Started by " + $0.name }, member.line, place])
    }

    private static func matches(_ words: [Substring], _ texts: [String?]) -> Bool {
        let text = texts.compactMap { $0 }.joined(separator: "\n")
        return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }

    /// The page's lines from top to bottom; what's folded has only its first.
    static func rows(_ teams: [Team], _ folders: [LooseFolder], folded: Set<String>) -> [TeamsRow] {
        teams.flatMap { team in
            [.team(team.root)] + (folded.contains(team.root) ? [] : team.members.map { .member($0.id) })
        } + folders.flatMap { folder in
            [.folder(folder.root)] + (folded.contains(folder.root) ? [] : folder.agents.map { .member($0.id) })
        }
    }

    /// Splits agents by whether they fit: a team holds a fixed number.
    static func room(for count: Int, in members: Int) -> Int { max(0, min(count, OrchestratorTeams.maxAgents - members)) }
}

/// The agents picked on the page, the way a Finder list picks files.
struct TeamSelection: Equatable {
    private(set) var picked: Set<UUID> = []
    private(set) var anchor: UUID?

    var isEmpty: Bool { picked.isEmpty }

    mutating func click(_ id: UUID, command: Bool = false, shift: Bool = false, in order: [UUID]) {
        if shift, let anchor, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: id) {
            let range = order[min(a, b)...max(a, b)]
            picked = command ? picked.union(range) : Set(range)
            return
        }
        if command {
            if picked.remove(id) == nil { picked.insert(id) }
        } else {
            picked = [id]
        }
        anchor = id
    }

    mutating func all(_ order: [UUID]) { picked = Set(order) }

    mutating func clear() { self = TeamSelection() }

    /// Agents that left the page aren't picked any more: a button must never act on what you
    /// can't see.
    mutating func keep(_ order: [UUID]) {
        let next = picked.intersection(order)
        if next != picked { picked = next }
        if let current = anchor, !order.contains(current) { anchor = nil }
    }
}

/// Which folder a worktree belongs to, read from its `.git` file (no git is run).
enum TeamFolders {
    private static var known: [String: String] = [:]

    /// The main checkout of `root`, or `root` itself.
    static func main(of root: String) -> String {
        if let main = known[root] { return main }
        let file = URL(fileURLWithPath: root).appendingPathComponent(".git")
        var main = root
        if let size = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), size.isRegularFile == true, (size.fileSize ?? .max) < 8192,
           let text = try? String(contentsOf: file, encoding: .utf8), let found = checkout(gitFile: text, in: root),
           FileManager.default.fileExists(atPath: found) {
            // Spelled as the rest of the app compares folders.
            main = LocalhostProject(folder: found).root
        }
        known[root] = main
        return main
    }

    /// The folder holding the repository a worktree's `.git` file points into.
    static func checkout(gitFile: String, in root: String) -> String? {
        guard let line = gitFile.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
        let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        let full = path.hasPrefix("/") ? path : (root as NSString).appendingPathComponent(path)
        let parts = URL(fileURLWithPath: full).standardized.path
        guard let end = parts.range(of: "/.git/worktrees/", options: .backwards), end.lowerBound > parts.startIndex else { return nil }
        return String(parts[..<end.lowerBound])
    }
}
#endif
