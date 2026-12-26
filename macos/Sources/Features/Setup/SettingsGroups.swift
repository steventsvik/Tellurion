#if os(macOS)
import Foundation

/// The kinds of feature, as Settings and the welcome window list them. Every feature is in
/// exactly one.
enum FeatureGroup: String, CaseIterable, Identifiable {
    case agents, review, tools, memory, models, devices

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: return "Agents"
        case .review: return "Review and safety"
        case .tools: return "Tools"
        case .memory: return "Memory and skills"
        case .models: return "Models"
        case .devices: return "Phone and glasses"
        }
    }

    var detail: String {
        switch self {
        case .agents: return "Running agents, watching them and handing them work"
        case .review: return "Checking what agents did, undoing it, and what they may do and spend"
        case .tools: return "The editor, previews and what sits beside the terminal"
        case .memory: return "What your agents remember and know how to do"
        case .models: return "Models on this Mac and from your own accounts"
        case .devices: return "Tellurion away from the keyboard"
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
        }
    }

    var features: [TellurionFeature] { TellurionFeature.allCases.filter { $0.group == self } }
}

extension TellurionFeature {
    var group: FeatureGroup {
        switch self {
        case .missionControl, .orchestrator, .scheduled, .races, .nightShift, .experiments, .proofs, .agentCommand, .inbox, .journal, .activity, .sessionSearch:
            return .agents
        case .review, .proof, .undo, .checks, .conflicts, .flightRules, .budgets:
            return .review
        case .editor, .visualFix, .localhost, .commandHistory, .git, .ports, .background, .environment, .simulator, .usage, .menuBar, .studio:
            return .tools
        case .memory, .sharedMemory, .skills, .dreams:
            return .memory
        case .localModels, .modelLab, .smallJobs, .pentest:
            return .models
        case .phone, .glasses:
            return .devices
        }
    }

    /// A feature that's set up rather than worked in has its window opened from its row in Settings.
    var settingsWindow: (symbol: String, detail: String, open: () -> Void)? {
        switch self {
        case .flightRules: return ("airplane", "What every agent may do without asking", FlightRulesWindow.show)
        case .budgets: return ("dollarsign.circle", "What a session may use before it stops", BudgetsWindow.show)
        case .phone: return (PixelIcon.phone.symbol, "Your terminal on your phone, paired devices", PhoneSetup.show)
        default: return nil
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
