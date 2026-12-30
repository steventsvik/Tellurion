#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// A big tool shown as a page: it takes the terminal's place in the window, beside the sidebar,
/// until a session is picked again. The rail down the sidebar's edge is how you get to one.
/// Only what is worked in gets a page; everything else stays a window under the rail's "…".
enum SidebarPage: String, CaseIterable, Identifiable {
    case orchestrator, agents, inbox, dreams, studio, artex, localModels, modelLab, experiments, proofs
    /// At the rail's foot: what already happened.
    case history
    /// A standing agent's chat. Reached from the agent, not from the rail.
    case chat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .orchestrator: return "Teams"
        case .agents: return "Agents"
        case .inbox: return "Inbox"
        case .artex: return "ARTEX Pentest"
        case .localModels: return "Local Models"
        case .modelLab: return "Model Lab"
        case .experiments: return "Experiment Lab"
        case .proofs: return "Proofs"
        case .dreams: return "Dream Mode"
        case .studio: return "Creation Studio"
        case .history: return "History"
        case .chat: return "Chat"
        }
    }

    var detail: String {
        switch self {
        case .orchestrator: return "Your managers and the agents on their teams"
        case .agents: return "Standing agents, scheduled tasks, the night shift and races"
        case .inbox: return "Issues, pull requests and agents' finished changes waiting on you"
        case .artex: return "Autonomous security tests of your own targets"
        case .localModels: return "Chat with a model on this Mac, or on Venice"
        case .modelLab: return "Teach a model your examples, or train one from nothing"
        case .experiments: return "Improve one number, one attempt at a time"
        case .proofs: return "Theorems your agents prove, checked by Lean"
        case .studio: return "Make pictures, 3D scenes, films and sound"
        case .dreams: return "What would make you and your agents work better together"
        case .history: return "The journal, agents' activity and a search of every session"
        case .chat: return "Your chat with a standing agent"
        }
    }

    var symbol: String {
        switch self {
        case .orchestrator: return "point.3.connected.trianglepath.dotted"
        case .agents: return "person.2"
        case .inbox: return "tray"
        case .artex: return "shield.lefthalf.filled"
        case .localModels: return "cpu"
        case .modelLab: return "flask"
        case .experiments: return "chart.line.downtrend.xyaxis"
        case .proofs: return "function"
        case .dreams: return "moon.stars"
        case .studio: return "paintbrush.pointed"
        case .history: return "clock.arrow.circlepath"
        case .chat: return "bubble.left"
        }
    }

    /// The page is offered when any of these is on.
    var features: [TellurionFeature] {
        switch self {
        case .orchestrator: return [.orchestrator, .missionControl]
        case .agents: return [.scheduled, .nightShift, .races]
        case .inbox: return [.inbox, .review]
        case .artex: return [.pentest]
        case .localModels: return [.localModels]
        case .modelLab: return [.modelLab]
        case .experiments: return [.experiments]
        case .proofs: return [.proofs]
        case .dreams: return [.dreams]
        case .studio: return [.studio]
        case .history: return [.journal, .activity, .sessionSearch]
        case .chat: return [.scheduled]
        }
    }

    /// What a page holds, when it gathers more than one tool: named in its bar, each offered
    /// only while its own feature is on.
    struct Section: Identifiable, Equatable {
        let id: String
        let title: String
        let feature: TellurionFeature
    }

    var sections: [Section] {
        switch self {
        case .orchestrator:
            return [Section(id: "map", title: "Teams", feature: .orchestrator),
                    Section(id: "all", title: "Every agent", feature: .missionControl)]
        case .agents:
            return [Section(id: "standing", title: "Agents", feature: .scheduled),
                    Section(id: "scheduled", title: "Scheduled", feature: .scheduled),
                    Section(id: "night", title: "Night shift", feature: .nightShift),
                    Section(id: "races", title: "Races", feature: .races)]
        case .inbox:
            return [Section(id: "issues", title: "Issues and pull requests", feature: .inbox),
                    Section(id: "changes", title: "Agents' changes", feature: .review)]
        case .history:
            return [Section(id: "journal", title: "Journal", feature: .journal),
                    Section(id: "activity", title: "Activity", feature: .activity),
                    Section(id: "sessions", title: "Search sessions", feature: .sessionSearch)]
        case .artex, .localModels, .modelLab, .experiments, .proofs, .dreams, .studio, .chat:
            return []
        }
    }

    /// The least room the page's content is laid out in; in a smaller window it scrolls.
    func floor(_ section: String?) -> CGSize {
        switch self {
        case .history: return section == "activity" ? CGSize(width: 900, height: 600) : CGSize(width: 680, height: 440)
        // Less than its own window's floor: a new window leaves a page about 800 points, and at
        // 900 the page was laid out wider than that and cut off at the right.
        case .artex: return CGSize(width: 640, height: 440)
        case .orchestrator: return section == "all" ? CGSize(width: 900, height: 520) : CGSize(width: 380, height: 400)
        case .modelLab: return CGSize(width: 760, height: 520)
        case .experiments: return CGSize(width: 640, height: 480)
        case .studio: return CGSize(width: 860, height: 520)
        case .dreams: return CGSize(width: 640, height: 480)
        case .inbox, .agents, .proofs, .localModels: return CGSize(width: 560, height: 480)
        case .chat: return CGSize(width: 420, height: 360)
        }
    }

    /// The rail's groups: your agents and what waits on you, then the workshops. History is at its foot.
    static let groups: [[SidebarPage]] = [[.orchestrator, .agents, .inbox, .dreams], [.studio, .artex, .localModels, .modelLab, .experiments, .proofs]]
}

