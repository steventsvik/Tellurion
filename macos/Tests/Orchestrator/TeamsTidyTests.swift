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

/// What the page does with the rules: the Idle lines, what's forgotten, what's closed, and the order kept.
@MainActor
struct TeamsPageTidyTests {
    /// In the past: a date from the file that hasn't come yet is read as now.
    private let now = Date(timeIntervalSince1970: 1_750_000_000)

    private func scratch() throws -> (all: ClassicOrchestrators, store: ClassicOrchestratorStore, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("teams-tidy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = ClassicOrchestratorStore(file: folder.appendingPathComponent("orchestrators.json"))
        return (ClassicOrchestrators(store: store), store, folder)
    }

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "teams-tidy-" + UUID().uuidString)! }

    private func member(_ name: String, _ activity: VerticalTabAgentActivity = .ready, quiet hours: Double? = nil) -> TeamMember {
        TeamMember(id: UUID(), name: name, kind: .claude, activity: activity, quietSince: hours.map { now.addingTimeInterval(-$0 * 3600) })
    }

    private func team(_ name: String, _ members: [TeamMember] = [], active hours: Double) -> Team {
        Team(root: "/work/" + name.lowercased(), name: name, folder: name.lowercased(), isOpen: true, lastActive: now.addingTimeInterval(-hours * 3600), members: members)
    }

    /// Holds what a page reads, so a test can change it under the page.
    private final class World {
        var teams: [Team] = [], loose: [LooseFolder] = []
    }

    private final class Answers {
        var titles: [String] = [], details: [String] = [], buttons: [String] = []
        var yes: (() -> Void)?
        func ask(_ title: String, _ detail: String, _ button: String, _ act: @escaping () -> Void) {
            titles.append(title)
            details.append(detail)
            buttons.append(button)
            yes = act
        }
    }

    private func page(_ world: World, all: ClassicOrchestrators, defaults: UserDefaults? = nil) -> TeamsPageState {
        let now = now
        let state = TeamsPageState(all: all, defaults: defaults ?? self.defaults(), clock: { now }, read: { (world.teams, world.loose) })
        state.refresh()
        return state
    }

    @Test func whatIsIdleIsBehindOneClosedLineEach() throws {
        let (all, _, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let world = World(), fresh = member("fresh", quiet: 1), old = member("old", quiet: 48), older = member("older", .done, quiet: 72)
        world.teams = [team("Live", [member("a", .working)], active: 30), team("Quiet", [member("q", quiet: 60)], active: 50)]
        world.loose = [LooseFolder(root: "/work/web", name: "web", agents: [fresh, old]), LooseFolder(root: "/work/api", name: "api", agents: [older])]
        let state = page(world, all: all)
        #expect(state.shownTeams.map(\.name) == ["Live"] && state.idleTeams.map(\.name) == ["Quiet"])
        #expect(state.shownFolders.map(\.name) == ["web"] && state.idleFolders.flatMap(\.agents).map(\.name) == ["old", "older"])
        // Closed: one line for the idle teams, one for the idle sessions, and nothing of theirs to stop at or pick.
        let live = world.teams[0]
        #expect(state.rows == [.team(live.root), .member(live.members[0].id), .idleTeams, .folder("/work/web"), .member(fresh.id), .idleSessions])
        #expect(!state.order.contains(old.id))
        state.open(.idleSessions, true)
        #expect(state.rows.suffix(3) == [.idleSessions, .member(old.id), .member(older.id)])
        state.open(.idleTeams, true)
        #expect(state.rows.contains(.team("/work/quiet")))
        // The arrow keys open and close them like a folder.
        state.open(.idleTeams, false)
        state.cursor = .idleTeams
        #expect(state.key(.right) && state.isOpen(.idleTeams) && state.key(.left) && !state.isOpen(.idleTeams))
        #expect(state.key(.open) && state.isOpen(.idleTeams))
        // A page opened afresh has them closed again.
        #expect(!page(world, all: all).isOpen(.idleSessions))
        // A hidden folder's sessions aren't under Idle either: hiding still works as it did.
        state.hide("/work/api", true)
        #expect(state.idleFolders.map(\.name) == ["web"] && state.hiddenFolders.map(\.name) == ["api"])
    }

    @Test func aSearchLooksInsideWhatIsIdle() throws {
        let (all, _, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let world = World(), old = member("old-login", quiet: 48)
        world.teams = [team("Quiet", [member("q", quiet: 60)], active: 50)]
        world.loose = [LooseFolder(root: "/work/web", name: "web", agents: [old, member("other", quiet: 90)])]
        let state = page(world, all: all)
        state.search = "login"
        #expect(state.isOpen(.idleSessions) && state.rows == [.idleSessions, .member(old.id)])
        state.search = "quiet"
        #expect(state.rows.first == .idleTeams && state.rows.contains(.team("/work/quiet")))
    }

    @Test func somethingTodayBringsItBack() throws {
        let (all, _, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let world = World()
        world.teams = [team("Quiet", [member("q", quiet: 60)], active: 50)]
        let state = page(world, all: all)
        #expect(state.shownTeams.isEmpty && state.idleTeams.count == 1)
        world.teams[0].members[0] = member("q", .working)
        state.refresh()
        #expect(state.shownTeams.map(\.name) == ["Quiet"] && state.idleTeams.isEmpty && !state.rows.contains(.idleTeams))
    }

    @Test func closingIdleAsksAndClosesOnlyWhatIsStillIdle() throws {
        let (all, _, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let world = World(), ada = member("Ada", quiet: 30), bo = member("Bo", quiet: 40), cy = member("Cy", .working)
        world.teams = [team("Nova", [ada, bo, cy], active: 1)]
        let state = page(world, all: all), answers = Answers()
        var closed: [UUID] = []
        state.closeIdle(world.teams[0].members, in: "Nova's team", ask: answers.ask) { closed.append($0) }
        // Nothing is closed by asking.
        #expect(closed.isEmpty && answers.titles == ["Close the 2 idle tabs in Nova's team?"] && answers.buttons == ["Close 2 Tabs"])
        #expect(answers.details[0].contains("• Ada") && answers.details[0].contains("• Bo") && !answers.details[0].contains("Cy"))
        // Bo went back to work while the question was up: it stays open.
        world.teams[0].members[1] = TeamMember(id: bo.id, name: "Bo", kind: .claude, activity: .working)
        answers.yes?()
        #expect(closed == [ada.id])
        // With nothing idle there's no question, only a word.
        world.teams[0].members = [cy]
        state.refresh()
        state.closeIdle(world.teams[0].members, in: "Nova's team", ask: answers.ask) { closed.append($0) }
        #expect(answers.titles.count == 1 && state.notice == "Nothing idle to close in Nova's team.")
    }

    @Test func agentsWithoutATerminalGoAfterAWeekAndTheTeamStays() throws {
        let (_, store, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let ada = UUID(), bo = UUID(), day: TimeInterval = 86400
        store.save(["/tmp/web": .init(goal: "Ship", members: [.init(pane: ada.uuidString, role: "Coder", name: "Ada")]),
                    "/tmp/api": .init(members: [.init(pane: bo.uuidString, role: nil, name: "Bo")])])
        let all = ClassicOrchestrators(store: store)
        // Windows may still be coming back: nothing is noted yet.
        all.tidyMissing(now: now, settled: false)
        #expect(store.load()["/tmp/web"]?.members?.first?.missingSince == nil)
        all.tidyMissing(now: now.addingTimeInterval(100), settled: true)
        #expect(store.load()["/tmp/web"]?.members?.first?.missingSince == now.addingTimeInterval(100).timeIntervalSince1970)
        // The page shows when.
        let state = TeamsPageState(all: all, defaults: defaults())
        state.refresh()
        #expect(state.missing.count == 2 && state.missing.allSatisfy { $0.missingSince != nil })
        all.tidyMissing(now: now.addingTimeInterval(6 * day), settled: true)
        #expect(store.load()["/tmp/web"]?.members?.count == 1)
        all.tidyMissing(now: now.addingTimeInterval(8 * day), settled: true)
        let kept = store.load()
        // The team with a goal stays as it was; the one with nothing else stays by its name.
        #expect(kept["/tmp/web"]?.members == nil && kept["/tmp/web"]?.goal == "Ship")
        #expect(kept["/tmp/api"]?.members == nil && kept["/tmp/api"]?.name == "api manager")
    }

    @Test func anOpenTeamsMissingAgentsGoTheSameWay() throws {
        let (all, store, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let web = all.make(root: "/tmp/web", name: "Vega", from: nil, adopting: false), week: TimeInterval = 7 * 86400
        web.keepMissing([.init(pane: UUID().uuidString, role: "Tester", name: "Ada")])
        let noted = try #require(web.missing.first?.missingSince)
        web.tidyMissing(now: Date(timeIntervalSince1970: noted + week - 60))
        #expect(web.missing.count == 1)
        web.tidyMissing(now: Date(timeIntervalSince1970: noted + week))
        #expect(web.missing.isEmpty && store.load()["/tmp/web"]?.members == nil && store.load()["/tmp/web"]?.name == "Vega")
    }

    @Test func forgetAllForgetsEveryOneNow() throws {
        let (_, store, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        store.save(["/tmp/web": .init(goal: "Ship", members: [.init(pane: UUID().uuidString, role: nil, name: "Ada"), .init(pane: UUID().uuidString, role: nil, name: "Bo")]),
                    "/tmp/api": .init(members: [.init(pane: UUID().uuidString, role: nil, name: "Cy")])])
        let all = ClassicOrchestrators(store: store), state = TeamsPageState(all: all, defaults: defaults())
        state.refresh()
        #expect(state.missing.count == 3)
        state.forgetAllMissing()
        #expect(state.missing.isEmpty && store.load().values.allSatisfy { $0.members == nil } && store.load().count == 2)
    }

    @Test func theOrderInsideATeamIsYoursAndKept() throws {
        let (all, store, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let web = all.open(root: "/tmp/web", adopting: false), a = UUID(), b = UUID(), c = UUID()
        web.wire([a, b, c])
        let world = World()
        func read() {
            world.teams = [Team(root: "/tmp/web", name: "web", folder: "web", isOpen: true, lastActive: now,
                                members: web.team.members.map { TeamMember(id: $0.tile, name: "x", kind: .claude, activity: .ready) })]
        }
        read()
        let state = page(world, all: all)
        func saved() -> [String]? { store.load()["/tmp/web"]?.members?.map(\.pane) }
        #expect(state.canShift(member: c, by: -1) && !state.canShift(member: c, by: 1) && !state.canShift(member: a, by: -1))
        state.shift(member: c, by: -1)
        #expect(web.team.members.map(\.tile) == [a, c, b] && saved() == [a, c, b].map(\.uuidString))
        read()
        state.refresh()
        // By the keyboard: ⌥↓ on the row the arrows are on.
        state.cursor = .member(a)
        #expect(state.key(.moveDown) && web.team.members.map(\.tile) == [c, a, b])
        read()
        state.refresh()
        // Dropped on another: it takes that one's place.
        state.drop([b], on: c, in: "/tmp/web")
        #expect(web.team.members.map(\.tile) == [b, c, a] && saved() == [b, c, a].map(\.uuidString))
        // After a relaunch the team's agents are in that order.
        #expect(ClassicOrchestrators(store: store).record(root: "/tmp/web")?.members?.map(\.pane) == [b, c, a].map(\.uuidString))
    }

    @Test func severalMoveTogetherByTheKeyboardAndGoOutToUnassigned() throws {
        let (all, store, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let web = all.open(root: "/tmp/web", adopting: false), a = UUID(), b = UUID(), c = UUID(), d = UUID()
        web.wire([a, b, c, d])
        let world = World()
        func read() {
            world.teams = [Team(root: "/tmp/web", name: "web", folder: "web", isOpen: true, lastActive: now,
                                members: web.team.members.map { TeamMember(id: $0.tile, name: "x", kind: .claude, activity: .ready) })]
        }
        read()
        let state = page(world, all: all)
        // Two picked with ⌘, then ⌥↑ on one of them: both go up, in their order.
        state.selection.click(c, in: state.order)
        state.selection.click(d, command: true, in: state.order)
        state.cursor = .member(d)
        #expect(state.key(.moveUp) && web.team.members.map(\.tile) == [a, c, d, b])
        read()
        state.refresh()
        #expect(state.key(.moveUp) && web.team.members.map(\.tile) == [c, d, a, b])
        #expect(store.load()["/tmp/web"]?.members?.map(\.pane) == [c, d, a, b].map(\.uuidString))
        read()
        state.refresh()
        // Delete takes the picked one out of the team, to Unassigned: nothing is closed, the rest keep their order.
        state.selection.click(c, in: state.order)
        #expect(state.key(.remove) && web.team.members.map(\.tile) == [d, a, b] && web.leftOut == [c])
        read()
        state.refresh()
        // Several at once, as the menu's Unassigned does: it asks first, and a yes takes them all.
        let answers = Answers()
        state.remove([d, a], ask: answers.ask)
        #expect(answers.titles == ["Remove 2 agents from their teams?"] && web.team.members.map(\.tile) == [d, a, b])
        answers.yes?()
        #expect(web.team.members.map(\.tile) == [b] && web.leftOut == [c, d, a])
        #expect(store.load()["/tmp/web"]?.members?.map(\.pane) == [b.uuidString])
    }

    @Test func aDropFromAnotherTeamJoinsAtThatPlace() throws {
        let (all, _, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let web = all.open(root: "/tmp/web", adopting: false), api = all.open(root: "/tmp/api", adopting: false), a = UUID(), b = UUID(), x = UUID()
        web.wire([a, b])
        api.wire([x], role: "Reviewer")
        let world = World()
        world.teams = [web, api].map { open in
            Team(root: open.root, name: open.displayName, folder: open.root, isOpen: true, lastActive: now,
                 members: open.team.members.map { TeamMember(id: $0.tile, name: "x", kind: .claude, activity: .ready) })
        }
        let state = page(world, all: all)
        state.drop([x], on: b, in: "/tmp/web")
        #expect(web.team.members.map(\.tile) == [a, x, b] && web.role(of: x) == "Reviewer" && api.team.members.isEmpty)
    }

    @Test func theTeamsOrderByDragIsKept() throws {
        let (all, _, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let world = World(), kept = defaults()
        world.teams = [team("Ada", active: 1), team("Bo", active: 1), team("Cy", active: 1), team("Old", active: 99)]
        let state = page(world, all: all, defaults: kept)
        #expect(state.shownTeams.map(\.name) == ["Ada", "Bo", "Cy"])
        // Dragged down onto one, it goes below it; dragged up, above.
        state.drop(team: "/work/ada", on: "/work/cy")
        #expect(state.shownTeams.map(\.name) == ["Bo", "Cy", "Ada"])
        state.drop(team: "/work/ada", on: "/work/bo")
        #expect(state.shownTeams.map(\.name) == ["Ada", "Bo", "Cy"])
        // One place at a time, among the teams it's listed with: the idle one isn't in the way.
        #expect(!state.canShift("/work/cy", by: 1) && state.canShift("/work/cy", by: -1))
        state.cursor = .team("/work/cy")
        #expect(state.key(.moveUp) && state.shownTeams.map(\.name) == ["Ada", "Cy", "Bo"])
        #expect(page(world, all: all, defaults: kept).shownTeams.map(\.name) == ["Ada", "Cy", "Bo"])
    }

    @Test func doingSomethingWithATeamIsRemembered() throws {
        let (all, store, folder) = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let long = now.addingTimeInterval(-90 * 86400).timeIntervalSince1970
        store.save(["/tmp/web": .init(goal: "Ship", name: "Vega", active: long)])
        let again = ClassicOrchestrators(store: store), web = again.open(root: "/tmp/web", adopting: false)
        // Opening it is not doing something: it's as old as it was.
        #expect(web.lastActive.timeIntervalSince1970 == long)
        web.setGoal("Ship it", for: web.id)
        #expect(web.lastActive.timeIntervalSince1970 > long && (store.load()["/tmp/web"]?.active ?? 0) > long)
        _ = all
    }
}
