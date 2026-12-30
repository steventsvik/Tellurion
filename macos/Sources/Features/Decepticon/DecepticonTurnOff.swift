#if os(macOS)
import AppKit

/// Switching the feature off in Settings. Decepticon's services keep running in Docker by
/// design, so when any is running the switch asks first what to do about them.
@MainActor
enum DecepticonTurnOff {
    enum Answer {
        case stopAndTurnOff
        case leaveRunning
        case cancel
    }

    static let question = "Decepticon's services are still running in Docker. Turning the feature off hides Decepticon in Tellurion but does not stop them, and a run under way would continue."
    static let unchecked = "Couldn't check whether Decepticon's services are running."

    /// Set while the switch is really being turned off, so `TellurionSettings.set` lets it by.
    nonisolated(unsafe) static var passing = false

    /// What the pieces of the flow are, so a test can put its own in their place.
    struct Parts {
        /// Whether a service is running; nil when that couldn't be found out.
        var running: (@escaping (Bool?) -> Void) -> Void
        var ask: () -> Answer
        /// Cancels a run under way and stops the services; says whether that worked.
        var stop: (@escaping (Bool) -> Void) -> Void
        var turnOff: () -> Void
        var note: (String) -> Void
    }

    private static var asking = false

    /// What a look says about running services; nil when it couldn't find out. Decepticon
    /// that was never set up has no `.env`, and its launcher starts no service without one:
    /// there is nothing that could be running, and nothing to warn about.
    nonisolated static func running(after look: DecepticonWorkspace.Look) -> Bool? {
        guard look.setUp else { return false }
        return look.services.map { $0.contains(where: \.running) }
    }

    static func begin(_ given: Parts? = nil) {
        guard !asking else { return }
        let parts = given ?? .live
        asking = true
        parts.running { running in
            asking = false
            guard let running else {
                parts.turnOff()
                parts.note(unchecked)
                return
            }
            guard running else { return parts.turnOff() }
            switch parts.ask() {
            case .cancel:
                break
            case .leaveRunning:
                parts.turnOff()
            case .stopAndTurnOff:
                parts.stop { stopped in
                    // A stop that failed leaves the feature on, with the error where it shows.
                    if stopped { parts.turnOff() }
                }
            }
        }
    }
}

extension DecepticonTurnOff.Parts {
    @MainActor static var live: DecepticonTurnOff.Parts {
        DecepticonTurnOff.Parts(
            running: { answer in
                DispatchQueue.global(qos: .userInitiated).async {
                    let running = DecepticonTurnOff.running(after: DecepticonWorkspace.look())
                    DispatchQueue.main.async { answer(running) }
                }
            },
            ask: {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Stop Decepticon's services?"
                alert.informativeText = DecepticonTurnOff.question
                alert.addButton(withTitle: "Stop Services and Turn Off")
                alert.addButton(withTitle: "Turn Off, Leave Running")
                alert.addButton(withTitle: "Cancel")
                switch alert.runModal() {
                case .alertFirstButtonReturn: return .stopAndTurnOff
                case .alertSecondButtonReturn: return .leaveRunning
                default: return .cancel
                }
            },
            stop: { done in
                DecepticonWorkspace.shared.stopServices { stopped in
                    if !stopped { DecepticonWindow.show() }
                    done(stopped)
                }
            },
            turnOff: {
                DecepticonTurnOff.passing = true
                TellurionSettings.shared.set(.decepticon, on: false)
                DecepticonTurnOff.passing = false
            },
            note: { text in
                let alert = NSAlert()
                alert.messageText = "Decepticon was turned off"
                alert.informativeText = text + " If they are, they keep running until you stop them with `\(DecepticonWorkspace.typedLauncher) stop`."
                alert.addButton(withTitle: "OK")
                alert.runModal()
            })
    }
}
#endif
