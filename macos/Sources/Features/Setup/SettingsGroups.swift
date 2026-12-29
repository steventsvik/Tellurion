#if os(macOS)
import Foundation

/// The kinds of feature, as Settings and the welcome window list them. Every feature is in
/// exactly one.
enum FeatureGroup: String, CaseIterable, Identifiable {
    case agents, review, tools, memory, models, devices, boards
    /// The offensive security tools (`DarkSide`). Last, and apart from the others in the list.
    case darkSide = "darkside"

    /// The groups the welcome window offers: a first run doesn't offer attack tools.
    static let welcome = allCases.filter { $0 != .darkSide }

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
        case .darkSide: return "Dark Side"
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
        case .darkSide: return "Offensive security tools. They attack real systems: use them only on targets you own or are authorized in writing to test."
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
        case .darkSide: return "moon.stars"
        }
    }

    /// More words a search may find the group's features by, beside its name.
    var words: String { self == .darkSide ? DarkSide.words : "" }

    var features: [TellurionFeature] { TellurionFeature.allCases.filter { $0.group == self } }
}

extension TellurionFeature {
    var group: FeatureGroup {
        // A tool the Dark Side lists is there and nowhere else, whatever is below.
        if DarkSide.features.contains(self) { return .darkSide }
        switch self {
        case .missionControl, .orchestrator, .scheduled, .races, .nightShift, .experiments, .proofs, .agentCommand, .inbox, .journal, .activity, .sessionSearch, .webTool:
            return .agents
        case .review, .proof, .undo, .checks, .conflicts, .flightRules, .budgets:
            return .review
        case .editor, .visualFix, .localhost, .commandHistory, .git, .ports, .background, .environment, .simulator, .usage, .menuBar, .studio:
            return .tools
        case .memory, .sharedMemory, .skills, .dreams, .accounts:
            return .memory
        case .localModels, .modelLab, .smallJobs:
            return .models
        case .phone, .glasses:
            return .devices
        case .webTiles, .ink, .documents, .diagrams, .missionMap, .media:
            return .boards
        case .pentest, .decepticon:
            return .darkSide
        }
    }

    /// A feature that's set up rather than worked in has its window opened from its row in Settings.
    var settingsWindow: (symbol: String, detail: String, open: () -> Void)? {
        switch self {
        case .flightRules: return ("airplane", "What every agent may do without asking", FlightRulesWindow.show)
        case .budgets: return ("dollarsign.circle", "What a session may use before it stops", BudgetsWindow.show)
        case .phone: return (PixelIcon.phone.symbol, "Your terminal on your phone, paired devices", PhoneSetup.show)
        case .webTool: return (PixelIcon.globe.symbol, "Which agents have web search and page reading, and Agent Reach", WebToolWindow.show)
        default: return nil
        }
    }

    /// The features whose name or description has every word of `query`.
    static func matching(_ query: String) -> [TellurionFeature] {
        let words = ToolsPanelSize.words(query)
        guard !words.isEmpty else { return [] }
        return allCases.filter { ToolsPanelSize.matches(words, title: $0.title, detail: $0.detail, group: $0.group.title + " " + $0.group.words) }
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
