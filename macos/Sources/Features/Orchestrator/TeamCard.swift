#if os(macOS)
import SwiftUI

/// What a manager's card can do.
struct TeamCardActions {
    var fold: () -> Void = {}
    var show: () -> Void = {}
    var startRename: () -> Void = {}
    /// The new name, or nil to leave it.
    var rename: (String?) -> Void = { _ in }
    var send: (String) -> Void = { _ in }
    var stop: () -> Void = {}
    var add: () -> Void = {}
    /// One place up or down; nil when it can't go there.
    var up: (() -> Void)?
    var down: (() -> Void)?
    var forgetMissing: () -> Void = {}
    /// Nil until teams can be saved.
    var save: (() -> Void)?
    var remove: () -> Void = {}
    var drop: ([UUID]) -> Void = { _ in }
    /// Another team was dropped on this one.
    var dropTeam: (String) -> Void = { _ in }
    /// Nil when none of its tabs is idle.
    var closeIdle: (() -> Void)?
}

/// A manager and its team. The header says it all at a glance: who it is and where, how it
/// stands, how many of its agents are working, waiting and idle, what's waiting on you, and under
/// that its goal. Then its agents and a box to tell it something. Folded, it's the first line alone.
struct TeamCard: View {
    let team: Team
    var folded = false
    var showing = false
    var focused = false
    var renaming = false
    var width = TeamsWidth.wide
    let actions: TeamCardActions
    let member: (TeamMember) -> TeamMemberRow
    @State private var name = ""
    @State private var targeted = false
    @FocusState private var naming: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
            if !folded {
                VStack(alignment: .leading, spacing: 6) {
                    if let says = team.says {
                        Text(verbatim: says).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
                    }
                    VStack(spacing: 0) {
                        ForEach(team.members) { member($0).id(TeamsRow.member($0.id)).transition(.opacity) }
                    }
                    .padding(.horizontal, 6)
                    if team.members.isEmpty { empty.padding(.horizontal, 14) }
                    TeamMessageBox(team: team, send: actions.send, stop: actions.stop).padding(.horizontal, 12).padding(.top, 4)
                }
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .background(shape.fill(targeted ? Tellurion.raised : Tellurion.panel))
        .overlay(shape.strokeBorder(border, lineWidth: 1))
        .clipShape(shape)
        .contentShape(shape)
        .dropDestination(for: TeamDrag.self) { items, _ in
            if let moved = items.compactMap(\.team).first {
                actions.dropTeam(moved)
                return true
            }
            let panes = items.flatMap(\.panes)
            guard !panes.isEmpty else { return false }
            actions.drop(panes)
            return true
        } isTargeted: { over in withAnimation(Motion.quick) { targeted = over } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel([team.name, team.folder, team.state, team.counts.spoken, team.needs].compactMap { $0 }.joined(separator: ", "))
    }

    private var border: Color {
        if targeted || focused { return Tellurion.gold }
        return showing ? Tellurion.lineStrong : Tellurion.line
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Button(action: actions.fold) {
                    Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold))
                        .foregroundColor(Tellurion.muted).frame(width: 16, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(folded ? "Show the team" : "Fold the team")
                .accessibilityLabel(folded ? "Show \(team.name)'s team" : "Fold \(team.name)'s team")
                OrchestratorOrb(busy: team.status.busy, listening: false).frame(width: 20, height: 20).opacity(team.isOpen ? 1 : 0.45)
                if renaming { nameField } else { title }
                Spacer(minLength: 6)
                if let needs = team.needs, width > .narrow {
                    Text(verbatim: needs).font(Tellurion.font(.caption, weight: .medium)).foregroundColor(Tellurion.gold).lineLimit(1)
                        .help("Waiting on you")
                }
                TeamCountsView(counts: team.counts, words: width == .wide)
                if width == .wide || (width == .medium && team.needs == nil) {
                    HStack(spacing: 4) {
                        PixelDot(color: team.isOpen ? team.status.tone.color : Tellurion.dim, size: 5)
                        Text(verbatim: team.state).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
                    }
                    .fixedSize()
                    .help("The manager: \(team.state)")
                }
                Button(action: actions.show) {
                    Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 11))
                        .foregroundColor(showing ? Tellurion.gold : Tellurion.muted).frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open the conversation with \(team.name)")
                .accessibilityLabel("Open the conversation with \(team.name)")
                menu
            }
            if !folded {
                Text(verbatim: team.goal.map { "Goal: " + $0 } ?? "No goal yet")
                    .font(Tellurion.font(.caption)).foregroundColor(team.goal == nil ? Tellurion.dim : Tellurion.text.opacity(0.85)).lineLimit(1)
                    .help(team.goal ?? "Tell the manager what this team is for")
                    .padding(.leading, 52).padding(.trailing, 8).padding(.bottom, 2)
            }
        }
        .padding(.leading, 8).padding(.trailing, 8).padding(.vertical, 7)
    }

    /// The name and the folder on one line; folded, the goal follows where there's room. It's
    /// also the handle the team is dragged by.
    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: team.name).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1).layoutPriority(2)
            if width > .narrow {
                Text(verbatim: team.folder).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1).layoutPriority(1)
                    .help((team.root as NSString).abbreviatingWithTildeInPath)
            }
            if folded, width == .wide, let goal = team.goal {
                Text(verbatim: goal).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1).truncationMode(.tail)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: actions.startRename)
        .onTapGesture(perform: actions.show)
        .draggable(TeamDrag(team: team.root)) { TeamDragLabel(count: 1, name: team.name) }
        .help("Click to open the conversation, double-click to rename, drag to another place in the list")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: "Rename", actions.startRename)
    }

    private var nameField: some View {
        TextField(ManagerName.standard(folder: team.root), text: $name)
            .textFieldStyle(.plain).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.raised))
            .focused($naming)
            .onAppear {
                name = team.name
                DispatchQueue.main.async { naming = true }
            }
            .onSubmit { actions.rename(name) }
            .onExitCommand { actions.rename(nil) }
            .onChange(of: naming) { if !$0, renaming { actions.rename(name) } }
            .accessibilityLabel("The manager's name")
    }

    private var menu: some View {
        Menu {
            Button("Open Conversation", action: actions.show)
            Button("Rename Manager…", action: actions.startRename)
            Button("Add Agent…", action: actions.add)
            if let save = actions.save { Button("Save Team…", action: save).disabled(!team.isOpen) }
            Button("Close Idle Tabs…") { actions.closeIdle?() }.disabled(actions.closeIdle == nil)
            Divider()
            Button("Move Up") { actions.up?() }.disabled(actions.up == nil)
            Button("Move Down") { actions.down?() }.disabled(actions.down == nil)
            Divider()
            if !team.missing.isEmpty { Button("Forget Agents Without a Terminal", action: actions.forgetMissing) }
            Button("Remove Manager…", action: actions.remove)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).foregroundColor(Tellurion.muted)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width: 26, height: 24)
        .help("What to do with this team")
        .accessibilityLabel("Actions for \(team.name)'s team")
    }

    // MARK: The team

    private var empty: some View {
        HStack(spacing: 8) {
            Text("Drag agents here, or").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            Button("Add Agent…", action: actions.add).buttonStyle(TellurionButtonStyle())
        }
        .padding(.vertical, 4)
    }
}

