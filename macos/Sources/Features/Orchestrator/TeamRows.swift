#if os(macOS)
import AppKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Agents being dragged to another team or another place in their own, or a whole team being
/// dragged to another place in the list. A type of its own, so that letting go over a terminal
/// by mistake types nothing into it.
struct TeamDrag: Codable, Transferable {
    var panes: [UUID] = []
    /// The team being dragged, by its folder.
    var team: String?

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .tellurionTeamMembers)
    }
}

extension UTType {
    static let tellurionTeamMembers = UTType(exportedAs: "com.steventsvik.tellurion.teamMembers")
}

/// How much a row says: in a narrow list the agent's kind goes first, then its role.
enum TeamsWidth: Int, Comparable {
    case narrow, medium, wide

    init(_ width: CGFloat) { self = width < 430 ? .narrow : width < 560 ? .medium : .wide }

    static func < (a: TeamsWidth, b: TeamsWidth) -> Bool { a.rawValue < b.rawValue }
}

/// What can be done with an agent, for its menu and its row's context menu.
struct TeamMemberActions {
    /// The teams it could go to, by folder.
    var teams: [(root: String, name: String)] = []
    var inTeam = true
    /// How many the menu acts on: the picked ones, when this is one of them.
    var count = 1
    var goTo: () -> Void = {}
    var move: (String) -> Void = { _ in }
    var newTeam: () -> Void = {}
    var role: (String?) -> Void = { _ in }
    var otherRole: () -> Void = {}
    var remove: () -> Void = {}
    var click: (NSEvent.ModifierFlags) -> Void = { _ in }
    var drag: () -> TeamDrag = { TeamDrag(panes: []) }
    /// One place up or down in its team; nil when it can't go there.
    var up: (() -> Void)?
    var down: (() -> Void)?
    /// What was dropped on this row, in a team: false when it's nothing for it.
    var drop: (([TeamDrag]) -> Bool)?
}

/// Lets agents be dropped on a row, to put them where it is.
private struct TeamRowDrop: ViewModifier {
    let drop: (([TeamDrag]) -> Bool)?
    @State private var over = false

    func body(content: Content) -> some View {
        if let drop {
            content
                .overlay(alignment: .top) { Rectangle().fill(over ? Tellurion.gold : .clear).frame(height: 2).padding(.horizontal, 6) }
                .dropDestination(for: TeamDrag.self) { items, _ in drop(items) } isTargeted: { over = $0 }
        } else {
            content
        }
    }
}

/// How long it's been at it. It keeps its own time, so the seconds redraw this and not the page.
struct TeamElapsed: View {
    let since: Date
    @State private var now = Date()

    var body: some View {
        Text(TeamMember.elapsed(max(now, since).timeIntervalSince(since))).font(Tellurion.font(.micro)).monospacedDigit().foregroundColor(Tellurion.dim).fixedSize()
            .onReceive(VerticalTabsTicker.shared.publisher) { if Int(now.timeIntervalSince(since)) != Int(-since.timeIntervalSinceNow) { now = Date() } }
    }
}

