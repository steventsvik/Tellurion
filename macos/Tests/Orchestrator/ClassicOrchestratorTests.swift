import Foundation
import Testing
@testable import Ghostty

private func scratchFile() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orchestrators-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent("orchestrators.json")
}

/// The sidebar's one line about an orchestrator.
struct OrchestratorStatusTests {
    @Test func beforeAnyCommandItIsIdle() {
        let status = OrchestratorStatus()
        #expect(status.line == "Idle")
        #expect(status.tone == .idle)
    }

    @Test func whileItRunsItSaysTheTurnAndWhoIsWorking() {
        var status = OrchestratorStatus(running: true, turn: 3, limit: 12, working: 2, wired: 3)
        #expect(status.line == "Turn 3 of 12 · 2 working")
        #expect(status.tone == .working)
        status.busy = true
        #expect(status.line == "Turn 3 of 12 · thinking")
        status.busy = false
        status.working = 0
        #expect(status.line == "Turn 3 of 12 · waiting")
        status.turn = 0
        #expect(status.line == "Turn 1 of 12 · waiting")
    }

    @Test func aPermissionPromptPutsYouFirst() {
        var status = OrchestratorStatus(running: true, turn: 2, limit: 12, working: 1, needPermission: ["Ada"], wired: 3)
        #expect(status.line == "Waiting on you: Ada needs permission")
        #expect(status.tone == .needsYou)
        status.needPermission = ["Ada", "Otto"]
        #expect(status.line == "Waiting on you: Ada and Otto need permission")
        status.needPermission = ["Ada", "Otto", "Cy"]
        #expect(status.line == "Waiting on you: 3 agents need permission")
    }

    @Test func afterwardsItSaysHowItEnded() {
        #expect(OrchestratorStatus(ending: .stopped).line == "Stopped")
        #expect(OrchestratorStatus(ending: .stopped).tone == .stopped)
        #expect(OrchestratorStatus(ending: .done).line == "Done")
        // Not running: a wired agent's own prompt is on its card, not here.
        #expect(OrchestratorStatus(needPermission: ["Ada"], ending: .stopped).line == "Stopped")
    }
}