/// Tells a manager something without leaving the list.
private struct TeamMessageBox: View {
    let team: Team
    let send: (String) -> Void
    let stop: () -> Void
    @State private var text = ""

    private var canSend: Bool { !team.status.busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 6) {
            TextField("", text: $text, prompt: Text(verbatim: "Message \(team.name)…").foregroundColor(Tellurion.dim))
                .textFieldStyle(.plain).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                .onSubmit(submit)
                .accessibilityLabel("Message \(team.name)")
            if team.status.running || team.status.busy {
                OrchestratorRoundButton(symbol: "stop.fill", help: "Stop handing out work; the agents finish what they have", accent: Tellurion.gold, action: stop)
            }
            OrchestratorRoundButton(symbol: "arrow.up", help: "Send (Return)", filled: canSend, accent: Tellurion.gold, action: submit).disabled(!canSend)
        }
        .padding(.leading, 10).padding(.trailing, 3).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.raised))
    }

    private func submit() {
        guard canSend else { return }
        send(text)
        text = ""
    }
}

/// Agents in a folder that no manager has, and the ways to give them one.
struct LooseFolderSection: View {
    let folder: LooseFolder
    /// The name of the manager this folder has, if it has one.
    var manager: String?
    var folded = false
    var focused = false
    var fold: () -> Void = {}
    /// Adds them all to that manager's team, or starts a new team with them.
    var gather: () -> Void = {}
    var hide: () -> Void = {}
    let member: (TeamMember) -> TeamMemberRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Button(action: fold) {
                    HStack(spacing: 8) {
                        Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundColor(Tellurion.dim).frame(width: 12)
                        Text(verbatim: folder.name).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(focused ? Tellurion.gold : Tellurion.text).lineLimit(1)
                        Text("\(folder.agents.count)").font(Tellurion.font(.caption)).monospacedDigit().foregroundColor(Tellurion.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(folder.name), \(folder.agents.count) without a team. \(folded ? "Show" : "Fold")")
                Spacer(minLength: 6)
                if !folder.root.isEmpty {
                    Button(manager == nil ? "New Team…" : "Add All", action: gather).buttonStyle(TellurionButtonStyle())
                        .help(manager.map { "Put them in \($0)'s team" } ?? "Give these agents a manager")
                }
                Button("Hide", action: hide).buttonStyle(.plain).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .help("Leave this folder out of the page. Its terminals aren't touched")
            }
            .padding(.horizontal, 8).frame(minHeight: 32)
            if !folded {
                VStack(spacing: 0) { ForEach(folder.agents) { member($0).id(TeamsRow.member($0.id)).transition(.opacity) } }
                    .padding(.leading, 12).transition(.opacity)
            }
        }
    }
}
#endif
