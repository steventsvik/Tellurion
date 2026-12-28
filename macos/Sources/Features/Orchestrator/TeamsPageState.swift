#if os(macOS)
import AppKit
import SwiftUI

/// What the Teams page shows and does. The teams themselves are `ClassicOrchestrators`'; this
/// reads them, and keeps what's only the page's: what's picked, folded, hidden and in what order.
/// What's been quiet for a day it lists under Idle (see `TeamsTidy`).
final class TeamsPageState: ObservableObject {
    let all: ClassicOrchestrators
    /// The tab the page was opened over: new agents open beside it.
    weak var tab: TerminalController?
    private let defaults: UserDefaults
    /// Every team and the agents in none, as they are now.
    private let read: () -> (teams: [Team], loose: [LooseFolder])
    private let clock: () -> Date

    @Published private(set) var teams: [Team] = [] { didSet { sort() } }
    @Published private(set) var folders: [LooseFolder] = [] { didSet { sort() } }
    @Published private(set) var saved: [SavedTeamRow] = []
    /// Whether a saved team can be opened yet.
    @Published private(set) var canOpenSaved = false
    @Published var search = "" { didSet { selection.keep(order) } }
    @Published var selection = TeamSelection()
    /// Where the arrow keys are.
    @Published var cursor: TeamsRow?
    /// The team whose conversation is open.
    @Published var showing: String?
    @Published var renaming: String?
    /// Something to say about what was just done, until the next thing.
    @Published var notice: String?
    @Published private(set) var folded: Set<String>
    @Published private(set) var hidden: Set<String> { didSet { sort() } }
    /// Teams and unassigned sessions by whether anything happened today, worked out once per
    /// change and not once per row.
    private var sorted = (active: [Team](), idle: [Team](), fresh: [LooseFolder](), quiet: [LooseFolder]())
    /// The Idle lines that are open. Not kept: each is closed again when the page is next opened.
    @Published private(set) var opened: Set<TeamsRow> = []
    /// Asks which team the picked agents go to, for the keyboard.
    var chooseTeam: (([UUID]) -> Void)?
    private var ownOrder: [String]
    /// The pointer is over the list, so nothing in it changes places.
    var pointerInside = false

    private enum Key {
        static let folded = "TeamsFolded", hidden = "TeamsHiddenFolders", order = "TeamsOrder"
    }

    init(all: ClassicOrchestrators = .shared, defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init,
         read: (() -> (teams: [Team], loose: [LooseFolder]))? = nil) {
        self.all = all
        self.clock = clock
        self.read = read ?? {
            all.prune()
            all.tidyMissing()
            return all.teams()
        }
        self.defaults = defaults
        folded = Set(defaults.stringArray(forKey: Key.folded) ?? [])
        hidden = Set(defaults.stringArray(forKey: Key.hidden) ?? [])
        ownOrder = defaults.stringArray(forKey: Key.order) ?? []
    }