/// A project's classic orchestrator: one per project root, what's kept between launches, and
/// wires that go when their panes do.
struct ClassicOrchestratorTests {
    @Test func thereIsOneOrchestratorPerProjectRoot() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        let web = orchestrators.open(root: "/tmp/web")
        let api = orchestrators.open(root: "/tmp/api")
        #expect(web !== api)
        #expect(orchestrators.open(root: "/tmp/web") === web)
        #expect(orchestrators.orchestrator(root: "/tmp/api") === api)
        #expect(orchestrators.orchestrator(root: "/tmp/other") == nil)
        #expect(orchestrators.list.count == 2)
        #expect(web.projectName == "web")
        // Each has its own goal and limit.
        web.setGoal("Ship the form", for: web.id)
        api.setTurns(20)
        #expect(web.team.goal == "Ship the form")
        #expect(api.team.goal == nil)
        #expect(web.brain.limit == OrchestratorTeams.turns)
        #expect(api.brain.limit == 20)
    }

    @Test func goalRolesLimitAndEngineSurviveARelaunch() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let ada = UUID(), otto = UUID()
        do {
            let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
            let web = orchestrators.open(root: "/tmp/web")
            web.setGoal("Ship the form", for: web.id)
            web.wire([ada, otto])
            web.setRole("  Reviewer ", for: otto)
            web.setTurns(20)
            web.setEngine(.codex)
            #expect(orchestrators.wired == [ada, otto])
        }
        let relaunched = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        let record = try #require(relaunched.record(root: "/tmp/web"))
        #expect(record.goal == "Ship the form")
        #expect(record.turns == 20)
        #expect(record.engine == "codex")
        #expect(record.members == [.init(pane: ada.uuidString, role: nil), .init(pane: otto.uuidString, role: "Reviewer")])
        #expect(relaunched.list.isEmpty)

        let web = relaunched.open(root: "/tmp/web")
        #expect(web.team.goal == "Ship the form")
        #expect(web.brain.limit == 20)
        #expect(web.brain.preferredEngine == .codex)
        // It comes back stopped, with nothing in its log, whatever it was doing.
        #expect(!web.brain.running)
        #expect(!web.brain.busy)
        #expect(web.brain.log.isEmpty)
        #expect(web.status.line == "Idle")
        #expect(relaunched.record(root: "/tmp/api") == nil)
    }

    @Test func theDefaultLimitAndNoRoleAreNotWrittenDown() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        let web = orchestrators.open(root: "/tmp/web")
        web.setTurns(20)
        web.setTurns(OrchestratorTeams.turns)
        let pane = UUID()
        web.wire([pane], role: "Coder")
        web.setRole("", for: pane)
        #expect(web.record.turns == nil)
        #expect(web.record.members == [.init(pane: pane.uuidString, role: nil)])
        #expect(web.record.engine == nil)
    }

    @Test func anUnreadableFileIsSetAsideAndStartsEmpty() throws {
        let file = try scratchFile()
        let folder = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("{ not json".utf8).write(to: file)
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        #expect(orchestrators.record(root: "/tmp/web") == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.contains { $0.hasPrefix("orchestrators.json.unreadable-") })
        #expect(!names.contains("orchestrators.json"))
        // Saving again is safe: the damaged file was kept beside it.
        let web = orchestrators.open(root: "/tmp/web")
        web.setGoal("Start over", for: web.id)
        #expect(ClassicOrchestratorStore(file: file).load()["/tmp/web"]?.goal == "Start over")
    }

    @Test func aMissingFileIsJustEmpty() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(ClassicOrchestratorStore(file: file).load().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).isEmpty)
    }

    @Test func whatTheFileSaysIsCheckedBeforeItIsUsed() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let pane = UUID()
        let json = """
        {"projects": {"/tmp/web": {"goal": "  Ship it  ", "turns": 9000, "engine": "rm -rf", "members": [
          {"pane": "\(pane.uuidString)", "role": "  Reviewer "}, {"pane": "\(pane.uuidString)"}, {"pane": "not an id", "role": "x"}]},
          "/tmp/empty": {"goal": "   "}}}
        """
        try Data(json.utf8).write(to: file)
        let records = ClassicOrchestratorStore(file: file).load()
        let web = try #require(records["/tmp/web"])
        #expect(web.goal == "Ship it")
        #expect(web.turns == nil)
        #expect(web.engine == nil)
        #expect(web.members == [.init(pane: pane.uuidString, role: "Reviewer")])
        #expect(records["/tmp/empty"] == nil)
    }

    @Test func wiringIsOncePerPaneAndRolesCanChange() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        let web = orchestrators.open(root: "/tmp/web")
        let ada = UUID()
        web.wire([ada], role: "Coder")
        web.wire([ada], role: "Reviewer")
        #expect(web.team.members.count == 1)
        #expect(web.role(of: ada) == "Coder")
        web.setRole("Tester", for: ada)
        #expect(web.role(of: ada) == "Tester")
        #expect(orchestrators.orchestrator(wiring: ada) === web)
        web.unwire(ada)
        #expect(!web.isWired(ada))
        #expect(orchestrators.wired.isEmpty)
        #expect(orchestrators.orchestrator(wiring: ada) == nil)
    }

    @Test func aClosedPanesWireGoesWithIt() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        let web = orchestrators.open(root: "/tmp/web")
        let api = orchestrators.open(root: "/tmp/api")
        let ada = UUID(), otto = UUID(), cy = UUID()
        web.wire([ada, otto], role: "Coder")
        api.wire([cy])
        #expect(orchestrators.wired == [ada, otto, cy])
        // Otto's tab closed.
        for orchestrator in orchestrators.list { orchestrator.prune(keeping: [ada, cy]) }
        #expect(web.team.members.map(\.tile) == [ada])
        #expect(api.team.members.map(\.tile) == [cy])
        #expect(orchestrators.wired == [ada, cy])
        #expect(ClassicOrchestratorStore(file: file).load()["/tmp/web"]?.members == [.init(pane: ada.uuidString, role: "Coder")])
        // A pane with no terminal behind it is never an agent to message.
        #expect(web.orchestratorAgents(web.id).isEmpty)
        #expect(web.mentionable().isEmpty)
    }

    @Test func itAnswersOnlyForItself() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        let web = orchestrators.open(root: "/tmp/web")
        #expect(web.orchestrator(web.id) == web.team)
        #expect(web.ensureTeam(web.id) != nil)
        #expect(web.orchestrator(UUID()) == nil)
        #expect(web.ensureTeam(UUID()) == nil)
        #expect(web.orchestratorPlace == .tabs)
        #expect(!web.isPaused(UUID()))
        // Nothing from a reply is typed anywhere when nothing is wired.
        #expect(web.performOrchestration(OrchestratorAction(type: "broadcast", text: "hello"), for: web.id, handles: [:]) == nil)
    }

    @Test func mentionsTakeTheLongestNameFirst() {
        let ada = UUID(), ada2 = UUID(), otto = UUID()
        let labels = [(pane: ada, label: "Ada"), (pane: ada2, label: "Ada 2"), (pane: otto, label: "Otto")]
        let one = ClassicOrchestrator.mentions(in: "@Ada 2 run the tests", labels: labels)
        #expect(one.panes == [ada2])
        #expect(one.rest == "run the tests")
        let two = ClassicOrchestrator.mentions(in: "@otto and @Ada stop", labels: labels)
        #expect(Set(two.panes) == [ada, otto])
        #expect(two.rest == "and  stop")
        let none = ClassicOrchestrator.mentions(in: "ship the form", labels: labels)
        #expect(none.panes.isEmpty)
        #expect(none.rest == "ship the form")
    }

    @Test func agentsAlreadyInTheProjectAreItsAgents() {
        let here = UUID(), shell = UUID(), elsewhere = UUID(), taken = UUID(), removed = UUID()
        let panes = [
            ClassicOrchestrators.AdoptablePane(id: here, root: "/work/app", isAgent: true),
            ClassicOrchestrators.AdoptablePane(id: shell, root: "/work/app", isAgent: false),
            ClassicOrchestrators.AdoptablePane(id: elsewhere, root: "/work/other", isAgent: true),
            ClassicOrchestrators.AdoptablePane(id: taken, root: "/work/app", isAgent: true),
            ClassicOrchestrators.AdoptablePane(id: removed, root: "/work/app", isAgent: true),
        ]
        let adopted = ClassicOrchestrators.adoptable(panes, root: "/work/app", wired: [taken], leftOut: [removed])
        // Not a plain terminal, another project's agent, one already wired, or one you took off.
        #expect(adopted == [here])
    }

    @Test func anAgentYouUnwiredStaysOutUntilYouWireItAgain() {
        let orchestrator = ClassicOrchestrator(root: "/work/app")
        let pane = UUID()
        orchestrator.wire([pane])
        #expect(orchestrator.leftOut.isEmpty)
        orchestrator.unwire(pane)
        #expect(orchestrator.leftOut == [pane])
        orchestrator.wire([pane])
        #expect(orchestrator.leftOut.isEmpty)
    }
}

