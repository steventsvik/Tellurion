#if os(macOS)
import Foundation

/// A look at Decepticon: what one finds, what the page shows after it, and what is said when
/// looks go unanswered. Nothing here keeps anything; the workspace takes the looks and
/// applies them.
extension DecepticonWorkspace {
    /// What one look found.
    struct Look {
        var standing: DecepticonPin.Standing
        var setUp: Bool
        /// `status --json`'s answer; nil when it wasn't asked or didn't answer.
        var services: [Service]?
        /// What `DecepticonStack.problem` said.
        var stackProblem: String?
        var docker: DecepticonDocker.Standing = .unknown
        /// What the launcher said when `status` failed; nil when it answered or wasn't asked.
        var said: String?
    }

    /// What the page shows after a look. An answer replaces what was shown; a look that got no
    /// answer changes nothing until the second in a row, so one slow answer doesn't make the
    /// page say "stopped" and "running" by turns.
    nonisolated static func after(_ look: Look, state: State, services: [Service], misses: Int)
        -> (state: State, services: [Service], misses: Int) {
        switch look.standing {
        case .missing: return (.notInstalled, [], 0)
        case .other: return (.otherLauncher, [], 0)
        case .pinned: break
        }
        guard look.stackProblem == nil else { return (.needsFiles, [], 0) }
        guard look.setUp else { return (.needsSetup, [], 0) }
        if let answered = look.services {
            return (answered.contains(where: \.running) ? .running : .installed, answered, 0)
        }
        if misses + 1 < 2, state == .installed || state == .running { return (state, services, misses + 1) }
        return (.installed, [], misses + 1)
    }

    nonisolated static func look() -> Look {
        var look = Look(standing: DecepticonPin.standing(), setUp: DecepticonEnvironment.isSetUp(), services: nil)
        #if TELLURION_TEST_HOOKS
        if runnerOverride != nil {
            look.standing = .pinned
        } else {
            look.docker = DecepticonDocker.standing()
        }
        #else
        look.docker = DecepticonDocker.standing()
        #endif
        look.stackProblem = look.standing == .pinned ? DecepticonStack.problem() : nil
        guard look.standing == .pinned, look.stackProblem == nil, look.setUp,
              let status = launcher(["status", "--json"], timeout: 20) else { return look }
        guard status.ok else {
            look.said = statusProblem(status)
            return look
        }
        look.services = parseServices(status.text)
        return look
    }

    nonisolated static let unanswered = "Decepticon's services don't answer. Is Docker running?"
    nonisolated static let statusFailed = "Decepticon couldn't say how its services are."

    /// A failed `status`, in the launcher's own words where it had any.
    nonisolated static func statusProblem(_ output: ProcessRunner.Output) -> String {
        complaint(output, otherwise: statusFailed)
    }

    /// What to say when looks go unanswered; nil when there is nothing to say. Not on the
    /// first miss, and not when the Docker line on the page already gives the reason. The
    /// launcher's own words come before the guess about Docker.
    nonisolated static func unansweredText(misses: Int, state: State, docker: DecepticonDocker.Standing, said: String?) -> String? {
        guard misses >= 2, state == .installed, DecepticonDocker.text(docker) == nil else { return nil }
        return said ?? unanswered
    }
}
#endif
