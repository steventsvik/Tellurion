#if os(macOS)
import Foundation

/// A starting point for a new agent: what it is for, already written. Everything about it
/// can be changed before and after the agent is made.
enum AgentTemplate: String, CaseIterable, Identifiable {
    case reviewer, ciWatcher, triager, dependencies, releaseNotes, researcher

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reviewer: return "Code reviewer"
        case .ciWatcher: return "CI watcher"
        case .triager: return "Issue triager"
        case .dependencies: return "Dependency keeper"
        case .releaseNotes: return "Release notes writer"
        case .researcher: return "Researcher"
        }
    }

    /// Who it is and what it does, in the words the agent is given.
    var purpose: String {
        switch self {
        case .reviewer:
            return "Reviews open pull requests and recent changes for bugs and risky edits, says what needs a second look and why, and never merges anything itself."
        case .ciWatcher:
            return "Watches CI. When a run fails it finds the cause, hands a fix to a worker on its own branch, and tells me what broke and what it did."
        case .triager:
            return "Reads new issues, asks for what is missing, points out duplicates, and tells me which ones are worth doing first and why."
        case .dependencies:
            return "Keeps dependencies current: checks what is out of date or has a security notice, updates in small steps on a branch, and runs the tests before telling me."
        case .releaseNotes:
            return "Writes release notes from what changed since the last release, for the people who use the product, in plain words."
        case .researcher:
            return "Looks things up before I decide: reads the code and the documentation, compares the options, and gives me a recommendation with what it checked."
        }
    }
}
#endif