/// Taking an orchestrator away: whatever its folder, and whether or not its terminals are there.
struct OrchestratorRemovalTests {
    @Test func theHomeFoldersIsRemovedForGood() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let home = NSHomeDirectory()
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        let atHome = orchestrators.open(root: home), web = orchestrators.open(root: "/tmp/web")
        let ada = UUID(), cy = UUID()
        atHome.wire([ada, UUID(), UUID()])
        atHome.setGoal("Tidy up", for: atHome.id)
        web.wire([cy])
        orchestrators.remove(root: home)
        #expect(!orchestrators.has(root: home) && orchestrators.orchestrator(root: home) == nil)
        #expect(orchestrators.orchestrator(wiring: ada) == nil)
        // The other project's is as it was.
        #expect(orchestrators.wired == [cy] && orchestrators.orchestrator(root: "/tmp/web") === web)
        #expect(Set(ClassicOrchestratorStore(file: file).load().keys) == ["/tmp/web"])
        // What the removed one still hears doesn't bring it back.
        atHome.setGoal("Tidy up again", for: atHome.id)
        atHome.orchestratorRun(UUID(), for: atHome.id)
        #expect(!orchestrators.has(root: home) && atHome.ensureTeam(atHome.id) == nil)
        #expect(ClassicOrchestratorStore(file: file).load()[home] == nil)
    }

    @Test(arguments: [NSHomeDirectory(), "/", "/tmp/just a folder"])
    func oneWithNoTerminalsLeftIsRemovedToo(root: String) throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // Two in the file and not open: one names terminals that are gone, one names none.
        ClassicOrchestratorStore(file: file).save([
            root: ClassicOrchestratorRecord(goal: "Old", members: [.init(pane: UUID().uuidString, role: nil)]),
            "/tmp/other": ClassicOrchestratorRecord(engine: "claude"),
        ])
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
        #expect(orchestrators.list.isEmpty && orchestrators.has(root: root) && orchestrators.has(root: "/tmp/other"))
        // With no tab open in either, the page still lists both, each with one to remove.
        let listed = OrchestratorProject.list(orchestrators, open: ["/tmp/tab"], including: nil)
        #expect(Set(listed.filter(\.hasOrchestrator).map(\.root)) == [root, "/tmp/other"] && listed.count == 3)
        #expect(listed.filter(\.hasOrchestrator).allSatisfy { $0.line == "Saved, no terminals open" })
        // Listing them opened neither.
        #expect(orchestrators.list.isEmpty)
        #expect(OrchestratorProject.list(orchestrators, open: [root], including: nil).first { $0.root == root }?.line == "Saved, not open")
        #expect(listed.first { $0.root == "/tmp/tab" }?.line == "No orchestrator yet")
        orchestrators.remove(root: root)
        #expect(!OrchestratorProject.list(orchestrators, open: [], including: nil).contains { $0.root == root })
        #expect(Set(ClassicOrchestratorStore(file: file).load().keys) == ["/tmp/other"])
        // Opened, with no agents: removed the same way.
        orchestrators.open(root: "/tmp/other")
        orchestrators.remove(root: "/tmp/other")
        #expect(orchestrators.list.isEmpty)
        #expect(ClassicOrchestrators(store: ClassicOrchestratorStore(file: file)).has(root: "/tmp/other") == false)
    }

    @Test func everyAgentCanBeLetGoAndStaysOutAfterARelaunch() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let home = NSHomeDirectory()
        let panes = (0..<8).map { _ in UUID() }
        do {
            let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file))
            let atHome = orchestrators.open(root: home)
            atHome.wire(panes)
            for pane in panes { atHome.unwire(pane) }
            #expect(atHome.team.members.isEmpty && orchestrators.wired.isEmpty)
        }
        let atHome = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file)).open(root: home)
        #expect(atHome.leftOut == Set(panes))
        let there = panes.map { ClassicOrchestrators.AdoptablePane(id: $0, root: home, isAgent: true) }
        #expect(ClassicOrchestrators.adoptable(there, root: home, wired: [], leftOut: atHome.leftOut).isEmpty)
        // Windows still coming back don't bring one in again; closed for good, it's forgotten.
        let closing = UUID()
        atHome.wire([closing])
        atHome.prune(keeping: [], settled: false)
        #expect(atHome.leftOut == Set(panes))
        atHome.wire([closing])
        atHome.prune(keeping: [panes[0]])
        #expect(atHome.leftOut == [panes[0]])
        // Also when no managed one closed with it.
        atHome.prune(keeping: [])
        #expect(atHome.leftOut.isEmpty)
    }

    @Test func whatWasLeftOutIsCheckedAsItIsRead() {
        let pane = UUID()
        let record = ClassicOrchestratorRecord(leftOut: ["not an id", pane.uuidString, pane.uuidString.lowercased()]).checked
        #expect(record.leftOut == [pane.uuidString] && !record.isEmpty)
        #expect(ClassicOrchestratorRecord(leftOut: ["nope"]).checked.isEmpty)
        let many = (0..<250).map { _ in UUID().uuidString }
        #expect(ClassicOrchestratorRecord(leftOut: many).checked.leftOut == Array(many.suffix(200)))
    }

    @Test func theQuestionSaysTheAgentsStay() {
        #expect(OrchestratorRemoval.explanation(wired: 0).hasPrefix("No terminal is closed."))
        #expect(OrchestratorRemoval.explanation(wired: 1).hasPrefix("Its agent keeps running"))
        #expect(OrchestratorRemoval.explanation(wired: 8).hasPrefix("Its 8 agents keep running"))
    }
}

