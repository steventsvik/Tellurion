#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// A big tool shown as a page: it takes the terminal's place in the window, beside the sidebar,
/// until a session is picked again. The rail down the sidebar's edge is how you get to one.
enum SidebarPage: String, CaseIterable, Identifiable {
    case inbox, review, missionControl, orchestrator, agents, activity, artex, skills, modelLab

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox: return "Inbox"
        case .review: return "Review"
        case .missionControl: return "Mission Control"
        case .orchestrator: return "Orchestrator"
        case .agents: return "Agents"
        case .activity: return "Activity"
        case .artex: return "ARTEX Pentest"
        case .skills: return "Skills"
        case .modelLab: return "Model Lab"
        }
    }

    var detail: String {
        switch self {
        case .inbox: return "Issues and reviews waiting on you"
        case .review: return "Each agent's finished work"
        case .missionControl: return "Every agent as a live card"
        case .orchestrator: return "One command for this project's agents"
        case .agents: return "Standing agents with a purpose and a memory"
        case .activity: return "Time, prompts, files and tokens"
        case .artex: return "Autonomous security tests of your own targets"
        case .skills: return "Installed skills, updates, trending"
        case .modelLab: return "Teach a model your examples, or train one from nothing"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: return "tray"
        case .review: return "checklist"
        case .missionControl: return "square.grid.2x2"
        case .orchestrator: return "point.3.connected.trianglepath.dotted"
        case .agents: return "person.2"
        case .activity: return "chart.bar"
        case .artex: return "shield.lefthalf.filled"
        case .skills: return "sparkles"
        case .modelLab: return "flask"
        }
    }

    var feature: TellurionFeature {
        switch self {
        case .inbox: return .inbox
        case .review: return .review
        case .missionControl: return .missionControl
        case .orchestrator: return .orchestrator
        case .agents: return .scheduled
        case .activity: return .activity
        case .artex: return .pentest
        case .skills: return .skills
        case .modelLab: return .modelLab
        }
    }

    /// The least room the page's content is laid out in; in a smaller window it scrolls.
    var floor: CGSize {
        switch self {
        case .artex, .review, .activity: return CGSize(width: 900, height: 600)
        case .skills, .modelLab, .missionControl, .orchestrator: return CGSize(width: 720, height: 520)
        case .inbox, .agents: return CGSize(width: 520, height: 480)
        }
    }

    /// The rail's groups: what waits on you, your agents, then the workshops.
    static let groups: [[SidebarPage]] = [
        [.inbox, .review],
        [.missionControl, .orchestrator, .agents],
        [.activity, .artex, .skills, .modelLab],
    ]
}

/// Which page is showing. One for the app: every tab is its own window, and a page stays put
/// as they come and go. Picking a session, or moving to another tab, goes back to the terminal.
final class SidebarPages: ObservableObject {
    static let shared = SidebarPages()

    @Published private(set) var page: SidebarPage?
    /// The terminal window the page was opened over.
    private var home: ObjectIdentifier?
    private var observer: NSObjectProtocol?
    private var presenting: NSObjectProtocol?

    private init() {
        // "Show me this terminal" (a Mission Control card, a note's Open, a notification).
        presenting = NotificationCenter.default.addObserver(
            forName: Ghostty.Notification.ghosttyPresentTerminal, object: nil, queue: .main
        ) { [weak self] _ in self?.close() }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            // Another tab came forward (⌘2, a new tab): that's asking for its terminal.
            guard let self, self.page != nil, let window = note.object as? NSWindow,
                  TerminalWindows.controller(of: window) != nil else { return }
            if let home = self.home, home != ObjectIdentifier(window) { self.close() }
            self.home = ObjectIdentifier(window)
        }
    }

    func open(_ page: SidebarPage, over window: NSWindow?) {
        guard TellurionSettings.isOn(page.feature) else { return }
        home = window.map(ObjectIdentifier.init)
        withAnimation(Motion.quick) { self.page = page }
    }

    func toggle(_ page: SidebarPage, over window: NSWindow?) {
        if self.page == page { close() } else { open(page, over: window) }
    }

    func close() {
        guard page != nil else { return }
        withAnimation(Motion.quick) { page = nil }
    }
}
#endif
