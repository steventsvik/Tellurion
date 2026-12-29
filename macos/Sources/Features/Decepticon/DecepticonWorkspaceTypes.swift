#if os(macOS)
import Foundation

/// The workspace's pages, states and the things it lists.
extension DecepticonWorkspace {
    enum Page: String, CaseIterable, Identifiable {
        case overview
        case new
        case engagements
        case console
        case diagnostics

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "Overview"
            case .new: return "New Engagement"
            case .engagements: return "Engagements"
            case .console: return "Console"
            case .diagnostics: return "Diagnostics"
            }
        }

        var detail: String {
            switch self {
            case .overview: return "The run, approvals and services"
            case .new: return "Target, scope and limits"
            case .engagements: return "Saved workspaces and scope"
            case .console: return "Decepticon's own CLI"
            case .diagnostics: return "Version, data and checks"
            }
        }

        /// Whether the page has anything to offer in `state`. Overview, Engagements and
        /// Diagnostics always do. The console needs the pinned launcher and its files, since
        /// setup happens there; a new engagement needs Decepticon set up as well.
        func offered(in state: State) -> Bool {
            switch self {
            case .overview, .engagements, .diagnostics: return true
            case .console: return [.needsSetup, .installed, .running].contains(state)
            case .new: return [.installed, .running].contains(state)
            }
        }

        var symbol: String {
            switch self {
            case .overview: return "shield.lefthalf.filled"
            case .new: return "plus.circle"
            case .engagements: return "scope"
            case .console: return "apple.terminal"
            case .diagnostics: return "stethoscope"
            }
        }
    }

    enum State: Equatable {
        case unknown
        /// No launcher on this Mac.
        case notInstalled
        /// A launcher that isn't the pinned release's. It is never run.
        case otherLauncher
        /// The pinned launcher, but the version marker or the two configuration files beside
        /// it aren't the pinned release's. Nothing is started.
        case needsFiles
        /// The pinned launcher, and no `.env` yet: Decepticon hasn't been set up.
        case needsSetup
        case installed
        case running
    }

    struct Engagement: Identifiable, Equatable {
        let name: String
        /// The launcher said `red approved` for it, in those words. Never true otherwise.
        let ready: Bool
        var id: String { name }

        /// What the list says under its name. Decepticon lists an engagement as approved
        /// when its folder holds a scope with at least one target in it, and as not approved
        /// otherwise; its red-team agents run only for the first kind.
        var scopeNote: String {
            ready ? "Has a scope on file: Decepticon's red-team agents can run for it, inside that scope."
                : "No scope on file, so Decepticon runs nothing for it. A scope is set when an engagement is made: make a new one."
        }
    }

    struct Service: Identifiable, Equatable {
        let name: String
        let state: String
        let health: String
        var id: String { name }

        var running: Bool {
            ["running", "restarting"].contains(state.lowercased())
        }
    }

    /// The run Tellurion started and is watching: for its approvals and its time limit.
    struct Run: Codable, Equatable {
        let name: String
        let thread: String
        let started: Date
        let deadline: Date
    }

    /// A saved engagement the user asked to open, shown with its scope before anything runs.
    struct Opening: Identifiable, Equatable {
        let name: String
        let continuing: Bool
        /// Nil: it has no readable scope file, and can't be opened from Tellurion.
        let scope: DecepticonScope?
        /// What `.env` lacks for it (a cap, approval), as the sheet says it. Tellurion sets
        /// these before it opens.
        var lacking: [String] = []
        var id: String { name }
    }
}
#endif
