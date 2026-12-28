#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// The Teams page: every manager with its agents, then the agents in no team and the teams you
/// saved, in one column. What's been quiet for a day is folded into an Idle line of its own.
/// A manager's conversation opens beside it, or over it in a narrow window.
struct OrchestratorPage: View {
    let owner: TerminalController
    @StateObject private var state = TeamsPageState()
    @State private var draft: TeamDraft?
    @State private var keys: Any?

    static func isWide(_ width: CGFloat) -> Bool { width >= 820 }

    var body: some View {
        GeometryReader { geometry in
            let wide = Self.isWide(geometry.size.width)
            let side = min(460, max(340, geometry.size.width * 0.4))
            HStack(spacing: 0) {
                if wide || state.showing == nil {
                    TeamsColumn(state: state, width: TeamsWidth(geometry.size.width - (wide && state.showing != nil ? side : 0)), newTeam: { draft = $0 })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
                if let root = state.showing {
                    if wide { Rectangle().fill(Tellurion.line).frame(width: 1) }
                    TeamConversation(root: root, tab: owner, all: state.all, back: wide ? nil : { state.show(nil) }, close: { state.show(nil) })
                        .frame(width: wide ? side : nil)
                        .frame(maxWidth: wide ? nil : .infinity)
                        .id(root)
                        .transition(Motion.isReduced ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .clipped()
        }
        .onAppear {
            state.tab = owner
            state.chooseTeam = { [weak state] panes in
                guard let state else { return }
                TeamMovePopUp.show(panes, state: state) { draft = $0 }
            }
            state.refresh()
            watchKeys()
        }
        .onDisappear {
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
            SidebarPages.shared.leavesEscape(over: owner)
        }
        // A page nobody can see reads nothing, whatever happens; it reads once when it's seen again.
        .onReceive(VerticalTabsTicker.shared.publisher) { if seen { state.refresh() } }
        .onReceive(state.all.pulses) { if seen { state.refresh() } }
        .onReceive(SavedTeams.source?.changes ?? Empty().eraseToAnyPublisher()) { if seen { state.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsAgents.didChange)) { _ in if seen { state.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            if note.object as? NSWindow === owner.window, seen { state.refresh() }
        }
        .sheet(item: $draft) { draft in NewTeamSheet(state: state, draft: draft) { self.draft = nil } }
    }

    private var seen: Bool { TestHooks.drawsHidden || owner.window?.occlusionState.contains(.visible) == true }

    /// The page's keys, while no field has the cursor: the window itself has the keyboard then.
    /// Esc reaches it through the page's host, which closes the page when there's nothing to undo.
    private func watchKeys() {
        SidebarPages.shared.takesEscape(over: owner) { [weak state] in state?.key(.escape) ?? false }
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak owner, weak state] event in
            guard let state, let key = TeamsKey(event), key != .escape, let window = owner?.window, event.window === window, window.isKeyWindow,
                  window.firstResponder === window, window.attachedSheet == nil, SidebarPages.shared.isShown(over: window) else { return event }
            return state.key(key) ? nil : event
        }
    }
}

/// The page's one scrolling column.
struct TeamsColumn: View {
    @ObservedObject var state: TeamsPageState
    let width: TeamsWidth
    let newTeam: (TeamDraft) -> Void
    @State private var overUnassigned = false

    var body: some View {
        VStack(spacing: 0) {
            if state.teams.isEmpty, state.search.isEmpty { welcome } else { bar }
            ScrollViewReader { scroll in
                ScrollView {
                    // Lazy: a team scrolled out of sight isn't built, so it draws nothing and keeps no clock.
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if !state.missing.isEmpty, state.search.isEmpty { forgetting }
                        ForEach(state.shownTeams) { team in card(team).id(TeamsRow.team(team.root)).transition(.opacity) }
                        idleTeams
                        unassigned
                        savedTeams
                        if nothingFound { quiet("Nothing matches “\(state.search)”.").padding(.top, 20) }
                    }
                    .padding(16)
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
                }
                .onHover { state.pointerInside = $0 }
                .onChange(of: state.cursor) { row in
                    guard let row else { return }
                    withAnimation(TeamsPageState.moving(Motion.quick)) { scroll.scrollTo(row) }
                }
            }
            if let notice = state.notice { noticeBar(notice) }
            if !state.selection.isEmpty {
                TeamSelectionBar(count: state.selection.picked.count, anyInTeam: state.selection.picked.contains { state.team(of: $0) != nil },
                                 actions: picked, clear: { state.selection.clear() })
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: state.selection.isEmpty)
    }

    private var nothingFound: Bool {
        !state.search.isEmpty && state.shownTeams.isEmpty && state.shownFolders.isEmpty && state.idleTeams.isEmpty && state.idleFolders.isEmpty
    }

    private func quiet(_ text: String) -> some View {
        Text(verbatim: text).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).frame(maxWidth: .infinity)
    }

    // MARK: The top

    private var bar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundColor(Tellurion.dim)
                TextField("", text: $state.search, prompt: Text("Search teams and agents").foregroundColor(Tellurion.dim)).textFieldStyle(.plain).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                    .onExitCommand { state.search = "" }
                    .accessibilityLabel("Search teams and agents")
            }
            .padding(.horizontal, 10).frame(height: 30).frame(maxWidth: 320)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.panel))
            Spacer(minLength: 0)
            Button("New Team…") { newTeam(TeamDraft()) }.buttonStyle(TellurionButtonStyle(prominent: true))
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 2)
        .frame(maxWidth: 820)
    }

    private var welcome: some View {
        let waiting = state.folders.reduce(0) { $0 + $1.agents.count }
        return TeamsWelcome(waiting: waiting) { newTeam(TeamDraft()) }
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: text).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("OK") { state.notice = nil }.buttonStyle(TellurionButtonStyle())
        }
        .padding(.horizontal, 14).padding(.vertical, 8).background(Tellurion.panel)
    }

    // MARK: The list

    /// Agents without a terminal go by themselves after a week; this is the way to have it sooner.
    private var forgetting: some View {
        let count = state.missing.count
        return HStack(spacing: 8) {
            Text(verbatim: count == 1 ? "1 agent has no terminal. It's forgotten a week after its terminal went."
                 : "\(count) agents have no terminal. Each is forgotten a week after its terminal went.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Forget all") { state.forgetAllMissing() }.buttonStyle(TellurionButtonStyle())
                .help("Take them off their teams now. No terminal is closed: theirs are gone already")
        }
        .padding(.horizontal, 8)
    }

    /// The teams nothing was said or done in for a day, behind one line.
    @ViewBuilder
    private var idleTeams: some View {
        let teams = state.idleTeams
        if !teams.isEmpty {
            let open = state.isOpen(.idleTeams), members = teams.flatMap(\.members)
            TeamsIdleLine(title: "Idle teams", count: teams.count, detail: "Nothing said or done for a day", open: open, focused: state.cursor == .idleTeams,
                          toggle: { state.open(.idleTeams, !open) },
                          closeIdle: TeamsTidy.closable(members).isEmpty ? nil : { state.closeIdle(members, in: "the idle teams") })
                .id(TeamsRow.idleTeams)
            if open { ForEach(teams) { team in card(team).id(TeamsRow.team(team.root)).transition(.opacity) } }
        }
    }

    private func card(_ team: Team) -> some View {
        let root = team.root, folded = state.shownFolded.contains(root)
        // Its manager's last run is read back when the team is open in front of you, and not before.
        let wake = { state.all.orchestrator(root: root)?.wake(later: true) }
        return TeamCard(team: team, folded: folded, showing: state.showing == root, focused: state.cursor == .team(root),
                        renaming: state.renaming == root, width: width, actions: actions(team)) { row($0, in: team) }
            .onAppear { if !folded { wake() } }
            .onChange(of: folded) { closed in if !closed { wake() } }
    }

    private func actions(_ team: Team) -> TeamCardActions {
        let root = team.root
        var actions = TeamCardActions()
        actions.fold = { state.toggleFold(root) }
        actions.show = { state.show(state.showing == root ? nil : root) }
        actions.startRename = { state.renaming = root }
        actions.rename = { name in if let name { state.rename(root, to: name) } else { state.renaming = nil } }
        actions.send = { state.send($0, to: root) }
        actions.stop = { state.all.orchestrator(root: root)?.mind.stop() }
        actions.add = { TeamAddMenu.popUp(root: root, state: state) }
        if state.canShift(root, by: -1) { actions.up = { state.shift(root, by: -1) } }
        if state.canShift(root, by: 1) { actions.down = { state.shift(root, by: 1) } }
        actions.forgetMissing = { state.remove(team.missing.map(\.id)) }
        if let source = SavedTeams.source {
            actions.save = {
                TeamQuestion.text("Save \(team.name)'s team", "What to call it. Opening it later starts the same agents again.", current: team.folder, button: "Save") { name in
                    SavedTeamsSection.save(root: root, name: name, in: source) {
                        state.notice = $0
                        state.refresh()
                    }
                }
            }
        }
        actions.remove = { OrchestratorRemoval.ask(root: root, wired: team.present.count) }
        actions.drop = { state.move($0, to: root) }
        actions.dropTeam = { state.drop(team: $0, on: root) }
        if !TeamsTidy.closable(team.members).isEmpty { actions.closeIdle = { state.closeIdle(team.members, in: "\(team.name)'s team") } }
        return actions
    }

    private func row(_ member: TeamMember, in team: Team?) -> TeamMemberRow {
        let acting = state.acting(on: member.id)
        var actions = memberActions(acting, except: team?.root)
        actions.inTeam = team != nil
        actions.goTo = { state.goTo(member.id) }
        actions.otherRole = { askRole(member.role, for: acting) }
        actions.click = { state.click(member.id, modifiers: $0) }
        if let team {
            if state.canShift(member: member.id, by: -1) { actions.up = { state.shift(member: member.id, by: -1) } }
            if state.canShift(member: member.id, by: 1) { actions.down = { state.shift(member: member.id, by: 1) } }
            actions.drop = { items in
                if let moved = items.compactMap(\.team).first {
                    state.drop(team: moved, on: team.root)
                    return true
                }
                let panes = items.flatMap(\.panes)
                guard !panes.isEmpty else { return false }
                state.drop(panes, on: member.id, in: team.root)
                return true
            }
        }
        return TeamMemberRow(member: member, width: width, picked: state.selection.picked.contains(member.id), focused: state.cursor == .member(member.id), actions: actions)
    }

    private var picked: TeamMemberActions {
        let ids = state.order.filter(state.selection.picked.contains)
        var actions = memberActions(ids, except: nil)
        actions.otherRole = { askRole(nil, for: ids) }
        return actions
    }

    private func memberActions(_ ids: [UUID], except root: String?) -> TeamMemberActions {
        var actions = TeamMemberActions()
        actions.count = ids.count
        actions.teams = state.teams.filter { $0.root != root || ids.count > 1 }.map { ($0.root, $0.name) }
        actions.move = { state.move(ids, to: $0) }
        actions.newTeam = { newTeam(TeamDraft(agents: Set(ids.filter { state.member($0)?.isMissing == false }))) }
        actions.role = { state.setRole($0, for: ids) }
        actions.remove = { state.remove(ids) }
        actions.drag = { TeamDrag(panes: ids.filter { state.member($0)?.isMissing == false }) }
        return actions
    }

    private func askRole(_ current: String?, for ids: [UUID]) {
        OrchestratorRoleMenu.ask(current: current) { state.setRole($0, for: ids) }
    }

    /// The agents in no team. Dropping one here takes it out of its team.
    @ViewBuilder
    private var unassigned: some View {
        let folders = state.shownFolders, hidden = state.hiddenFolders, idle = state.idleFolders
        if !folders.isEmpty || !hidden.isEmpty || !idle.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    heading("Unassigned")
                    Spacer()
                    if !hidden.isEmpty {
                        Menu(hidden.count == 1 ? "1 folder hidden" : "\(hidden.count) folders hidden") {
                            ForEach(hidden) { folder in Button { state.hide(folder.root, false) } label: { Text(verbatim: "Show \(folder.name)") } }
                        }
                        .menuStyle(.borderlessButton).fixedSize().font(Tellurion.font(.caption))
                    }
                }
                ForEach(folders) { folder in
                    let manager = state.team(folder.root)
                    LooseFolderSection(folder: folder, manager: manager?.name, folded: state.shownFolded.contains(folder.root), focused: state.cursor == .folder(folder.root),
                                       fold: { state.toggleFold(folder.root) },
                                       gather: {
                                           if manager != nil { state.move(folder.agents.map(\.id), to: folder.root) } else { newTeam(TeamDraft(root: folder.root)) }
                                       },
                                       hide: { state.hide(folder.root, true) },
                                       member: { row($0, in: nil) })
                        .id(TeamsRow.folder(folder.root))
                        .transition(.opacity)
                }
                if !idle.isEmpty { idleSessions(idle) }
            }
            .padding(.top, 8)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(overUnassigned ? Tellurion.raised : .clear))
            .contentShape(Rectangle())
            .dropDestination(for: TeamDrag.self) { items, _ in
                let panes = items.flatMap(\.panes).filter { state.team(of: $0) != nil }
                guard !panes.isEmpty else { return false }
                state.remove(panes)
                return true
            } isTargeted: { over in withAnimation(Motion.quick) { overUnassigned = over } }
        }
    }

    /// The sessions in no team that did nothing for a day, behind one line, by folder under it.
    @ViewBuilder
    private func idleSessions(_ idle: [LooseFolder]) -> some View {
        let open = state.isOpen(.idleSessions), agents = idle.flatMap(\.agents)
        TeamsIdleLine(title: "Idle", count: agents.count, detail: "No activity for a day", open: open, focused: state.cursor == .idleSessions,
                      toggle: { state.open(.idleSessions, !open) },
                      closeIdle: TeamsTidy.closable(agents).isEmpty ? nil : { state.closeIdle(agents, in: "Unassigned") })
            .id(TeamsRow.idleSessions)
        if open {
            ForEach(idle) { folder in
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: folder.name).font(Tellurion.font(.micro, weight: .semibold)).foregroundColor(Tellurion.dim).padding(.leading, 28).padding(.top, 4)
                    ForEach(folder.agents) { row($0, in: nil).id(TeamsRow.member($0.id)) }
                }
                .padding(.leading, 12)
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var savedTeams: some View {
        if let source = SavedTeams.source, !state.saved.isEmpty, state.search.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                heading("Saved teams")
                SavedTeamsSection(rows: state.saved, ready: state.canOpenSaved, source: source, tab: state.tab) { problem in
                    state.notice = problem
                    state.refresh()
                }
            }
            .padding(.top, 8)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted).padding(.horizontal, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The page before there's any team.
struct TeamsWelcome: View {
    /// Open agents a team could start with.
    let waiting: Int
    let newTeam: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            OrchestratorOrb(busy: false, listening: false).frame(width: 34, height: 34)
            Text("No teams yet").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            Text("A manager splits up your request, hands it to its agents and reports back.")
                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360)
            Button("New Team…", action: newTeam).buttonStyle(TellurionButtonStyle(prominent: true)).padding(.top, 2)
            if waiting > 0 {
                Text(waiting == 1 ? "1 open agent can join" : "\(waiting) open agents can join").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            }
        }
        .padding(.top, 40).padding(.bottom, 12).padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }
}