    // MARK: What's shown

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }
    private func sort() {
        let now = clock(), teams = TeamsTidy.split(teams, now: now), loose = TeamsTidy.split(folders.filter { !hidden.contains($0.root) }, now: now)
        // Something went under Idle, or came out, with nothing else to show for it.
        if teams.idle.map(\.root) != sorted.idle.map(\.root) || loose.idle.map({ $0.agents.map(\.id) }) != sorted.quiet.map({ $0.agents.map(\.id) }) {
            objectWillChange.send()
        }
        sorted = (teams.active, teams.idle, loose.fresh, loose.idle)
    }

    /// The teams something happened in today, and below them the ones that have been quiet for a day.
    var shownTeams: [Team] { TeamsList.found(sorted.active, search) }
    var idleTeams: [Team] { TeamsList.found(sorted.idle, search) }
    /// The same for the sessions in no team, by folder.
    var shownFolders: [LooseFolder] { TeamsList.found(sorted.fresh, search) }
    var idleFolders: [LooseFolder] { TeamsList.found(sorted.quiet, search) }
    var hiddenFolders: [LooseFolder] { folders.filter { hidden.contains($0.root) } }
    /// Every agent without a terminal, in any team.
    var missing: [TeamMember] { teams.flatMap(\.missing) }
    /// A search looks inside what's folded.
    var shownFolded: Set<String> { isSearching ? [] : folded }
    /// Whether an Idle line shows what's under it. A search looks inside.
    func isOpen(_ idle: TeamsRow) -> Bool { isSearching || opened.contains(idle) }

    var rows: [TeamsRow] {
        let folded = shownFolded, quietTeams = idleTeams, quiet = idleFolders
        var rows = TeamsList.rows(shownTeams, [], folded: folded)
        if !quietTeams.isEmpty { rows += [.idleTeams] + (isOpen(.idleTeams) ? TeamsList.rows(quietTeams, [], folded: folded) : []) }
        rows += TeamsList.rows([], shownFolders, folded: folded)
        if !quiet.isEmpty { rows += [.idleSessions] + (isOpen(.idleSessions) ? quiet.flatMap { $0.agents.map { .member($0.id) } } : []) }
        return rows
    }

    /// The agents on show, top to bottom.
    var order: [UUID] {
        rows.compactMap { if case .member(let id) = $0 { return id } else { return nil } }
    }

    func team(_ root: String) -> Team? { teams.first { $0.root == root } }
    func team(of member: UUID) -> Team? { teams.first { $0.members.contains { $0.id == member } } }
    func member(_ id: UUID) -> TeamMember? {
        teams.lazy.flatMap(\.members).first { $0.id == id } ?? folders.lazy.flatMap(\.agents).first { $0.id == id }
    }

    /// What was picked, or just this one when it isn't part of that.
    func acting(on id: UUID) -> [UUID] { selection.picked.contains(id) ? order.filter(selection.picked.contains) : [id] }

    func refresh() {
        let now = read()
        let nextTeams = TeamsList.arranged(now.teams, order: ownOrder, held: pointerInside ? teams.map(\.root) : nil)
        let nextSaved = SavedTeams.source?.rows() ?? [], ready = SavedTeams.source?.isReady == true
        if canOpenSaved != ready { canOpenSaved = ready }
        let moved = nextTeams.map(\.root) != teams.map(\.root) || nextTeams.map { $0.members.map(\.id) } != teams.map { $0.members.map(\.id) }
            || now.loose.map { $0.agents.map(\.id) } != folders.map { $0.agents.map(\.id) } || nextSaved.map(\.id) != saved.map(\.id)
        let apply = { [self] in
            if nextTeams != teams { teams = nextTeams }
            if now.loose != folders { folders = now.loose }
            // A day can pass with nothing else changing.
            sort()
            if nextSaved != saved { saved = nextSaved }
            var picked = selection
            picked.keep(order)
            if picked != selection { selection = picked }
            if let cursor, !rows.contains(cursor) { self.cursor = nil }
            if let showing, team(showing) == nil { self.showing = nil }
        }
        // Rows that come, go or change places are seen to; a new status just shows.
        if moved { withAnimation(Self.moving(Motion.standard), apply) } else { apply() }
    }

    // MARK: Folding, hiding and order

    /// How rows go to new places: with Reduce Motion they're just there.
    static func moving(_ animation: Animation, reduced: Bool = Motion.isReduced) -> Animation? { reduced ? nil : animation }

    func toggleFold(_ root: String) { fold(root, !folded.contains(root)) }

    /// Shows or puts away what's under an Idle line.
    func open(_ idle: TeamsRow, _ shown: Bool) {
        withAnimation(Self.moving(Motion.settle)) {
            if shown { opened.insert(idle) } else { opened.remove(idle) }
            selection.keep(order)
        }
    }

    func fold(_ root: String, _ closed: Bool) {
        withAnimation(Self.moving(Motion.settle)) {
            if closed { folded.insert(root) } else { folded.remove(root) }
            selection.keep(order)
        }
        defaults.set(folded.sorted(), forKey: Key.folded)
    }

    func hide(_ root: String, _ away: Bool) {
        withAnimation(Self.moving(Motion.settle)) {
            if away { hidden.insert(root) } else { hidden.remove(root) }
            selection.keep(order)
        }
        defaults.set(hidden.sorted(), forKey: Key.hidden)
    }

    /// The team one place up or down from this one, among the ones it's listed with.
    private func neighbour(of root: String, by step: Int) -> Team? {
        let group = sorted.active.contains { $0.root == root } ? sorted.active : sorted.idle
        guard let index = group.firstIndex(where: { $0.root == root }), group.indices.contains(index + step) else { return nil }
        // A team waiting on you stays above the ones that aren't, wherever you put it.
        return group[index].needsYou == group[index + step].needsYou ? group[index + step] : nil
    }

    func canShift(_ root: String, by step: Int) -> Bool { neighbour(of: root, by: step) != nil }

    func shift(_ root: String, by step: Int) {
        guard let other = neighbour(of: root, by: step) else { return }
        place(team: root, at: other.root, after: step > 0)
    }

    /// A team dropped on another: it takes that one's place, which moves on by one.
    func drop(team root: String, on target: String) {
        let roots = teams.map(\.root)
        guard root != target, let from = roots.firstIndex(of: root), let to = roots.firstIndex(of: target) else { return }
        place(team: root, at: target, after: from < to)
    }

    private func place(team root: String, at target: String, after: Bool) {
        ownOrder = TeamsList.placed(teams.map(\.root), moving: [root], at: target, after: after)
        defaults.set(ownOrder, forKey: Key.order)
        withAnimation(Self.moving(Motion.settle)) { teams = TeamsList.arranged(teams, order: ownOrder) }
    }

    // MARK: The order inside a team

    /// The agents of a member's team that can change places: the ones listed under the agent
    /// that started them stay there.
    private func siblings(of id: UUID) -> (root: String, ids: [UUID])? {
        guard let team = team(of: id), all.orchestrator(root: team.root) != nil,
              team.members.contains(where: { $0.id == id && !$0.isMissing && !$0.isNested }) else { return nil }
        return (team.root, team.members.filter { !$0.isMissing && !$0.isNested }.map(\.id))
    }

    private func shifted(_ id: UUID, by step: Int) -> (root: String, order: [UUID])? {
        guard let (root, ids) = siblings(of: id), let order = TeamsList.shifted(ids, moving: acting(on: id).filter(ids.contains), by: step) else { return nil }
        return (root, order)
    }

    func canShift(member id: UUID, by step: Int) -> Bool { shifted(id, by: step) != nil }

    /// Moves an agent, or the picked ones of its team, one place up or down in the team. Kept with the team.
    func shift(member id: UUID, by step: Int) {
        guard let (root, order) = shifted(id, by: step) else { return }
        withAnimation(Self.moving(Motion.settle)) {
            all.orchestrator(root: root)?.arrange(order)
            refresh()
        }
    }

    /// Agents dropped on one of a team's: they go where it is, and it moves on by one. Ones from
    /// elsewhere join the team first, with the questions that asks.
    func drop(_ panes: [UUID], on target: UUID, in root: String, ask: Ask = TeamQuestion.ask) {
        let panes = panes.filter { $0 != target }
        guard !panes.isEmpty, let team = team(root) else { return }
        let here = Set(team.members.map(\.id))
        let place = { [self] in
            guard let orchestrator = all.orchestrator(root: root) else { return }
            let ids = orchestrator.team.members.map(\.tile), moving = panes.filter(ids.contains)
            guard let first = moving.compactMap(ids.firstIndex).min(), let to = ids.firstIndex(of: target) else { return }
            // Only one that was above it already goes below it: a newcomer was put at the end.
            let after = first < to && panes.allSatisfy(here.contains)
            withAnimation(Self.moving(Motion.settle)) {
                orchestrator.arrange(TeamsList.placed(ids, moving: moving, at: target, after: after))
                refresh()
            }
        }
        if panes.allSatisfy(here.contains) { place() } else { move(panes, to: root, ask: ask, then: place) }
    }

    // MARK: Teams

    /// Shows a team's conversation. Looking at one never opens a saved one: that takes a button.
    func show(_ root: String?) {
        if let root, let orchestrator = all.orchestrator(root: root), orchestrator.origin == nil { orchestrator.origin = tab }
        withAnimation(Motion.standard) { showing = root }
    }

    func rename(_ root: String, to name: String) {
        all.rename(root: root, to: name)
        renaming = nil
        refresh()
    }

    func send(_ text: String, to root: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        all.open(root: root, from: tab).command(text)
        refresh()
    }

    /// Makes a team with just the agents you ticked, after asking when one of them is in the
    /// middle of something for the manager it has. False when the folder has one already.
    /// `made` is told once there's a team: not when you say no.
    @discardableResult
    func create(root: String, name: String, agents: [UUID], ask: Ask = TeamQuestion.ask, made: @escaping () -> Void = {}) -> Bool {
        guard !all.has(root: root) else { return false }
        let go = { [self] in
            guard !all.has(root: root) else { return }
            all.make(root: root, name: name, from: tab, adopting: false)
            all.move(agents, to: root)
            selection.clear()
            fold(root, false)
            refresh()
            show(root)
            made()
        }
        let manager = ManagerName.clean(name) ?? ManagerName.standard(folder: root)
        if let question = Self.question(moving: busy(agents), to: manager) { ask(question.title, question.detail, "Move", go) } else { go() }
        return true
    }

    // MARK: Members

    /// Puts a question with its title, detail and button, and acts on a yes.
    typealias Ask = (String, String, String, @escaping () -> Void) -> Void

    /// The ones working on a team: what they're doing is for its manager.
    private func busy(_ panes: [UUID]) -> [TeamMember] {
        panes.filter { team(of: $0) != nil }.compactMap(member).filter(\.isWorking)
    }

    private static func question(moving busy: [TeamMember], to manager: String) -> (title: String, detail: String)? {
        guard let first = busy.first else { return nil }
        if busy.count == 1 {
            return ("\(first.name) is working. Move it to \(manager)'s team?",
                    "It keeps running. \(manager) hears when it finishes, instead of the manager that gave it the work.")
        }
        return ("\(busy.count) agents are working. Move them to \(manager)'s team?",
                "They keep running. \(manager) hears when they finish, instead of the manager that gave them the work.")
    }

    /// Puts agents in another team, after asking when one of them is in the middle of something
    /// for the manager it has, or when they don't all fit.
    func move(_ panes: [UUID], to root: String, ask: Ask = TeamQuestion.ask, then: @escaping () -> Void = {}) {
        let coming = panes.filter { id in member(id).map { !$0.isMissing } == true && team(of: id)?.root != root }
        guard !coming.isEmpty, let target = team(root) else { return }
        let room = TeamsList.room(for: coming.count, in: all.orchestrator(root: root)?.team.members.count ?? target.present.count)
        let full = "\(target.name)'s team is full. A team holds \(OrchestratorTeams.maxAgents)."
        guard room > 0 else { return notice = full }
        let going = Array(coming.prefix(room))
        let go = { [self] in
            // Not open yet: putting an agent in it is asking for it.
            all.open(root: root, from: tab, adopting: false)
            let took = all.move(going, to: root)
            notice = took.count == going.count ? nil : full
            selection.clear()
            refresh()
            then()
        }
        let working = Self.question(moving: busy(going), to: target.name)
        if going.count < coming.count {
            let names = going.compactMap { member($0)?.name }.joined(separator: ", ")
            let left = "A team holds \(OrchestratorTeams.maxAgents). \(going.count == 1 ? "This one moves" : "These move"): \(names). The rest stay where they are."
            ask("Only \(going.count) of \(coming.count) fit in \(target.name)'s team", [left, working.map { "\($0.title) \($0.detail)" }].compactMap { $0 }.joined(separator: "\n\n"),
                "Move \(going.count)", go)
        } else if let working {
            ask(working.title, working.detail, "Move", go)
        } else {
            go()
        }
    }

    /// Takes agents out of their teams, and forgets the ones without a terminal. Those running keep
    /// running. Asks first for several, or for one that's working: there's no undo.
    func remove(_ panes: [UUID], ask: Ask = TeamQuestion.ask) {
        let gone = panes.filter { member($0)?.isMissing == true }
        let leaving = panes.filter { !gone.contains($0) && team(of: $0) != nil }
        let go = { [self] in
            for team in teams {
                let mine = Set(gone).intersection(team.members.map(\.id))
                if !mine.isEmpty { all.forget(mine, root: team.root) }
            }
            all.release(leaving)
            selection.clear()
            refresh()
        }
        let working = busy(leaving)
        guard leaving.count > 1 || !working.isEmpty else { return go() }
        if leaving.count == 1, let one = working.first, let manager = team(of: one.id)?.name {
            return ask("\(one.name) is working. Remove it from \(manager)'s team?", "It keeps running, and its terminal stays open. \(manager) no longer hears from it.", "Remove", go)
        }
        let detail = "They keep running, and no terminal is closed. Their managers no longer hear from them"
            + (working.isEmpty ? "." : ": \(working.count) \(working.count == 1 ? "is" : "are") working now.")
        ask("Remove \(leaving.count) agents from their teams?", detail, "Remove", go)
    }

    /// Forgets every agent without a terminal, in every team, now and not in a week.
    func forgetAllMissing() { remove(missing.map(\.id)) }

    /// Closes idle tabs after asking, with every one of them named in the question. On a yes it
    /// closes the ones named that are still idle then: one that went back to work stays open.
    /// `closeTab`: what closes one; tests watch it.
    func closeIdle(_ members: [TeamMember], in place: String, ask: Ask = TeamQuestion.ask,
                   closeTab: @escaping (UUID) -> Void = { pane in ClassicPanes.find(pane).map { TerminalWindows.close($0.surface) } }) {
        guard let plan = TeamsTidy.closing(members, in: place, now: clock()) else { return notice = "Nothing idle to close in \(place)." }
        ask(plan.title, plan.message, plan.button) { [self] in
            refresh()
            let still = Set(TeamsTidy.closable(plan.panes.compactMap(member)).map(\.id))
            for pane in plan.panes where still.contains(pane) { closeTab(pane) }
            all.prune()
            selection.clear()
            refresh()
        }
    }

    func setRole(_ role: String?, for panes: [UUID]) {
        for pane in panes { all.orchestrator(wiring: pane)?.setRole(role, for: pane) }
        refresh()
    }

    func goTo(_ pane: UUID) {
        guard let surface = ClassicPanes.find(pane)?.surface else { return }
        TerminalWindows.show(surface)
    }

    func click(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        selection.click(id, command: modifiers.contains(.command), shift: modifiers.contains(.shift), in: order)
        cursor = .member(id)
    }

    // MARK: Keys

    /// A key pressed with no field on the page holding the cursor. False: not one of the page's.
    func key(_ key: TeamsKey) -> Bool {
        let rows = rows
        switch key {
        case .up, .down:
            guard !rows.isEmpty else { return true }
            let index = cursor.flatMap(rows.firstIndex)
            let next = index.map { min(max($0 + (key == .down ? 1 : -1), 0), rows.count - 1) } ?? (key == .down ? 0 : rows.count - 1)
            cursor = rows[next]
            if case .member(let id) = rows[next] { selection.click(id, in: order) } else { selection.clear() }
        case .left, .right:
            switch cursor {
            case .team(let root), .folder(let root): fold(root, key == .left)
            case .idleTeams, .idleSessions: if let cursor { open(cursor, key == .right) }
            case .member(let id):
                guard key == .left else { return true }
                selection.clear()
                cursor = team(of: id).map { .team($0.root) } ?? shownFolders.first { $0.agents.contains { $0.id == id } }.map { .folder($0.root) } ?? .idleSessions
            case nil: break
            }
        case .open:
            switch cursor {
            case .team(let root): show(root)
            case .folder(let root): toggleFold(root)
            case .idleTeams, .idleSessions: if let cursor { open(cursor, !opened.contains(cursor)) }
            case .member(let id): goTo(id)
            case nil: return false
            }
        case .moveUp, .moveDown:
            let step = key == .moveUp ? -1 : 1
            switch cursor {
            case .team(let root): shift(root, by: step)
            case .member(let id): shift(member: id, by: step)
            default: break
            }
        case .moveTo:
            let panes = order.filter(selection.picked.contains)
            guard !panes.isEmpty, let chooseTeam else { return false }
            chooseTeam(panes)
        case .remove:
            let panes = order.filter { selection.picked.contains($0) && team(of: $0) != nil }
            if !panes.isEmpty { remove(panes) }
        case .all: selection.all(order)
        case .escape:
            if !selection.isEmpty { selection.clear(); return true }
            if showing != nil { show(nil); return true }
            if !search.isEmpty { search = ""; return true }
            return false
        }
        return true
    }
}

