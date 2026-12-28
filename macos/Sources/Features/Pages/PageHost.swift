#if os(macOS)
import SwiftUI

/// The page that's showing, laid over the terminal's side of the window: a slim bar that says
/// where you are, which part of the page you're in and how to get back, then the tool itself.
struct PageHost: View {
    let page: SidebarPage
    /// The window of tabs, or the board, it is shown over.
    let owner: BaseTerminalController
    /// The key monitor that closes the page on Esc, while the page shows.
    @State private var escape: Any?
    /// Room to leave at the bar's left for the window's own buttons, when the page reaches that corner.
    var barInset: CGFloat = 0
    @ObservedObject private var pages = SidebarPages.shared
    @ObservedObject private var settings = TellurionSettings.shared

    var body: some View {
        let section = pages.section(of: page)
        VStack(spacing: 0) {
            bar(section: section)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            GeometryReader { geometry in
                let floor = page.floor(section)
                if geometry.size.width >= floor.width && geometry.size.height >= floor.height {
                    content(section).frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    // A window smaller than the tool needs: it keeps its shape and scrolls.
                    ScrollView([.horizontal, .vertical]) {
                        content(section).frame(width: max(geometry.size.width, floor.width),
                                               height: max(geometry.size.height, floor.height))
                    }
                }
            }
        }
        .tellurionWindow()
        // Keys go to the page, not to the terminal under it; back to the terminal after.
        .onAppear {
            if owner.window?.isKeyWindow == true { owner.window?.makeFirstResponder(nil) }
            watchEscape()
        }
        .onDisappear {
            if let escape { NSEvent.removeMonitor(escape) }
            escape = nil
            // Only when nothing took the keyboard meanwhile: picking a note in a board's list
            // closes the page and puts the cursor in the note, and the typing stays there.
            // Looked at a turn later: a field of the page that had the cursor is still in the
            // window now and gone by then, and a note that was picked has the cursor by then.
            DispatchQueue.main.async { [weak owner] in
                guard let owner, let window = owner.window, window.isKeyWindow, Self.keyboardIsFree(in: window),
                      !SidebarPages.shared.isShown(over: window), let surface = owner.focusedSurface else { return }
                Ghostty.moveFocus(to: surface)
            }
        }
        .onExitCommand { pages.escapePressed(over: owner) }
    }