/// An agent on one line: who it is, its role, where it works and what it's at. Its menu has a
/// place of its own at the end, always shown.
struct TeamMemberRow: View {
    let member: TeamMember
    var width = TeamsWidth.wide
    var picked = false
    var focused = false
    let actions: TeamMemberActions
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            if member.isMissing { content } else { content.draggable(actions.drag()) { TeamDragLabel(count: actions.drag().panes.count, name: member.name) } }
            if let loose = member.loose, let root = loose.root, let manager = loose.manager {
                Button { actions.move(root) } label: { Text(verbatim: width == .narrow ? "Add" : "Add to \(OrchestratorTeams.clip(manager, 18))") }
                    .buttonStyle(TellurionButtonStyle())
                    .help("Put \(member.name) on \(manager)'s team")
            }
            if member.isMissing {
                Button("Forget", action: actions.remove).buttonStyle(.plain)
                    .font(Tellurion.font(.caption, weight: .medium)).foregroundColor(Tellurion.muted)
                    .help("Take \(member.name) off the team. Its terminal is gone already")
            }
            menu
        }
        .padding(.trailing, 6)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
            .fill(picked ? Tellurion.gold.opacity(0.13) : hovering ? Tellurion.text.opacity(0.05) : .clear))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
            .strokeBorder(focused ? Tellurion.gold.opacity(0.6) : .clear, lineWidth: 1))
        .onHover { inside in withAnimation(Motion.quick) { hovering = inside } }
        .contextMenu { TeamMemberMenu(member: member, actions: actions) }
        .modifier(TeamRowDrop(drop: actions.drop))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var content: some View {
        HStack(spacing: 8) {
            AgentSprite(kind: member.kind, pixel: 1.5).frame(width: 20, height: 16).opacity(member.isMissing ? 0.35 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: member.name).font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(member.isMissing ? Tellurion.muted : Tellurion.text).lineLimit(1)
                if let note {
                    Text(verbatim: note).font(Tellurion.font(.micro)).foregroundColor(Tellurion.muted).lineLimit(1)
                }
            }
            .padding(.vertical, note == nil ? 0 : 5).layoutPriority(2)
            if width > .narrow, let role = member.role {
                Text(verbatim: role).font(Tellurion.font(.caption)).foregroundColor(Tellurion.text.opacity(0.85)).lineLimit(1).layoutPriority(1)
            }
            if width == .wide, let kind = member.kindName {
                Text(verbatim: kind).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1)
            }
            if let worktree = member.worktree {
                Label { Text(verbatim: worktree) } icon: { Image(systemName: "arrow.triangle.branch").font(.system(size: 8.5, weight: .semibold)) }
                    .font(Tellurion.font(.micro)).foregroundColor(Tellurion.muted).lineLimit(1)
                    .help("Works in \(worktree)")
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                if !member.isMissing { TaskStateMark(badge: member.activity?.badge ?? .none, palette: .fallback) }
                // A narrow row with an Add button has room for the mark alone.
                if width > .narrow || member.loose?.root == nil {
                    Text(verbatim: member.line).font(Tellurion.font(.caption))
                        .foregroundColor(member.needsYou ? Tellurion.gold : Tellurion.muted).lineLimit(1)
                }
                if width == .wide, let since = member.since {
                    TeamElapsed(since: since)
                } else if width == .wide, let quiet = member.quietSince, TeamsTidy.isIdle(member, now: Date()) {
                    Text(verbatim: "idle " + TeamsTidy.ago(quiet, now: Date())).font(Tellurion.font(.micro)).monospacedDigit().foregroundColor(Tellurion.dim).fixedSize()
                }
            }
        }
        .padding(.leading, member.isNested ? 32 : 8)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            // Only a mouse event may be asked how many clicks it was.
            let event = NSApp.currentEvent.flatMap { [.leftMouseDown, .leftMouseUp].contains($0.type) ? $0 : nil }
            if (event?.clickCount ?? 1) >= 2, !member.isMissing { return actions.goTo() }
            // Takes the cursor out of any field, so the page's own keys work on what was picked.
            event?.window?.makeFirstResponder(nil)
            actions.click(event?.modifierFlags ?? [])
        }
        .help(member.isMissing ? "Its terminal didn't come back" : [member.task, "Double-click to go to \(member.name)'s terminal"].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { actions.click([]) }
        .accessibilityAction(named: "Go to terminal", actions.goTo)
    }

    /// The second line: why it's here, when that isn't plain, or else what it's for.
    private var note: String? {
        if member.isMissing { return TeamsTidy.forgetting(since: member.missingSince, now: Date()) }
        return member.loose?.why ?? member.starter.map { "Started by \($0.name)" } ?? member.task
    }

    private var menu: some View {
        Menu {
            TeamMemberMenu(member: member, actions: actions)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold))
                .foregroundColor(hovering ? Tellurion.text : Tellurion.muted)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width: 26, height: 24)
        .help("What to do with \(member.name)")
        .accessibilityLabel("Actions for \(member.name)")
    }
}

/// The same actions wherever they're asked for.
struct TeamMemberMenu: View {
    let member: TeamMember
    let actions: TeamMemberActions

    var body: some View {
        if member.isMissing {
            Button("Forget", action: actions.remove)
        } else {
            if actions.count > 1 { Text("\(actions.count) agents picked") }
            Button("Go to Terminal", action: actions.goTo).disabled(actions.count > 1)
            TeamMoveMenu(title: actions.inTeam ? "Move To" : "Add To", actions: actions)
            if actions.inTeam {
                TeamRoleMenu(current: actions.count == 1 ? member.role : nil, actions: actions)
                Divider()
                Button("Move Up") { actions.up?() }.disabled(actions.up == nil)
                Button("Move Down") { actions.down?() }.disabled(actions.down == nil)
                Divider()
                Button("Remove From Team", action: actions.remove)
            }
        }
    }
}