enum TeamsKey: Equatable {
    case up, down, left, right, open, remove, all, escape
    /// ⌥↑ and ⌥↓ move the team or agent the arrows are on; M asks where the picked agents go.
    case moveUp, moveDown, moveTo

    init?(_ event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if held == .command, event.charactersIgnoringModifiers == "a" { self = .all; return }
        if held == .option, event.keyCode == 126 || event.keyCode == 125 { self = event.keyCode == 126 ? .moveUp : .moveDown; return }
        if held.isEmpty, event.charactersIgnoringModifiers?.lowercased() == "m" { self = .moveTo; return }
        guard held.isEmpty else { return nil }
        switch event.keyCode {
        case 126: self = .up
        case 125: self = .down
        case 123: self = .left
        case 124: self = .right
        case 36, 76: self = .open
        case 51, 117: self = .remove
        case 53: self = .escape
        default: return nil
        }
    }
}

/// The page's questions, as sheets on its window.
enum TeamQuestion {
    static func ask(_ title: String, _ detail: String, button: String, then act: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        present(alert) { if $0 == .alertFirstButtonReturn { act() } }
    }

    /// Asks which of several, the first by default. Answers with its number; Cancel does nothing.
    static func choose(_ title: String, _ detail: String, buttons: [String], then act: @escaping (Int) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        for button in buttons + ["Cancel"] { alert.addButton(withTitle: button) }
        present(alert) { answer in
            let picked = answer.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if buttons.indices.contains(picked) { act(picked) }
        }
    }