    /// Esc closes the page when none of its fields has the cursor: the window itself has the
    /// keyboard then, and `onExitCommand` isn't asked. A field or a menu keeps its own Esc.
    private func watchEscape() {
        guard escape == nil else { return }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak owner] event in
            guard event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
                  let window = owner?.window, event.window === window, window.isKeyWindow,
                  window.firstResponder === window, SidebarPages.shared.isShown(over: window) else { return event }
            if let owner { SidebarPages.shared.escapePressed(over: owner) }
            return nil
        }
    }

    /// Whether nothing in the window has the keyboard: what a page leaves behind when it
    /// closes, unless something was picked in the meantime.
    static func keyboardIsFree(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return true }
        if responder === window { return true }
        // A control of the page itself, on its way out with the page.
        return (responder as? NSView).map { $0.window !== window } ?? false
    }

    private func bar(section: String?) -> some View {
        HStack(spacing: 8) {
            Button { pages.close() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 9, weight: .semibold))
                    Text(owner is BoardController ? "Board" : "Terminal")
                }
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(owner is BoardController ? "Back to the board (Esc)" : "Back to the terminal (Esc)")
            Text(owner is BoardController && page == .orchestrator ? "Orchestrator" : page.title)
                .font(Tellurion.font(.label, weight: .semibold))
                .foregroundColor(Tellurion.text)
            let sections = SidebarPages.sections(of: page)
            if sections.count > 1 {
                HStack(spacing: 2) {
                    ForEach(sections) { item in
                        // On a board the Orchestrator page's first part is that board's orchestrators.
                        let onBoard = owner is BoardController && page == .orchestrator && item.id == "map"
                        PageSectionButton(title: onBoard ? "This board" : item.title, selected: item.id == section) {
                            pages.choose(item.id, of: page)
                        }
                    }
                }
                .padding(.leading, 10)
            }
            Spacer(minLength: 8)
            // A board's orchestrators are cards on it: there is no window of them to open.
            if !(owner is BoardController && page == .orchestrator && section != "all") {
                Button { openInWindow(section) } label: {
                    Image(systemName: "macwindow.on.rectangle").font(.system(size: 11))
                        .foregroundColor(Tellurion.muted)
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open this in a window of its own")
            }
        }
        .padding(.leading, 14 + barInset).padding(.trailing, 14)
        .frame(height: 34)
    }

    @ViewBuilder
    private func content(_ section: String?) -> some View {
        let folder = owner.focusedSurface?.pwd
        switch (page, section) {
        case (.orchestrator, "all"): MissionControl.page
        case (.orchestrator, _):
            if let tabs = owner as? TerminalController {
                OrchestratorPage(owner: tabs)
            } else if let board = owner as? BoardController {
                BoardOrchestratorsPage(controller: board, model: board.model)
            }
        case (.agents, "scheduled"): ScheduledWindow.page(folder: folder)
        case (.agents, "night"): NightShiftWindow.page(folder: folder)
        case (.agents, "races"): AgentRaceScoreboardView { AgentRaces.showSetup(from: owner) }
        case (.agents, _): StandingAgentsWindow.page(folder: folder)
        case (.inbox, "changes"): ReviewInbox.page
        case (.inbox, _): IssueInboxWindow.page
        case (.artex, _): ArtexPentestWindow.page
        case (.localModels, _): LocalModelsWindow.page
        case (.modelLab, _): ModelLabWindow.page(folder: folder)
        case (.experiments, _): ExperimentWindow.page(folder: folder)
        case (.proofs, _): ProofsWindow.page
        case (.dreams, _): DreamWindow.page(folder: folder)
        case (.studio, _): StudioWindow.page()
        case (.history, "activity"): ActivityDashboard.page
        case (.history, "sessions"): SessionSearch.page(folder: folder)
        case (.history, _): JournalWindow.page
        case (.chat, _): AgentChatPage()
        }
    }

    /// The same tool in a window of its own, for a second display or to keep beside the terminal.
    private func openInWindow(_ section: String?) {
        let folder = owner.focusedSurface?.pwd
        let page = page
        pages.close()
        DispatchQueue.main.async {
            switch (page, section) {
            case (.orchestrator, "all"): MissionControl.show()
            case (.orchestrator, _):
                ClassicOrchestrators.show(from: owner)
            case (.agents, "scheduled"): ScheduledWindow.show(folder: folder)
            case (.agents, "night"): NightShiftWindow.show(folder: folder)
            case (.agents, "races"): AgentRaceScores.showScoreboard()
            case (.agents, _): StandingAgentsWindow.show(folder: folder)
            case (.inbox, "changes"): ReviewInbox.show()
            case (.inbox, _): IssueInboxWindow.show()
            case (.artex, _): ArtexPentestWindow.show()
            case (.localModels, _): LocalModelsWindow.show()
            case (.modelLab, _): ModelLabWindow.show(folder: folder)
            case (.experiments, _): ExperimentWindow.show(folder: folder)
            case (.proofs, _): ProofsWindow.show()
            case (.dreams, _): DreamWindow.show(folder: folder)
            case (.studio, _): StudioWindow.show()
            case (.history, "activity"): ActivityDashboard.show()
            case (.history, "sessions"): SessionSearch.show(folder: folder)
            case (.history, _): JournalWindow.show()
            case (.chat, _): StandingAgentsWindow.show(folder: folder, agent: AgentChats.shared.showing)
            }
        }
    }
}

/// One of a page's parts, in its bar.
private struct PageSectionButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Tellurion.font(.label, weight: selected ? .semibold : .medium))
                .foregroundColor(selected || hovering ? Tellurion.text : Tellurion.muted)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                    .fill(selected ? Tellurion.text.opacity(0.1) : hovering ? Tellurion.text.opacity(0.05) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