struct TeamMoveMenu: View {
    let title: String
    let actions: TeamMemberActions

    var body: some View {
        Menu(title) {
            ForEach(actions.teams, id: \.root) { team in
                Button { actions.move(team.root) } label: { Text(verbatim: team.name) }
            }
            if !actions.teams.isEmpty { Divider() }
            Button("New Team…", action: actions.newTeam)
        }
    }
}

struct TeamRoleMenu: View {
    let current: String?
    let actions: TeamMemberActions

    var body: some View {
        Menu("Role") {
            ForEach(OrchestratorTeams.roles, id: \.self) { role in
                Button { actions.role(role) } label: {
                    if current == role { Label(role, systemImage: "checkmark") } else { Text(role) }
                }
            }
            Button("Other…", action: actions.otherRole)
            Divider()
            Button("No Role") { actions.role(nil) }
        }
    }
}

/// How many of a team are working, waiting for you and idle: in words where there's room, as
/// dots with numbers where there isn't.
struct TeamCountsView: View {
    let counts: TeamCounts
    var words = true

    var body: some View {
        HStack(spacing: words ? 8 : 6) {
            if counts.total == 0 {
                Text("No agents").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            } else {
                part(counts.working, "working", Tellurion.core)
                part(counts.waiting, "waiting", Tellurion.gold)
                part(counts.idle, "idle", Tellurion.dim)
            }
        }
        .lineLimit(1).fixedSize()
        .help(counts.total == 0 ? "No agents on this team" : "Agents: " + counts.spoken)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(counts.spoken)
    }

    @ViewBuilder
    private func part(_ count: Int, _ word: String, _ color: Color) -> some View {
        if count > 0 {
            HStack(spacing: 3) {
                PixelDot(color: color, size: 5)
                Text(verbatim: words ? "\(count) \(word)" : "\(count)").font(Tellurion.font(.caption)).monospacedDigit()
                    .foregroundColor(word == "waiting" ? Tellurion.gold : Tellurion.muted)
            }
        }
    }
}

/// The line that what's been quiet for a day is folded into: closed until you open it.
struct TeamsIdleLine: View {
    let title: String
    let count: Int
    /// Why they're here, said once.
    let detail: String
    var open = false
    var focused = false
    var toggle: () -> Void = {}
    /// Nil when nothing under it has a tab to close.
    var closeIdle: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundColor(Tellurion.dim).frame(width: 12)
                    Text(verbatim: title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(focused ? Tellurion.gold : Tellurion.muted).lineLimit(1)
                    Text("\(count)").font(Tellurion.font(.caption)).monospacedDigit().foregroundColor(Tellurion.muted)
                    Text(verbatim: detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Fold these away again" : "Show them")
            .accessibilityLabel("\(title), \(count). \(detail). \(open ? "Fold" : "Show")")
            if let closeIdle {
                Button("Close idle…", action: closeIdle).buttonStyle(.plain).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .help("Close their tabs, after naming each one and asking")
            }
        }
        .padding(.horizontal, 8).frame(minHeight: 32)
    }
}

/// What follows the pointer while agents are dragged.
struct TeamDragLabel: View {
    let count: Int
    let name: String

    var body: some View {
        Text(verbatim: count > 1 ? "\(count) agents" : name)
            .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.raised))
    }
}

/// What to do with the agents that are picked.
struct TeamSelectionBar: View {
    let count: Int
    let anyInTeam: Bool
    let actions: TeamMemberActions
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(count == 1 ? "1 picked" : "\(count) picked").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                .fixedSize()
            Spacer(minLength: 4)
            TeamMoveMenu(title: anyInTeam ? "Move To" : "Add To", actions: actions).fixedSize()
            if anyInTeam {
                TeamRoleMenu(current: nil, actions: actions).fixedSize()
                Button("Remove", action: actions.remove).buttonStyle(TellurionButtonStyle())
                    .help("Take them out of their teams. They keep running (Delete)")
            }
            Button(action: clear) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.muted)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Pick none (Esc)").accessibilityLabel("Pick none")
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(Tellurion.raised)
        .overlay(alignment: .top) { Rectangle().fill(Tellurion.line).frame(height: 1) }
    }
}
#endif
