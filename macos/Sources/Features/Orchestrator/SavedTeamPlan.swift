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
    /// A member's folder is kept only when it isn't the team's.
    static func captured(id: UUID = UUID(), name: String, manager: String?, folder: String, settings: Settings,
                         panes: [SavedTeamPane]) -> SavedTeam? {
        let members = panes.map { pane in
            Member(program: pane.program ?? OrchestratorControls.shell, role: pane.role, name: pane.name,
                   folder: pane.folder, session: pane.session)
        }
        return SavedTeam(id: id, name: name, manager: manager, folder: folder, goal: settings.goal, turns: settings.turns,
                                 engine: settings.engine, controls: settings.controls, members: members).checked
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
        for member in setup.members {
            if let pane = matched[member.id] {
                opening.wires.append(Wire(member: member.id, pane: pane, role: member.role))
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
            opening.starts.append(Start(member: member.id, program: member.program, role: member.role, name: member.name,
                                        folder: folder, account: account, model: member.model))
        }
        opening.replaces = replaced(by: setup, in: facts.settings)
        return opening
    }

    /// Which member each open terminal stands in for, so nobody is started twice. A member
    /// takes a terminal running its program: the one with its name first, then one in its
    /// folder, then any. A plain terminal only counts when the manager already has it.
    static func match(_ members: [SavedTeam.Member], to panes: [SavedTeamPane], team: String) -> [UUID: UUID] {
        var free = panes
        var result: [UUID: UUID] = [:]
        func fits(_ pane: SavedTeamPane, _ member: SavedTeam.Member) -> Bool {
            member.program == OrchestratorControls.shell ? pane.program == nil && pane.wired : pane.program == member.program
        }
        func take(_ member: SavedTeam.Member, where also: (SavedTeamPane) -> Bool) {
            guard result[member.id] == nil, let index = free.firstIndex(where: { fits($0, member) && also($0) }) else { return }
            result[member.id] = free[index].id
            free.remove(at: index)
        }
        for member in members where member.name != nil { take(member) { $0.name == member.name } }
        for member in members { take(member) { $0.folder == (member.folder ?? team) } }
        for member in members { take(member) { _ in true } }
        return result
    }

    /// The terminals a manager took on by itself as it was made: neither the plan's nor any
    /// manager's before (`had`). They're let go again, since nobody asked for them.
    func uninvited(among members: [UUID], had: Set<UUID>) -> [UUID] {
        let planned = Set(wires.map(\.pane))
        return members.filter { !had.contains($0) && !planned.contains($0) }
    }

    /// The settings a manager has now that the team's would replace, by name.
    static func replaced(by setup: SavedTeam, in now: SavedTeam.Settings?) -> [String] {
        guard let now else { return [] }
        var names: [String] = []
        if let goal = now.goal, goal != setup.goal { names.append("goal") }
        if let turns = now.turns, turns != setup.turns { names.append("turn limit") }
        if let engine = now.engine, engine != setup.engine { names.append("engine") }
        if let controls = now.controls, controls != setup.controls { names.append("setup") }
        return names
    }
}

/// What opening a team did, for the interface to say.
struct SavedTeamReport: Equatable {
    /// Why nothing was done.
    var refusal: String?
    /// Members that were already running and are now the manager's.
    var joined = 0
    var started = 0
    var skipped: [SavedTeamOpening.Skip] = []
    /// Anything else worth saying, a line each.
    var notes: [String] = []

    var isClean: Bool { refusal == nil && skipped.isEmpty && notes.isEmpty }

    /// One line per thing to know: "Started 2, 1 was already running.", then who was left out.
    var lines: [String] {
        if let refusal { return [refusal] }
        var first: [String] = []
        if started > 0 { first.append("Started \(started)") }
        if joined > 0 { first.append("\(joined) \(joined == 1 ? "was" : "were") already running") }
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