/// After an update's restart, an orchestrator that was working carries on by itself.
struct OrchestratorAfterUpdateTests {
    /// A project's record naming `run`, and that run on disk as `write` leaves it.
    private func setUp(_ write: (OrchestratorJournal, OrchestratorRun.Header) -> Void) throws -> (ClassicOrchestrators, String, UUID, URL) {
        let file = try scratchFile()
        let root = "/tmp/after-update-\(UUID().uuidString)"
        let header = OrchestratorRun.Header(id: UUID(), goal: "Ship the login fix", project: root, engine: "claude", model: nil, started: Date())
        let journal = OrchestratorJournal(header)
        journal.add(.init(at: header.started, turn: 0, kind: "user", text: "Ship the login fix"))
        journal.add(.init(turn: 1, started: header.started, seconds: 2))
        write(journal, header)
        OrchestratorJournal.flush()
        ClassicOrchestratorStore(file: file).save([root: ClassicOrchestratorRecord(goal: header.goal, run: header.id.uuidString)])
        return (ClassicOrchestrators(store: ClassicOrchestratorStore(file: file)), root, header.id, file)
    }

    private func tidy(_ file: URL, _ run: UUID) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        try? FileManager.default.removeItem(at: OrchestratorJournal.file(for: run))
    }

    @Test @MainActor func aRunCutShortByTheUpdateCarriesOnByItself() async throws {
        let (orchestrators, root, run, file) = try setUp { _, _ in }
        defer { tidy(file, run) }
        // Long enough in all for a busy machine to read the run back: it gives up after 60 tries.
        ClassicOrchestrators.carryOnPause = 0.5
        let brain = orchestrators.open(root: root).brain
        brain.canned = [OrchestratorReply(say: "Everything was already in.", actions: [], done: true)]
        orchestrators.carryOnAfterUpdate(root: root, run: run.uuidString)
        for _ in 0..<400 where brain.ending != .done { try? await Task.sleep(nanoseconds: 100_000_000) }
        #expect(brain.ending == .done && brain.turn == 2 && brain.record?.id == run)
        #expect(brain.log.contains { $0.text == "Tellurion restarted for an update." })
        #expect(brain.lastBody?.contains("You were cut off") == true)
        #expect(orchestrators.workingRuns.isEmpty)
    }

    @Test @MainActor func aRunYouStoppedStaysStopped() async throws {
        let (orchestrators, root, run, file) = try setUp { journal, _ in journal.end(.stopped) }
        defer { tidy(file, run) }
        ClassicOrchestrators.carryOnPause = 0.5
        let brain = orchestrators.open(root: root).brain
        brain.canned = [OrchestratorReply(say: "Off again.", actions: [], done: true)]
        orchestrators.carryOnAfterUpdate(root: root, run: run.uuidString)
        for _ in 0..<300 where brain.record == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        // Past the next try, which is when it would have carried on.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(brain.record?.id == run && brain.ending == .stopped && brain.turn == 1 && !brain.running)
        #expect(brain.canned.count == 1)
    }

    @Test @MainActor func aRunTheProjectDoesNotNameIsLeftAlone() async throws {
        let (orchestrators, root, run, file) = try setUp { _, _ in }
        defer { tidy(file, run) }
        // The note asks for some other run: nothing is even opened for it.
        orchestrators.carryOnAfterUpdate(root: root, run: UUID().uuidString)
        orchestrators.carryOnAfterUpdate(root: "/tmp/not-a-project", run: run.uuidString)
        #expect(orchestrators.orchestrator(root: root) == nil && orchestrators.list.isEmpty)
    }
}

