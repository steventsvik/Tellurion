#if os(macOS)
import Combine
import Foundation

/// How much of the Mac each localhost session's server uses. Apart from the sessions
/// themselves: a busy server's numbers change at every poll, and as part of a session each
/// change redrew the sidebar of every window, which doesn't show them.
final class LocalhostLoad: ObservableObject {
    static let shared = LocalhostLoad()

    struct Reading: Equatable {
        /// Percent of one core, as Activity Monitor counts it.
        var cpu: Double = 0
        var memoryMB: Double = 0
    }

    /// By session.
    @Published private(set) var readings: [String: Reading] = [:]

    subscript(id: String) -> Reading { readings[id] ?? Reading() }

    func show(_ next: [String: Reading]) {
        if next != readings { readings = next }
    }

    /// Turns processes' running totals of processor time into a share of a core, by how far
    /// each has come since the last look. Used from one queue.
    final class Meter {
        private var last: [Int32: (time: TimeInterval, at: TimeInterval)] = [:]

        /// Rounded the way it's shown, so an idle server's numbers hold still.
        func read(_ pids: Set<Int32>) -> Reading {
            var cpu = 0.0, memory = 0.0
            for pid in pids {
                guard let usage = ProcessProbe.usage(pid) else { continue }
                cpu += share(of: pid, time: usage.time, at: ProcessInfo.processInfo.systemUptime)
                memory += Double(usage.memory)
            }
            return Reading(cpu: cpu.rounded(), memoryMB: (memory / 1_048_576).rounded())
        }

        /// Zero the first time a process is seen, and when its number now belongs to another one.
        func share(of pid: Int32, time: TimeInterval, at now: TimeInterval) -> Double {
            defer { last[pid] = (time, now) }
            guard let before = last[pid], now > before.at, time >= before.time else { return 0 }
            return (time - before.time) / (now - before.at) * 100
        }

        func forget(except pids: Set<Int32>) {
            last = last.filter { pids.contains($0.key) }
        }
    }
}
#endif