/// Which page is showing. One for the app: every tab is its own window, and a page stays put
/// as they come and go. Picking a session, or moving to another tab, goes back to the terminal.
final class SidebarPages: ObservableObject {
    static let shared = SidebarPages()

    @Published private(set) var page: SidebarPage?
    /// The part of each page last looked at.
    @Published private var chosen: [SidebarPage: String] = [:]
    /// The terminal window the page was opened over.
    private var home: ObjectIdentifier?
    /// That window is a board. Its page is its own: a window of tabs beside it doesn't show it.
    @Published private(set) var overBoard = false
    /// What a page does with Esc before it's closed; true when it used it. Every tab has a page
    /// of its own, so each is kept under the window's controller it's shown over.
    private var escapes: [ObjectIdentifier: () -> Bool] = [:]

    func takesEscape(over owner: AnyObject, _ use: @escaping () -> Bool) { escapes[ObjectIdentifier(owner)] = use }

    func leavesEscape(over owner: AnyObject) { escapes[ObjectIdentifier(owner)] = nil }

    /// Esc, however it arrived: that window's page first, and then it closes the page.
    func escapePressed(over owner: AnyObject) {
        if escapes[ObjectIdentifier(owner)]?() != true { close() }
    }
    private var observer: NSObjectProtocol?
    private var presenting: NSObjectProtocol?
    private var switched: NSObjectProtocol?

    private init() {
        // "Show me this terminal" (an agent's card, a note's Open, a notification).
        presenting = NotificationCenter.default.addObserver(
            forName: Ghostty.Notification.ghosttyPresentTerminal, object: nil, queue: .main
        ) { [weak self] _ in self?.close() }
        // The page's feature was switched off while it showed.
        switched = NotificationCenter.default.addObserver(
            forName: TellurionSettings.featuresDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            if let self, let page = self.page, !Self.isOffered(page) { self.close() }
        }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            // Another tab came forward (⌘2, a new tab): that's asking for its terminal.
            guard let self, self.page != nil, let window = note.object as? NSWindow,
                  TerminalWindows.controller(of: window) != nil else { return }
            if let home = self.home, home != ObjectIdentifier(window) { self.close() }
            self.home = ObjectIdentifier(window)
            let board = TerminalWindows.controller(of: window) is BoardController
            if self.overBoard != board { self.overBoard = board }
        }
    }

    static func isOffered(_ page: SidebarPage) -> Bool { page.features.contains(where: TellurionSettings.isOn) }

    /// The page's parts that are turned on.
    static func sections(of page: SidebarPage) -> [SidebarPage.Section] {
        page.sections.filter { TellurionSettings.isOn($0.feature) }
    }

    /// The part of `page` that's showing: the one last picked, if it's still offered.
    func section(of page: SidebarPage) -> String? {
        let offered = Self.sections(of: page)
        return offered.first { $0.id == chosen[page] }?.id ?? offered.first?.id
    }

    func choose(_ section: String, of page: SidebarPage) {
        chosen[page] = section
    }

    func open(_ page: SidebarPage, section: String? = nil, over window: NSWindow?) {
        guard Self.isOffered(page) else { return }
        home = window.map(ObjectIdentifier.init)
        overBoard = TerminalWindows.controller(of: window) is BoardController
        if let section { chosen[page] = section }
        withAnimation(Motion.quick) { self.page = page }
    }

    func toggle(_ page: SidebarPage, section: String? = nil, over window: NSWindow?) {
        if self.page == page, section == nil || section == self.section(of: page) {
            close()
        } else {
            open(page, section: section, over: window)
        }
    }

    func close() {
        guard page != nil else { return }
        withAnimation(Motion.quick) { page = nil }
    }

    /// Shows or hides something beside the terminal. A page covers that, so it goes first, and
    /// what was already open under it stays: closing it unseen would look like nothing happened.
    static func besideTerminal(isOpen: Bool, _ toggle: () -> Void) {
        let covered = shared.page != nil
        shared.close()
        if !covered || !isOpen { toggle() }
    }

    /// `feature` is being turned off: a page that was only there for it goes too, and with it
    /// whatever its view would still read or start.
    func turningOff(_ feature: TellurionFeature) {
        if let page, Self.leaves(page, without: feature) { close() }
    }

    static func leaves(_ page: SidebarPage, without feature: TellurionFeature,
                       isOn: (TellurionFeature) -> Bool = TellurionSettings.isOn) -> Bool {
        page.features.contains(feature) && !page.features.contains { $0 != feature && isOn($0) }
    }

    /// The tabs window a shortcut or menu item would show a page in: the front window, when
    /// it's a window of tabs.
    static var frontTabs: TerminalController? {
        TerminalWindows.controller(of: NSApp.keyWindow ?? NSApp.mainWindow) as? TerminalController
    }

    /// The window a shortcut or menu item would show a page in: the front window, when it's a
    /// window of tabs or a board.
    static var frontHost: BaseTerminalController? {
        TerminalWindows.controller(of: NSApp.keyWindow ?? NSApp.mainWindow)
    }

    /// Whether `window` is where the page is showing.
    func isShown(over window: NSWindow?) -> Bool {
        page != nil && window.map(ObjectIdentifier.init) == home
    }

    /// Shows `page` in the window of tabs or the board in front; `window` opens the tool on its
    /// own when there is none, as from a tool's window or the phone.
    static func show(_ page: SidebarPage, section: String? = nil, or window: () -> Void) {
        if let host = frontHost, isOffered(page) {
            shared.open(page, section: section, over: host.window)
        } else {
            window()
        }
    }
}
#endif
