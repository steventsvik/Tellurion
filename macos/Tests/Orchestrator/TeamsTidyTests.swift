import Foundation
import Testing

@testable import Ghostty

/// What the Teams page puts away by itself: the rules, with no page behind them.
struct TeamsTidyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3600, day: TimeInterval = 86400

    private func member(_ name: String, _ activity: VerticalTabAgentActivity? = .ready, quiet hours: Double? = nil, kind: VerticalTabAgentKind? = .claude,
                        missing: Bool = false) -> TeamMember {
        TeamMember(id: UUID(), name: name, kind: kind, activity: missing ? nil : activity, isMissing: missing,
                   quietSince: hours.map { now.addingTimeInterval(-$0 * hour) })
    }

    private func team(_ name: String, _ members: [TeamMember] = [], open: Bool = true, active hours: Double? = nil) -> Team {
        Team(root: "/work/" + name.lowercased(), name: name, folder: name.lowercased(), isOpen: open,
             lastActive: hours.map { now.addingTimeInterval(-$0 * hour) }, members: members)
    }

    @Test func aSessionAtRestForADayIsIdle() {
        #expect(TeamsTidy.isIdle(member("a", .ready, quiet: 24), now: now))
        #expect(TeamsTidy.isIdle(member("a", .done, quiet: 90), now: now))
        #expect(TeamsTidy.isIdle(member("a", .failed, quiet: 25), now: now))
        #expect(!TeamsTidy.isIdle(member("a", .ready, quiet: 23.9), now: now))
        // What works or waits for you is never idle, however long it has.
        #expect(!TeamsTidy.isIdle(member("a", .working, quiet: 90), now: now))
        #expect(!TeamsTidy.isIdle(member("a", .needsPermission, quiet: 90), now: now))
        #expect(!TeamsTidy.isIdle(member("a", .needsInput, quiet: 90), now: now))
        // With no date there's nothing to go by, and one without a terminal is another matter.
        #expect(!TeamsTidy.isIdle(member("a", .ready), now: now))
        #expect(!TeamsTidy.isIdle(member("a", quiet: 90, missing: true), now: now))
    }

    @Test func unassignedKeepsTodaysSessionsAndFoldsTheRest() {
        let fresh = member("fresh", quiet: 2), old = member("old", quiet: 30), older = member("older", .done, quiet: 200), busy = member("busy", .working)
        let folders = [LooseFolder(root: "/work/web", name: "web", agents: [fresh, old, busy]), LooseFolder(root: "/work/api", name: "api", agents: [older])]
        let split = TeamsTidy.split(folders, now: now)
        #expect(split.fresh.map(\.name) == ["web"] && split.fresh[0].agents.map(\.name) == ["fresh", "busy"])
        // A folder with nothing but idle sessions is only under Idle.
        #expect(split.idle.map(\.name) == ["web", "api"] && split.idle.flatMap(\.agents).map(\.name) == ["old", "older"])
        #expect(TeamsTidy.split([LooseFolder](), now: now).idle.isEmpty)
    }

    @Test func aTeamNothingHappenedInForADayIsIdle() {
        #expect(TeamsTidy.isIdle(team("Ada", [member("a", quiet: 40)], active: 30), now: now))
        // Something today, from you or from one of its agents.
        #expect(!TeamsTidy.isIdle(team("Ada", [member("a", quiet: 40)], active: 3), now: now))
        #expect(!TeamsTidy.isIdle(team("Ada", [member("a", quiet: 3)], active: 30), now: now))
        // Anyone working or waiting, or a manager that's at it.
        #expect(!TeamsTidy.isIdle(team("Ada", [member("a", .working)], active: 30), now: now))
        #expect(!TeamsTidy.isIdle(team("Ada", [member("a", .needsInput, quiet: 40)], active: 30), now: now))
        var running = team("Ada", active: 30)
        running.status.running = true
        #expect(!TeamsTidy.isIdle(running, now: now))
        var reviewing = team("Ada", active: 30)
        reviewing.status.reviewing = true
        #expect(!TeamsTidy.isIdle(reviewing, now: now))
        // One that isn't open, from before dates were kept, is idle; an open one with no date isn't.
        #expect(TeamsTidy.isIdle(team("Ada", [member("a", missing: true)], open: false), now: now))
        #expect(!TeamsTidy.isIdle(team("Ada"), now: now))
        #expect(!TeamsTidy.isIdle(team("Ada", open: false, active: 2), now: now))
        let split = TeamsTidy.split([team("Old", active: 50), team("New", active: 1)], now: now)
        #expect(split.active.map(\.name) == ["New"] && split.idle.map(\.name) == ["Old"])
    }

    @Test func anAgentWithoutATerminalIsForgottenAfterAWeek() {
        let here = UUID().uuidString, gone = UUID().uuidString, long = UUID().uuidString
        let members: [ClassicOrchestratorRecord.Member] = [
            .init(pane: here, role: "Coder", name: "Here"), .init(pane: gone, role: nil, name: "Gone"),
            .init(pane: long, role: nil, name: "Long", missingSince: now.addingTimeInterval(-6.9 * day).timeIntervalSince1970),
        ]
        // The first look only notes when: nobody is forgotten the moment the rule arrives.
        let first = TeamsTidy.kept(members, open: [here], now: now)
        #expect(first.map(\.name) == ["Here", "Gone", "Long"])
        #expect(first[0].missingSince == nil && first[1].missingSince == now.timeIntervalSince1970)
        // Six days on: the one found gone a week before goes, the other has a day left.
        let later = now.addingTimeInterval(6 * day)
        #expect(TeamsTidy.kept(first, open: [here], now: later).map(\.name) == ["Here", "Gone"])
        #expect(TeamsTidy.kept(first, open: [here], now: later.addingTimeInterval(day)).map(\.name) == ["Here"])
        // One whose terminal is there is never touched.
        #expect(TeamsTidy.kept(first, open: [here, gone, long], now: later.addingTimeInterval(30 * day)).count == 3)
    }

    @Test func aRowSaysWhenItWillBeForgotten() {
        #expect(TeamsTidy.forgetting(since: nil, now: now) == nil)
        #expect(TeamsTidy.forgetting(since: now, now: now) == "Forgotten in 7 days")
        #expect(TeamsTidy.forgetting(since: now.addingTimeInterval(-4.5 * day), now: now) == "Forgotten in 3 days")
        #expect(TeamsTidy.forgetting(since: now.addingTimeInterval(-6.5 * day), now: now) == "Forgotten in a day")
        #expect(TeamsTidy.forgetting(since: now.addingTimeInterval(-8 * day), now: now) == "Forgotten soon")
        #expect(TeamsTidy.ago(now.addingTimeInterval(-30), now: now) == "1m")
        #expect(TeamsTidy.ago(now.addingTimeInterval(-5 * hour), now: now) == "5h")
        #expect(TeamsTidy.ago(now.addingTimeInterval(-3.5 * day), now: now) == "3d")
    }

    @Test func closingIdleNamesEveryTabAndNothingElse() throws {
        let ada = member("Ada", .ready, quiet: 50), bo = member("Bo", .done, quiet: 0.2), cy = member("Cy", .working)
        let di = member("Di", .needsPermission, quiet: 60), shell = member("zsh", nil, kind: nil), gone = member("Gone", quiet: 99, missing: true)
        let plan = try #require(TeamsTidy.closing([ada, bo, cy, di, shell, gone], in: "Nova's team", now: now))
        #expect(plan.panes == [ada.id, bo.id])
        #expect(plan.title == "Close the 2 idle tabs in Nova's team?" && plan.button == "Close 2 Tabs")
        #expect(plan.message.hasPrefix("This closes:\n• Ada (idle 2d)\n• Bo (idle 12m)\n\n"))
        #expect(plan.message.contains("The other 3 tabs stay open"))
        for name in ["Cy", "Di", "zsh", "Gone"] { #expect(!plan.message.contains(name)) }
        let one = try #require(TeamsTidy.closing([ada], in: "Unassigned", now: now))
        #expect(one.title == "Close the idle tab in Unassigned?" && one.button == "Close 1 Tab" && !one.message.contains("stay"))
        // Nothing idle, nothing to ask.
        #expect(TeamsTidy.closing([cy, di, shell, gone], in: "Nova's team", now: now) == nil)
    }

    @Test func aTeamCountsWhoWorksWaitsAndRests() {
        let all = team("Ada", [member("a", .working), member("b", .working), member("c", .needsInput), member("d", .ready), member("e", .done),
                               member("f", .failed), member("g", nil, kind: nil), member("h", missing: true)])
        #expect(all.counts == TeamCounts([member("a", .working), member("b", .working), member("c", .needsPermission)] + (0..<4).map { member("\($0)") }))
        #expect(all.counts.working == 2 && all.counts.waiting == 1 && all.counts.idle == 4 && all.counts.total == 7)
        #expect(all.counts.spoken == "2 working, 1 waiting for you, 4 idle")
        #expect(team("Ada").counts.spoken == "no agents" && team("Ada", [member("h", missing: true)]).counts.total == 0)
    }

    @Test func theHeaderSaysHowTheManagerStandsAndWhatNeedsYou() {
        #expect(team("Ada", open: false).state == "Not open")
        var ada = team("Ada", [member("Scout", .needsPermission), member("b", .working)])
        #expect(ada.state == "Idle" && ada.needs == "Scout: At its prompt")
        ada.members[0].now = "Asking for permission"
        #expect(ada.needs == "Scout: Asking for permission")
        ada.members.append(member("c", .needsInput))
        #expect(ada.needs == "2 agents need you")
        ada.status = OrchestratorStatus(running: true, busy: true, turn: 3, limit: 12)
        #expect(ada.state == "Turn 3 of 12 · thinking")
        ada.status = OrchestratorStatus(reviewing: true)
        #expect(ada.state == "Plan ready" && ada.needs == "Look over its plan")
        var done = team("Bo", [member("a")])
        done.status.ending = .done
        #expect(done.state == "Done" && done.needs == nil)
    }

    @Test func thingsArePutWhereTheyAreDropped() {
        #expect(TeamsList.placed(["a", "b", "c", "d"], moving: ["a"], at: "c", after: true) == ["b", "c", "a", "d"])
        #expect(TeamsList.placed(["a", "b", "c", "d"], moving: ["d"], at: "b", after: false) == ["a", "d", "b", "c"])
        // Several go together, in the order they were in.
        #expect(TeamsList.placed(["a", "b", "c", "d"], moving: ["d", "a"], at: "c", after: false) == ["b", "a", "d", "c"])
        // A newcomer is put there too.
        #expect(TeamsList.placed(["a", "b"], moving: ["x"], at: "b", after: false) == ["a", "x", "b"])
        // On itself, or on what isn't there: as it was.
        #expect(TeamsList.placed(["a", "b"], moving: ["a"], at: "a", after: true) == ["a", "b"])
        #expect(TeamsList.placed(["a", "b"], moving: ["a"], at: "z", after: true) == ["a", "b"])
    }

    @Test func thingsMoveOnePlaceAtATime() {
        #expect(TeamsList.shifted(["a", "b", "c"], moving: ["c"], by: -1) == ["a", "c", "b"])
        #expect(TeamsList.shifted(["a", "b", "c"], moving: ["a"], by: 1) == ["b", "a", "c"])
        #expect(TeamsList.shifted(["a", "b", "c", "d"], moving: ["a", "c"], by: 1) == ["b", "d", "a", "c"])
        #expect(TeamsList.shifted(["a", "b", "c", "d"], moving: ["b", "c"], by: -1) == ["b", "c", "a", "d"])
        #expect(TeamsList.shifted(["a", "b"], moving: ["a"], by: -1) == nil)
        #expect(TeamsList.shifted(["a", "b"], moving: ["b"], by: 1) == nil)
        #expect(TeamsList.shifted(["a", "b"], moving: ["z"], by: 1) == nil)
    }

    @Test func theFileKeepsTheDatesAndOnlyRealOnes() throws {
        let pane = UUID().uuidString, before = Date().timeIntervalSince1970
        let record = ClassicOrchestratorRecord(members: [.init(pane: pane, role: nil, name: "Ada", missingSince: 1_700_000_000)], name: "Nova", active: 1_700_000_500)
        let data = try JSONEncoder().encode(record)
        let read = try JSONDecoder().decode(ClassicOrchestratorRecord.self, from: data).checked
        #expect(read.active == 1_700_000_500 && read.members?.first?.missingSince == 1_700_000_000)
        // A file from before has neither, and reads as it did.
        let old = try JSONDecoder().decode(ClassicOrchestratorRecord.self, from: Data(#"{"name":"Nova","members":[{"pane":"\#(pane)"}]}"#.utf8)).checked
        #expect(old.active == nil && old.members?.first?.missingSince == nil && old.name == "Nova")
        // A date that hasn't come yet would keep a team or an agent for ever: it's now at most.
        let ahead = ClassicOrchestratorRecord(members: [.init(pane: pane, role: nil, name: nil, missingSince: 9_999_999_999)], name: "Nova", active: .infinity).checked
        #expect(ahead.active == nil)
        #expect((ahead.members?.first?.missingSince ?? 0) >= before && (ahead.members?.first?.missingSince ?? .infinity) <= Date().timeIntervalSince1970)
        // A date alone is no team.
        #expect(ClassicOrchestratorRecord(active: 1_700_000_500).checked.isEmpty)
    }
}