/// The settings you chose last are what the next orchestrator starts with.
struct OrchestratorLastChoicesTests {
    @Test func aProjectWithNoneOfItsOwnStartsWithWhatYouChoseLast() throws {
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let suite = "orchestrator-choices-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file), choices: defaults)
        #expect(orchestrators.lastChoices == nil)
        let web = orchestrators.open(root: "/tmp/web")
        web.setControls { $0.setModel("claude-mythos-5-2", for: .claude); $0.reviewsPlan = true }
        web.setTurns(20)
        web.setEngine(.claude)
        web.wire([UUID()])

        // Another project, and another launch: the same settings, and none of web's wires or goal.
        orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file), choices: defaults)
        let api = orchestrators.open(root: "/tmp/api")
        #expect(api.team.controls?.model(for: .claude) == "claude-mythos-5-2" && api.team.controls?.reviewsPlan == true)
        #expect(api.team.turns == 20 && api.record.engine == "claude" && api.team.members.isEmpty && api.team.goal == nil)
        // Web kept its own across the launch.
        #expect(orchestrators.open(root: "/tmp/web").team.controls?.model(for: .claude) == "claude-mythos-5-2")

        // Changed again, here: that's what the next one starts with, and web keeps what it had.
        api.setControls { $0.setModel("opus", for: .claude); $0.reviewsPlan = nil }
        #expect(orchestrators.open(root: "/tmp/docs").team.controls?.model(for: .claude) == "opus")
        #expect(orchestrators.open(root: "/tmp/docs").team.controls?.reviewsPlan == nil)
        #expect(orchestrators.open(root: "/tmp/web").team.controls?.reviewsPlan == true)
    }

    @Test func whatIsKeptIsCheckedWhenItIsRead() throws {
        let suite = "orchestrator-choices-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = try scratchFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        defaults.set(Data(#"{"turns":999,"engine":"rm -rf","controls":{"models":{"claude":"--dangerous"}},"goal":"planted"}"#.utf8),
                     forKey: ClassicOrchestrators.lastChoicesKey)
        let orchestrators = ClassicOrchestrators(store: ClassicOrchestratorStore(file: file), choices: defaults)
        let started = orchestrators.open(root: "/tmp/web")
        #expect(started.team.turns == nil && started.record.engine == nil && started.team.controls == nil && started.team.goal == nil)
        // Its own settings win over the last ones.
        let own = ClassicOrchestratorRecord(turns: 8)
        let last = ClassicOrchestratorRecord(turns: 20, engine: "codex")
        #expect(ClassicOrchestrators.starting(own, last: last)?.turns == 8)
        #expect(ClassicOrchestrators.starting(own, last: last)?.engine == "codex")
        #expect(ClassicOrchestrators.starting(nil, last: nil) == nil)
    }
}
