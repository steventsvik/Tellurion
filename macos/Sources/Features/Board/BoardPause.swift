#if os(macOS)
import Darwin
import Foundation

/// Pauses and resumes everything running in a tile: its shell, the agent and whatever the
/// agent started. Each terminal's processes carry its surface id in `surfaceKey`, so they're
/// found even after an agent starts its own children.
///
/// The shell is stopped before what it runs and continued after it, so it never sees its job
/// stop: otherwise it would print "suspended" and take the terminal back from the agent.
enum BoardPause {
    static let surfaceKey = "GHOSTTY_EXTREME_SURFACE"
    /// In order, so a quick pause and resume can't swap.
    static let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.board-pause", qos: .userInitiated)

    /// Stops (or continues) the processes of these terminals. Call off the main thread.
    static func set(_ paused: Bool, surfaces: Set<UUID>) {
        guard !surfaces.isEmpty else { return }
        let wanted = Set(surfaces.map(\.uuidString))
        var parents: [Int32: Int32] = [:]
        var found: [Int32] = []
        for pid in ProcessProbe.userPIDs() where pid != getpid() {
            guard let info = ProcessProbe.bsdInfo(pid) else { continue }
            parents[pid] = info.ppid
            if let surface = ProcessProbe.environment(pid, surfaceKey), wanted.contains(surface) { found.append(pid) }
        }
        // macOS hides the environment of its own programs (/bin/zsh, /bin/bash), so a tile's
        // shell isn't found by its tag. It's the untagged parent of what's tagged, up to the
        // root-owned login, which isn't one of ours.
        var tagged = Set(found)
        for pid in found {
            var current = pid
            while let parent = parents[current], parents[parent] != nil, !tagged.contains(parent),
                  ProcessProbe.procArgs(parent)?.environment.isEmpty != false {
                found.append(parent)
                tagged.insert(parent)
                current = parent
            }
        }
        for pid in order(found, parents: parents, paused: paused) {
            kill(pid, paused ? SIGSTOP : SIGCONT)
        }
    }

    /// The processes in the order to signal them: outermost first (the shell, then what it
    /// runs) when pausing, and the reverse when resuming.
    static func order(_ found: [Int32], parents: [Int32: Int32], paused: Bool) -> [Int32] {
        let mine = Set(found)
        // How many of a process's ancestors are in the tile: 0 for the shell.
        func depth(_ pid: Int32) -> Int {
            var depth = 0, current = pid
            while let parent = parents[current], mine.contains(parent), depth < 64 {
                depth += 1
                current = parent
            }
            return depth
        }
        let outermostFirst = found.sorted { depth($0) < depth($1) }
        return paused ? outermostFirst : outermostFirst.reversed()
    }
}

extension BoardPause {
    /// The agent CLI running in each of these terminals (BoardAgent binaries), found by their
    /// processes: for agents started by hand that haven't reported anything yet. Call off the
    /// main thread.
    static func agents(in surfaces: Set<UUID>) -> [UUID: String] {
        guard !surfaces.isEmpty else { return [:] }
        let wanted = Dictionary(uniqueKeysWithValues: surfaces.map { ($0.uuidString, $0) })
        let binaries = Set(BoardAgent.catalog.map(\.binary))
        var found: [UUID: String] = [:]
        for pid in ProcessProbe.userPIDs() where pid != getpid() {
            guard let process = ProcessProbe.procArgs(pid),
                  let tag = process.environment.first(where: { $0.hasPrefix(surfaceKey + "=") }),
                  let surface = wanted[String(tag.dropFirst(surfaceKey.count + 1))], found[surface] == nil else { continue }
            if let name = agent(in: process.arguments, among: binaries) { found[surface] = name }
        }
        return found
    }

    /// The agent a process is, from its arguments: the program itself, or the script a
    /// runtime runs ("node …/bin/codex.js"). The second argument only counts after a runtime:
    /// `tail -f codex.log` and `less claude.md` aren't agents, and text typed at them would
    /// reach the shell once they quit.
    static func agent(in arguments: [String], among binaries: Set<String>) -> String? {
        func name(_ argument: String) -> String { ((argument as NSString).lastPathComponent as NSString).deletingPathExtension }
        guard let first = arguments.first.map(name) else { return nil }
        if binaries.contains(first) { return first }
        guard ["node", "bun", "deno", "python", "python3"].contains(first), arguments.count > 1 else { return nil }
        let second = name(arguments[1])
        return binaries.contains(second) ? second : nil
    }
}

extension BoardController {
    /// Pauses or resumes tiles (all of them when `ids` is nil). Paused tiles show it in their
    /// title bar; closing one continues it first so it can quit.
    func setPaused(_ paused: Bool, _ ids: [UUID]? = nil) {
        let targets = Set(ids ?? model.surfaces.map(\.id)).intersection(model.surfaces.map(\.id))
        let changing = paused ? targets.subtracting(model.paused) : targets.intersection(model.paused)
        guard !changing.isEmpty else { return }
        if paused { model.paused.formUnion(changing) } else { model.paused.subtract(changing) }
        BoardPause.queue.async { BoardPause.set(paused, surfaces: changing) }
    }
}
#endif