    /// Asks for a line of text.
    static func text(_ title: String, _ detail: String, current: String?, button: String, then act: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        field.stringValue = current ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        present(alert) { if $0 == .alertFirstButtonReturn { act(field.stringValue) } }
    }

    private static func present(_ alert: NSAlert, _ finish: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

// MARK: - Reading the teams

extension ClassicOrchestrators {
    /// Every team, open or saved in the file, and the agents in none, by folder.
    func teams() -> (teams: [Team], loose: [LooseFolder]) {
        let found = Dictionary(ClassicPanes.all.map { ($0.surface.id, $0) }, uniquingKeysWith: { first, _ in first })
        let panes = TeamsList.steady(ClassicPanes.all.map(\.surface.id), seen: &paneOrder).compactMap { found[$0] }
        var seen: [String: Int] = [:]
        var described: [UUID: (member: TeamMember, root: String?)] = [:]
        for (controller, surface) in panes {
            let info = VerticalTabsAgents.shared.info(for: surface)
            let base = ClassicPanes.name(surface, in: controller)
            let n = (seen[base] ?? 0) + 1
            seen[base] = n
            let member = TeamMember(id: surface.id, name: n == 1 ? base : "\(base) \(n)", kind: info?.kind, activity: info?.activity, task: info?.task, now: TeamMember.now(info),
                                    since: info.flatMap { $0.activity == .ready ? nil : $0.since },
                                    quietSince: info.flatMap { [.ready, .done, .failed].contains($0.activity) ? $0.since : nil })
            described[surface.id] = (member, surface.pwd.map(root(of:)))
        }
        /// Where it works, when that's somewhere other than `home`.
        func placed(_ pane: UUID, home: String) -> TeamMember? {
            guard let (member, root) = described[pane] else { return nil }
            var placed = member
            if let root, root != home { placed.worktree = ProjectPath.title(root) }
            return placed
        }
        let teams = knownRoots.map { root -> Team in
            let open = orchestrator(root: root), kept = record(root: root)
            var team = Team(root: root, name: open?.displayName ?? kept?.name ?? ManagerName.standard(folder: root), folder: ProjectPath.title(root),
                            goal: open?.team.goal ?? kept?.goal, isOpen: open != nil)
            team.lastActive = open.map { max($0.lastActive, $0.brain.log.last?.at ?? .distantPast) } ?? kept?.active.map(Date.init(timeIntervalSince1970:))
            if let open {
                team.status = open.status
                team.says = open.brain.log.last { $0.kind == .say }.map { OrchestratorTeams.clip($0.text.replacingOccurrences(of: "\n", with: " "), 200) }
                // Named as its manager names them, so a message to "Codex 2" goes where you think.
                let labels = Dictionary(open.labels().map { ($0.pane, $0.label) }, uniquingKeysWith: { first, _ in first })
                team.members = open.team.members.compactMap { member in
                    placed(member.tile, home: root).map { found in
                        TeamMember(id: found.id, name: labels[found.id] ?? found.name, kind: found.kind, role: member.role, activity: found.activity, task: found.task,
                                   now: found.now, since: found.since, worktree: found.worktree, starter: starter(of: found.id, labels: labels),
                                   quietSince: found.quietSince)
                    }
                }
            }
            team.members += (open?.missing ?? kept?.members ?? []).compactMap { member in
                guard let id = UUID(uuidString: member.pane), described[id] == nil else { return nil }
                return TeamMember(id: id, name: member.name ?? "Agent", role: member.role, isMissing: true, starter: member.startedBy,
                                  missingSince: member.missingSince.map(Date.init(timeIntervalSince1970:)))
            }
            team.members = TeamsList.nested(team.members)
            return team
        }
        var loose: [String: [TeamMember]] = [:]
        for (controller, surface) in panes where !wired.contains(surface.id) && described[surface.id]?.member.kind != nil {
            guard !HermesSessions.shared.isHermes(controller), LocalhostSessions.shared.session(for: controller) == nil else { continue }
            let home = described[surface.id]?.root.map(TeamFolders.main(of:)) ?? ""
            guard var member = placed(surface.id, home: home) else { continue }
            member.loose = .find(folder: described[surface.id]?.root, project: home, pane: surface.id, starter: starters[surface.id]?.name, teams: teams) { orchestrator(root: $0)?.leftOut ?? [] }
            loose[home, default: []].append(member)
        }
        let folders = loose.map { LooseFolder(root: $0, name: $0.isEmpty ? "No folder" : ProjectPath.title($0), agents: $1) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return (teams, folders)
    }

    /// Who started an agent, by the name that one goes by now.
    private func starter(of pane: UUID, labels: [UUID: String]) -> ClassicOrchestratorRecord.Starter? {
        guard var starter = starters[pane] else { return nil }
        if let name = UUID(uuidString: starter.pane).flatMap({ labels[$0] }) { starter.name = name }
        return starter
    }

    /// The folders with an open tab and no team, for a new one.
    func foldersWithoutTeam() -> [String] {
        let open = ClassicPanes.all.compactMap { $0.surface.pwd }.map { TeamFolders.main(of: root(of: $0)) }
        return Set(open).filter { !has(root: $0) }.sorted { ProjectPath.title($0).localizedCaseInsensitiveCompare(ProjectPath.title($1)) == .orderedAscending }
    }
}
#endif
