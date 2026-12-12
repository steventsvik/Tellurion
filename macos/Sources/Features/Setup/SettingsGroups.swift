#if os(macOS)
import Foundation

/// The kinds of feature, as Settings and the welcome window list them. Every feature is in
/// exactly one.
enum FeatureGroup: String, CaseIterable, Identifiable {
    case agents, review, tools, memory, models, devices, boards

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: return "Agents"
        case .review: return "Review and safety"
        case .tools: return "Tools"
        case .memory: return "Memory and skills"
        case .models: return "Models"
        case .devices: return "Phone and glasses"
        case .boards: return "Boards"
        }
    }

    var detail: String {
        switch self {
        case .agents: return "Running agents, watching them and handing them work"
        case .review: return "Checking what agents did, undoing it, and what they may do and spend"
        case .tools: return "The editor, previews and what sits beside the terminal"
        case .memory: return "What your agents remember and know how to do, and who they sign in as"
        case .models: return "Models on this Mac and from your own accounts"
        case .devices: return "Tellurion away from the keyboard"
        case .boards: return "Tiles and drawing in the Board edition"
        }
    }

    var symbol: String {
        switch self {
        case .agents: return "person.2"
        case .review: return "checkmark.shield"
        case .tools: return "wrench.and.screwdriver"
        case .memory: return "brain"
        case .models: return "cpu"
        case .devices: return "iphone"
        case .boards: return "rectangle.3.group"
        }
    }

    var features: [TellurionFeature] { TellurionFeature.allCases.filter { $0.group == self } }
}

extension TellurionFeature {
    var group: FeatureGroup {
        switch self {
        case .missionControl, .orchestrator, .scheduled, .races, .nightShift, .agentCommand, .inbox, .journal, .activity, .sessionSearch:
            return .agents
        case .review, .undo, .checks, .conflicts, .flightRules, .budgets:
            return .review
        case .editor, .visualFix, .localhost, .commandHistory, .git, .ports, .background, .environment, .simulator, .usage, .menuBar:
            return .tools
        case .memory, .sharedMemory, .skills, .accounts:
            return .memory
        case .localModels, .modelLab, .smallJobs, .pentest:
            return .models
        case .phone, .glasses:
            return .devices
        case .webTiles, .ink, .documents, .diagrams, .missionMap, .media:
            return .boards
        }
    }

    /// The features whose name or description has every word of `query`.
    static func matching(_ query: String) -> [TellurionFeature] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        return allCases.filter { feature in
            let text = (feature.title + " " + feature.detail + " " + feature.group.title).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}

/// A page of the Settings window.
enum SettingsPage: Hashable, Identifiable {
    case general, look, features(FeatureGroup)

    static let all: [SettingsPage] = [.general, .look] + FeatureGroup.allCases.map(SettingsPage.features)
    static let key = "TellurionSettingsPage"

    var id: String {
        switch self {
        case .general: return "general"
        case .look: return "look"
        case .features(let group): return group.rawValue
        }
    }

    init(id: String) { self = Self.all.first { $0.id == id } ?? .general }

    var title: String {
        switch self {
        case .general: return "General"
        case .look: return "Look"
        case .features(let group): return group.title
        }
    }

    var detail: String {
        switch self {
        case .general: return "The edition, a starting set of features, agent setup and shortcuts"
        case .look: return "Colors, motion and the sidebar"
        case .features(let group): return group.detail
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .look: return "paintbrush"
        case .features(let group): return group.symbol
        }
    }
}
#endif