/// A manager's conversation beside the list, or the way to open one that was only saved.
private struct TeamConversation: View {
    let root: String
    weak var tab: TerminalController?
    @ObservedObject var all: ClassicOrchestrators
    /// Back to the list, in a window too narrow for both.
    let back: (() -> Void)?
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let back {
                    Button(action: back) { Label("Teams", systemImage: "chevron.left").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted) }
                        .buttonStyle(.plain).help("Back to your teams (Esc)")
                }
                Text(verbatim: all.orchestrator(root: root)?.displayName ?? all.record(root: root)?.name ?? ManagerName.standard(folder: root))
                    .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                Spacer(minLength: 4)
                if back == nil {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.muted).frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Close the conversation (Esc)").accessibilityLabel("Close the conversation")
                }
            }
            .padding(.horizontal, 14).frame(height: 38)
            if let orchestrator = all.orchestrator(root: root) {
                ClassicOrchestratorView(orchestrator: orchestrator, brain: orchestrator.brain, embedded: true).id(orchestrator.id)
            } else {
                TeamNotOpen(root: root, saved: all.has(root: root)) { all.make(root: root, from: tab, adopting: true) }
            }
        }
        .background(Tellurion.ink)
    }
}

/// Starting an agent in a team, or adding a tab that's open already, plain terminals included.
enum TeamAddMenu {
    static func popUp(root: String, state: TeamsPageState) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let orchestrator = { state.all.open(root: root, from: state.tab, adopting: false) }
        let start = { (agent: AgentCLI?) in
            let team = orchestrator()
            _ = team.spawnWired(agent, role: nil, task: nil, folder: nil, for: team.id)
            state.refresh()
        }
        guard let team = state.all.orchestrator(root: root) else {
            menu.addItem(ClosureMenuItem("Open This Team First", image: nil) { _ = orchestrator(); state.refresh() })
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        menu.addItem(heading("Start in a new tab"))
        for agent in team.mind.installed { menu.addItem(ClosureMenuItem(agent.kind.displayName, image: nil) { start(agent) }) }
        menu.addItem(ClosureMenuItem("Terminal", image: nil) { start(nil) })
        for group in state.all.wireChoices(for: team) {
            menu.addItem(.separator())
            menu.addItem(heading("Open in \(group.name)"))
            for choice in group.choices {
                menu.addItem(ClosureMenuItem(choice.detail.map { "\(choice.label) · \($0)" } ?? choice.label, image: nil) {
                    state.all.move([choice.id], to: root)
                    state.refresh()
                })
            }
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// A menu's section title: a disabled item (section headers need a newer macOS).
    private static func heading(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}

/// Where the picked agents go, asked from the keyboard (M): what Move To offers, as a menu the
/// arrow keys and Return work in.
enum TeamMovePopUp {
    static func show(_ panes: [UUID], state: TeamsPageState, newTeam: @escaping (TeamDraft) -> Void) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let open = panes.filter { state.member($0)?.isMissing == false }
        for team in state.teams where !open.allSatisfy({ state.team(of: $0)?.root == team.root }) {
            menu.addItem(ClosureMenuItem(team.name, image: nil) { state.move(open, to: team.root) })
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let inTeams = panes.filter { state.team(of: $0) != nil }
        if !inTeams.isEmpty { menu.addItem(ClosureMenuItem("Unassigned", image: nil) { state.remove(inTeams) }) }
        menu.addItem(ClosureMenuItem("New Team…", image: nil) { newTeam(TeamDraft(agents: Set(open))) })
        let view = state.tab?.window?.contentView
        menu.popUp(positioning: menu.items.first, at: view.map { NSPoint(x: $0.bounds.midX - 90, y: $0.bounds.midY) } ?? NSEvent.mouseLocation, in: view)
    }
}

/// A folder whose team isn't open: what a manager would do and the way to have one, or for a
/// saved one, the ways to open it again or remove it.
struct TeamNotOpen: View {
    let root: String
    let saved: Bool
    let setUp: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(verbatim: saved ? "The team in \(ProjectPath.title(root)) isn't open" : "No team in \(ProjectPath.title(root))")
                .font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
            Text(saved ? "Its goal, roles and settings are kept from before. Opening it starts nothing."
                 : "A manager splits up your request, hands it to its agents and reports back. Making one takes on the agents already in this folder.")
                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
            HStack(spacing: 8) {
                Button(saved ? "Open Team" : "New Team", action: setUp).buttonStyle(TellurionButtonStyle(prominent: true))
                if saved {
                    Button("Remove…") { OrchestratorRemoval.ask(root: root, wired: 0) }.buttonStyle(TellurionButtonStyle())
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A folder's team in a window of its own, or the way to make one.
struct OrchestratorWindowView: View {
    let root: String
    weak var tab: TerminalController?
    @ObservedObject private var all = ClassicOrchestrators.shared

    var body: some View {
        if let orchestrator = all.orchestrator(root: root) {
            ClassicOrchestratorView(orchestrator: orchestrator, brain: orchestrator.brain).id(orchestrator.id)
        } else {
            TeamNotOpen(root: root, saved: all.has(root: root)) { all.make(root: root, from: tab, adopting: true) }
        }
    }
}

/// Asks before a folder's manager is removed.
enum OrchestratorRemoval {
    /// What the question says will happen to the terminals.
    static func explanation(wired: Int) -> String {
        let agents = wired == 0 ? "No terminal is closed."
            : wired == 1 ? "Its agent keeps running in its tab." : "Its \(wired) agents keep running in their tabs."
        return agents + " The manager stops, and its name, goal, roles and settings for this folder are forgotten."
    }

    static func ask(root: String, wired: Int) {
        let all = ClassicOrchestrators.shared
        let name = all.orchestrator(root: root)?.displayName ?? all.record(root: root)?.name ?? ManagerName.standard(folder: root)
        TeamQuestion.ask("Remove \(name)?", explanation(wired: wired), button: "Remove") { all.remove(root: root) }
    }
}
#endif
