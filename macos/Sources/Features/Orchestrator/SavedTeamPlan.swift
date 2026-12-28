#if os(macOS)
import Foundation

/// A terminal as the plans for a team see it.
struct SavedTeamPane: Equatable {
    let id: UUID
    /// The agent running in it, by its program's name; nil for a plain terminal.
    var program: String?
    /// Its tab's name, when it was given one.
    var name: String?
    var folder: String?
    var role: String?
    /// Its manager already has it.
    var wired = false
    var working = false
    var session: String?
    /// The saved member its tab was started for, or taken as, while the app runs.
    var member: UUID?
    /// Its agent is on Venice or on a model on this Mac, which a saved team doesn't keep.
    var onOtherModel = false
}

extension SavedTeam {
    /// What a running manager keeps besides its members.
    struct Settings: Equatable {
        var goal: String?
        var turns: Int?
        var engine: String?
        var controls: OrchestratorControls?
    }

    /// A team made from a running manager: its settings, and one member per terminal it has.
    /// A member's folder is kept only when it isn't the team's. `old`: the team this is saved
    /// over. What the tabs don't say stays as it was saved: the manager's name when it has none
    /// now, when the team was last opened, and a member's account, model and session. A tab of a member's
    /// whose agent isn't running right now is still that agent's.
    static func captured(id: UUID = UUID(), name: String, manager: String?, folder: String, settings: Settings,
                         panes: [SavedTeamPane], over old: SavedTeam? = nil) -> SavedTeam? {
        let before = Dictionary((old?.members ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Dictionary(SavedTeamOpening.recognised(old?.members ?? [], in: panes).map { ($0.value, $0.key) },
                               uniquingKeysWith: { first, _ in first })
        let members = panes.map { pane -> Member in
            let was = known[pane.id].flatMap { before[$0] }
            var member = Member(program: pane.program ?? was?.program ?? OrchestratorControls.shell, role: pane.role, name: pane.name,
                                folder: pane.folder, session: pane.session, tab: pane.id.uuidString)
            guard let was else { return member }
            member.id = was.id
            if member.program == was.program {
                member.account = was.account
                member.model = was.model
                member.session = member.session ?? was.session
            }
            return member
        }
        var team = SavedTeam(id: id, name: name, manager: manager ?? old?.manager, folder: folder, goal: settings.goal, turns: settings.turns,
                             engine: settings.engine, controls: settings.controls, members: members)
        team.opened = old?.opened
        return team.checked
    }

    /// The members saving over this team would drop, since none of the manager's tabs is theirs.
    func membersLeftOut(of panes: [SavedTeamPane]) -> [Member] {
        let matched = SavedTeamOpening.match(members, to: panes, team: folder)
        return members.filter { matched[$0.id] == nil }
    }

    /// Whether any of the manager's tabs is a member's: without one the team isn't open,
    /// whatever else the manager has. A member with no name is known by its program.
    func isOpen(in panes: [SavedTeamPane]) -> Bool {
        if members.isEmpty || !SavedTeamOpening.recognised(members, in: panes).isEmpty { return true }
        return !SavedTeamOpening.match(members.filter { $0.name == nil }, to: panes, team: folder).isEmpty
    }

    /// The named tabs that are saved as plain terminals because no agent runs in them now and
    /// `old` doesn't say one did: an agent still starting, or one that ended, looks like that.
    static func savedAsPlain(_ panes: [SavedTeamPane], over old: SavedTeam?) -> [String] {
        let known = Set(SavedTeamOpening.recognised(old?.members ?? [], in: panes).values)
        return panes.filter { $0.program == nil && !known.contains($0.id) }.compactMap(\.name)
    }
}

/// What opening a saved team would do, worked out before anything is done: who is already
/// there and only gets wired, who is started, who can't be and why.
struct SavedTeamOpening: Equatable {
    /// How a member's account stands.
    enum Account: Equatable {
        /// It has none: your usual sign-in.
        case usual
        case ready
        case removed
        /// The profile is there but its agent was never signed in on it.
        case signedOut(name: String)
    }

    struct Wire: Equatable {
        let member: UUID
        let pane: UUID
        let role: String?
        /// Whose tab it is, when its agent isn't running there as far as we know.
        var quiet: String?
    }

    struct Start: Equatable {
        let member: UUID
        let program: String
        let role: String?
        let name: String?
        let folder: String
        /// The account profile to start it on, when it has one that's ready.
        let account: UUID?
        let model: String?
    }

    struct Skip: Equatable {
        let member: UUID
        let who: String
        let why: String
    }

    /// Why none of it can happen; nothing else is set then.
    var refusal: String?
    var wires: [Wire] = []
    var starts: [Start] = []
    var skips: [Skip] = []
    /// Which of the manager's own settings opening would replace ("goal", "turn limit", …).
    var replaces: [String] = []

    /// What the plan is made from.
    struct Facts {
        /// The folder's manager is in the middle of a command.
        var busy = false
        /// The manager's settings now, when it has any.
        var settings: SavedTeam.Settings?
        /// The terminals that can stand in for a member: the ones its manager already has.
        /// Agents you started by hand in the folder aren't among them.
        var panes: [SavedTeamPane] = []
        /// The agent programs found on this Mac.
        var installed: Set<String> = []
        var folderExists: (String) -> Bool = { _ in true }
        var account: (UUID) -> Account = { _ in .removed }
    }

    static func plan(_ setup: SavedTeam, facts: Facts) -> SavedTeamOpening {
        var opening = SavedTeamOpening()
        guard facts.folderExists(setup.folder) else {
            opening.refusal = "The team's folder isn't there any more."
            return opening
        }
        guard !facts.busy else {
            opening.refusal = "Its manager is in the middle of a command. Stop it first, or wait until it's done."
            return opening
        }
        let matched = match(setup.members, to: facts.panes, team: setup.folder)
        // A manager has at most so many terminals, the ones that aren't this team's included.
        let room = OrchestratorTeams.maxAgents - facts.panes.count
        for member in setup.members {
            if let pane = matched[member.id] {
                let silent = member.program != OrchestratorControls.shell && facts.panes.first { $0.id == pane }?.program == nil
                opening.wires.append(Wire(member: member.id, pane: pane, role: member.role, quiet: silent ? member.title : nil))
                continue
            }
            let folder = member.folder ?? setup.folder
            func skip(_ why: String) { opening.skips.append(Skip(member: member.id, who: member.title, why: why)) }
            guard facts.folderExists(folder) else {
                skip("its folder isn't there any more")
                continue
            }
            if member.program != OrchestratorControls.shell, !facts.installed.contains(member.program) {
                skip("\(SavedTeam.title(ofProgram: member.program)) isn't installed")
                continue
            }
            var account: UUID?
            if let id = member.account.flatMap(UUID.init(uuidString:)) {
                switch facts.account(id) {
                case .usual: break
                case .ready: account = id
                case .removed:
                    skip("its account was removed")
                    continue
                case .signedOut(let name):
                    skip("its account \u{201C}\(name)\u{201D} isn't signed in")
                    continue
                }
            }
            guard opening.starts.count < room else {
                skip("its manager already has \(OrchestratorTeams.maxAgents) terminals")
                continue
            }
            opening.starts.append(Start(member: member.id, program: member.program, role: member.role, name: member.name,
                                        folder: folder, account: account, model: member.model))
        }
        opening.replaces = replaced(by: setup, in: facts.settings)
        return opening
    }

    /// The terminals that are surely a member's: the tab started for it, or that it was last in,
    /// whatever that's called now; then the one with its name running its program; then the one
    /// with its name whose agent hasn't said anything yet, or has ended. That last one only when
    /// the manager already has it. A tab where another agent runs by now isn't its any more.
    static func recognised(_ members: [SavedTeam.Member], in panes: [SavedTeamPane]) -> [UUID: UUID] {
        var free = panes
        var result: [UUID: UUID] = [:]
        func take(where fits: (SavedTeamPane, SavedTeam.Member) -> Bool) {
            for member in members where result[member.id] == nil {
                guard let index = free.firstIndex(where: { fits($0, member) }) else { continue }
                result[member.id] = free[index].id
                free.remove(at: index)
            }
        }
        take { $0.member == $1.id && couldRun($0, $1) }
        take { $0.id.uuidString == $1.tab && couldRun($0, $1) }
        take { $1.name != nil && $0.name == $1.name && runs($0, $1) }
        take { $1.name != nil && $0.name == $1.name && $0.program == nil && $0.wired }
        return result
    }

    /// Nothing says the tab isn't the member's: a plain terminal is one whatever you run in it.
    private static func couldRun(_ pane: SavedTeamPane, _ member: SavedTeam.Member) -> Bool {
        member.program == OrchestratorControls.shell || pane.program == nil || pane.program == member.program
    }

    private static func runs(_ pane: SavedTeamPane, _ member: SavedTeam.Member) -> Bool {
        member.program == OrchestratorControls.shell ? pane.program == nil && pane.wired : pane.program == member.program
    }

    /// Which member each open terminal stands in for, so nobody is started twice: the ones
    /// that are surely theirs first, then one running its program in its folder, then any
    /// running its program. A plain terminal only counts when the manager already has it.
    static func match(_ members: [SavedTeam.Member], to panes: [SavedTeamPane], team: String) -> [UUID: UUID] {
        var result = recognised(members, in: panes)
        let taken = Set(result.values)
        var free = panes.filter { !taken.contains($0.id) }
        func take(where also: (SavedTeamPane, SavedTeam.Member) -> Bool) {
            for member in members where result[member.id] == nil {
                guard let index = free.firstIndex(where: { runs($0, member) && also($0, member) }) else { continue }
                result[member.id] = free[index].id
                free.remove(at: index)
            }
        }
        take { $0.folder == ($1.folder ?? team) }
        take { _, _ in true }
        return result
    }

    /// The terminals a manager took on by itself as it was made: neither the plan's nor any
    /// manager's before (`had`). They're let go again, since nobody asked for them.
    func uninvited(among members: [UUID], had: Set<UUID>) -> [UUID] {
        let planned = Set(wires.map(\.pane))
        return members.filter { !had.contains($0) && !planned.contains($0) }
    }

    /// The settings a manager has now that the team's would replace, by name. What the team
    /// doesn't say stays as the manager has it.
    static func replaced(by setup: SavedTeam, in now: SavedTeam.Settings?) -> [String] {
        guard let now else { return [] }
        var names: [String] = []
        if let goal = now.goal, let new = setup.goal, goal != new { names.append("goal") }
        if let turns = now.turns, let new = setup.turns, turns != new { names.append("turn limit") }
        if let engine = now.engine, let new = setup.engine, engine != new { names.append("engine") }
        if let controls = now.controls, let new = setup.controls, controls != new { names.append("setup") }
        return names
    }
}

/// What opening a team did, for the interface to say.
struct SavedTeamReport: Equatable {
    /// Why nothing was done.
    var refusal: String?
    /// Members whose tabs were already open.
    var joined = 0
    var started = 0
    var skipped: [SavedTeamOpening.Skip] = []
    /// Anything else worth saying, a line each.
    var notes: [String] = []

    /// What to say of members whose tabs are open with no agent known to be running in them.
    static func quiet(_ names: [String]) -> String? {
        names.isEmpty ? nil : "Tab open, but no agent has reported from it (it may still be starting, or have ended): \(names.joined(separator: ", "))."
    }

    var isClean: Bool { refusal == nil && skipped.isEmpty && notes.isEmpty }

    /// One line per thing to know: "Started 2, 1 was already open.", then who was left out.
    var lines: [String] {
        if let refusal { return [refusal] }
        var first: [String] = []
        if started > 0 { first.append("Started \(started)") }
        if joined > 0 { first.append("\(joined) \(joined == 1 ? "was" : "were") already open") }
        var lines = first.isEmpty ? [] : [first.joined(separator: ", ") + "."]
        lines += skipped.map { "\($0.who) wasn't started: \($0.why)." }
        return lines + notes
    }
}

/// What closing a team would stop, listed before anything is: the tabs its manager has, and
/// the manager's own work. Nothing else is ever in it.
struct SavedTeamClosing: Equatable {
    struct Item: Equatable {
        let pane: UUID
        let label: String
        /// "Claude Code", or "Terminal".
        let kind: String
        let working: Bool
    }

    /// The team's name, or its project's when it was never saved.
    var team: String
    var items: [Item] = []
    /// Its manager is in the middle of a command.
    var managerWorking = false

    var title: String { "Close \(team)?" }

    var button: String {
        switch items.count {
        case 0: return "Close"
        case 1: return "Close 1 Tab"
        default: return "Close \(items.count) Tabs"
        }
    }

    /// Every tab by name, with what's in it and whether it's working.
    var message: String {
        var lines: [String] = []
        if items.isEmpty {
            lines.append("None of its tabs are open.")
        } else {
            lines.append(items.count == 1 ? "This tab closes, and what's running in it stops:" : "These \(items.count) tabs close, and what's running in them stops:")
            lines += items.map { item in
                let what = item.label == item.kind ? item.kind : "\(item.label) (\(item.kind))"
                return "• " + what + (item.working ? ", working now" : "")
            }
        }
        lines.append(managerWorking ? "Its manager stops in the middle of a command." : "Its manager stops.")
        lines.append("Other tabs aren't touched, and a saved team stays saved.")
        return lines.joined(separator: "\n")
    }
}
#endif
