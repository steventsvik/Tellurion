#if os(macOS)
import Foundation

/// What the Teams page puts away by itself, and when. Putting away only changes what's listed:
/// no terminal is closed, no agent stopped and no conversation deleted without a yes.
enum TeamsTidy {
    /// With nothing happening for this long, a session or a team is idle.
    static let idleAfter: TimeInterval = 24 * 3600
    /// An agent without a terminal is forgotten this long after its terminal was found gone.
    static let forgetAfter: TimeInterval = 7 * 24 * 3600

    /// At rest for a day: listed under Idle.
    static func isIdle(_ member: TeamMember, now: Date) -> Bool {
        guard !member.isMissing, member.state == .idle, let quiet = member.quietSince else { return false }
        return now.timeIntervalSince(quiet) >= idleAfter
    }

    /// Nobody on it working or waiting, its manager at rest, and nothing said or done for a day.
    /// One that isn't open and has no date is from before dates were kept: idle.
    static func isIdle(_ team: Team, now: Date) -> Bool {
        guard !team.needsYou, !team.status.running, !team.status.busy, !team.status.reviewing,
              !team.present.contains(where: { $0.state != .idle }) else { return false }
        let latest = ([team.lastActive] + team.present.map(\.quietSince)).compactMap { $0 }.max()
        guard let latest else { return !team.isOpen }
        return now.timeIntervalSince(latest) >= idleAfter
    }

    static func split(_ teams: [Team], now: Date) -> (active: [Team], idle: [Team]) {
        (teams.filter { !isIdle($0, now: now) }, teams.filter { isIdle($0, now: now) })
    }

    /// Each folder's sessions that did something today, and the ones that didn't. A folder with
    /// none of a kind isn't in that list.
    static func split(_ folders: [LooseFolder], now: Date) -> (fresh: [LooseFolder], idle: [LooseFolder]) {
        func kept(_ idle: Bool) -> [LooseFolder] {
            folders.compactMap { folder in
                var folder = folder
                folder.agents = folder.agents.filter { isIdle($0, now: now) == idle }
                return folder.agents.isEmpty ? nil : folder
            }
        }
        return (kept(false), kept(true))
    }

    /// A team's kept agents, tidied: one whose terminal isn't among `open` gets the date it was
    /// first found so, and is left out a week after that.
    static func kept(_ members: [ClassicOrchestratorRecord.Member], open: Set<String>, now: Date) -> [ClassicOrchestratorRecord.Member] {
        members.compactMap { member in
            guard !open.contains(member.pane) else { return member }
            var member = member
            let since = member.missingSince ?? now.timeIntervalSince1970
            member.missingSince = since
            return isForgotten(since: Date(timeIntervalSince1970: since), now: now) ? nil : member
        }
    }

    /// Whether an agent whose terminal was found gone at `since` is forgotten now.
    static func isForgotten(since: Date?, now: Date) -> Bool {
        guard let since else { return false }
        return now.timeIntervalSince(since) >= forgetAfter
    }

    /// "Forgotten in 3 days", for an agent without a terminal.
    static func forgetting(since: Date?, now: Date) -> String? {
        guard let since else { return nil }
        let left = forgetAfter - now.timeIntervalSince(since)
        if left <= 0 { return "Forgotten soon" }
        let days = Int((left / 86400).rounded(.up))
        return days <= 1 ? "Forgotten in a day" : "Forgotten in \(days) days"
    }

    /// "3d", "5h", "12m": how long ago, shortly.
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds >= 86400 { return "\(Int(seconds / 86400))d" }
        if seconds >= 3600 { return "\(Int(seconds / 3600))h" }
        return "\(max(1, Int(seconds / 60)))m"
    }

    // MARK: Closing what's idle

    /// The tabs "Close idle…" may close: agents at rest. One that's working or waiting for you
    /// isn't idle, an agent without a terminal has no tab, and a plain terminal may be running
    /// anything, so none of those is ever in it.
    static func closable(_ members: [TeamMember]) -> [TeamMember] {
        members.filter { !$0.isMissing && $0.kind != nil && $0.state == .idle }
    }

    /// The question before idle tabs are closed: every one of them by name, with how long it's
    /// been idle. Nil when there's nothing to close.
    static func closing(_ members: [TeamMember], in place: String, now: Date) -> TeamsClosing? {
        let going = closable(members)
        guard !going.isEmpty else { return nil }
        let lines = going.map { member in "• " + member.name + (member.quietSince.map { " (idle \(ago($0, now: now)))" } ?? "") }
        let kept = members.filter { !$0.isMissing }.count - going.count
        var message = "This closes:\n" + lines.joined(separator: "\n")
        message += "\n\n" + (kept == 0 ? "Each agent in them stops. This can't be undone."
            : "Each agent in them stops. This can't be undone. \(kept == 1 ? "The other tab stays" : "The other \(kept) tabs stay") open: working, waiting for you, or a plain terminal.")
        return TeamsClosing(title: going.count == 1 ? "Close the idle tab in \(place)?" : "Close the \(going.count) idle tabs in \(place)?",
                            message: message, button: going.count == 1 ? "Close 1 Tab" : "Close \(going.count) Tabs", panes: going.map(\.id))
    }
}

/// What closing the idle tabs of a team or of Unassigned would close, and how it's asked.
struct TeamsClosing: Equatable {
    var title: String
    var message: String
    var button: String
    var panes: [UUID]
}

/// How many of a team are at what.
struct TeamCounts: Equatable {
    var working = 0
    var waiting = 0
    var idle = 0

    init(_ members: [TeamMember] = []) {
        for member in members where !member.isMissing {
            switch member.state {
            case .working: working += 1
            case .waiting: waiting += 1
            case .idle: idle += 1
            }
        }
    }

    var total: Int { working + waiting + idle }

    /// "2 working, 1 waiting for you, 3 idle", for what reads it aloud.
    var spoken: String {
        guard total > 0 else { return "no agents" }
        return [working > 0 ? "\(working) working" : nil, waiting > 0 ? "\(waiting) waiting for you" : nil, idle > 0 ? "\(idle) idle" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

extension TeamMember {
    enum State { case working, waiting, idle }

    /// Working, waiting for you, or at rest (at its prompt, finished, stopped, or a plain terminal).
    var state: State { needsYou ? .waiting : isWorking ? .working : .idle }
}

extension Team {
    var counts: TeamCounts { TeamCounts(members) }

    /// Where its manager stands, in a word or two. Who needs you is said by `needs`.
    var state: String {
        guard isOpen else { return "Not open" }
        if status.reviewing { return "Plan ready" }
        if status.running { return "Turn \(max(status.turn, 1)) of \(status.limit)" + (status.busy ? " · thinking" : "") }
        if status.busy { return "Thinking" }
        switch status.tone {
        case .stopped, .done: return status.line
        default: return "Idle"
        }
    }

    /// What's waiting on you, or nil.
    var needs: String? {
        if status.reviewing { return "Look over its plan" }
        let asking = members.filter(\.needsYou)
        switch asking.count {
        case 0: return nil
        case 1: return "\(asking[0].name): \(asking[0].line)"
        default: return "\(asking.count) agents need you"
        }
    }
}
#endif
