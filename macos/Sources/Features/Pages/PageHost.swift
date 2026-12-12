#if os(macOS)
import SwiftUI

/// The page that's showing, laid over the terminal's side of the window: a slim bar that says
/// where you are and how to get back, then the tool itself, the same view its window shows.
struct PageHost: View {
    let page: SidebarPage
    let owner: TerminalController

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle().fill(Tellurion.line).frame(height: 1)
            GeometryReader { geometry in
                let floor = page.floor
                if geometry.size.width >= floor.width && geometry.size.height >= floor.height {
                    content.frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    // A window smaller than the tool needs: it keeps its shape and scrolls.
                    ScrollView([.horizontal, .vertical]) {
                        content.frame(width: max(geometry.size.width, floor.width),
                                      height: max(geometry.size.height, floor.height))
                    }
                }
            }
        }
        .tellurionWindow()
        // Keys go to the page, not to the terminal under it; back to the terminal after.
        .onAppear { if owner.window?.isKeyWindow == true { owner.window?.makeFirstResponder(nil) } }
        .onDisappear {
            if owner.window?.isKeyWindow == true, let surface = owner.focusedSurface { Ghostty.moveFocus(to: surface) }
        }
        .onExitCommand { SidebarPages.shared.close() }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Button { SidebarPages.shared.close() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 9, weight: .semibold))
                    Text("Terminal")
                }
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to the terminal (Esc)")
            Text(page.title)
                .font(Tellurion.font(.label, weight: .semibold))
                .foregroundColor(Tellurion.text)
            Spacer(minLength: 8)
            Button(action: openInWindow) {
                Image(systemName: "macwindow.on.rectangle").font(.system(size: 11))
                    .foregroundColor(Tellurion.muted)
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(page.title) in its own window")
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
    }

    @ViewBuilder
    private var content: some View {
        let folder = owner.focusedSurface?.pwd
        switch page {
        case .inbox: IssueInboxWindow.page
        case .review: ReviewInbox.page
        case .missionControl: MissionControl.page
        case .orchestrator: OrchestratorPage(owner: owner)
        case .agents: StandingAgentsWindow.page(folder: folder)
        case .activity: ActivityDashboard.page
        case .artex: ArtexPentestWindow.page
        case .skills: SkillsWindow.page(folder: folder)
        case .modelLab: ModelLabWindow.page(folder: folder)
        }
    }

    /// The same tool in a window of its own, for a second display or to keep beside the terminal.
    private func openInWindow() {
        let folder = owner.focusedSurface?.pwd
        SidebarPages.shared.close()
        DispatchQueue.main.async {
            switch page {
            case .inbox: IssueInboxWindow.show()
            case .review: ReviewInbox.show()
            case .missionControl: MissionControl.show()
            case .orchestrator: ClassicOrchestrators.show(from: owner)
            case .agents: StandingAgentsWindow.show(folder: folder)
            case .activity: if !AgentToolWindows.isOpen(ActivityDashboard.windowID) { ActivityDashboard.toggle() }
            case .artex: ArtexPentestWindow.show()
            case .skills: SkillsWindow.show(folder: folder)
            case .modelLab: ModelLabWindow.show(folder: folder)
            }
        }
    }
}

/// The orchestrator of the project of the tab the page is over.
private struct OrchestratorPage: View {
    let owner: TerminalController
    @State private var orchestrator: ClassicOrchestrator?

    var body: some View {
        Group {
            if let orchestrator {
                ClassicOrchestratorView(orchestrator: orchestrator, brain: orchestrator.brain)
            } else {
                Color.clear
            }
        }
        .onAppear {
            let all = ClassicOrchestrators.shared
            orchestrator = all.open(root: all.root(for: owner), from: owner)
        }
    }
}
#endif
