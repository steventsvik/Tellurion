import Foundation
import Testing
@testable import Ghostty

/// An orchestrator's controls: the model its brain runs on, and what it may start by itself.
/// One at a time: a test here switches `OrchestratorModels.hasMythos`, which the menu tests read.
@Suite(.serialized)
struct OrchestratorControlsTests {
    private let installed = ["claude", "codex", "gemini"]
    private var all: [String] { installed + [OrchestratorControls.shell] }

    // MARK: The model

    @Test func aModelIsKeptPerEngine() {
        var controls = OrchestratorControls()
        controls.setModel("opus", for: .claude)
        controls.setModel("gpt-6.2-sol", for: .codex)
        #expect(controls.model(for: .claude) == "opus")
        #expect(controls.model(for: .codex) == "gpt-6.2-sol")
        controls.setModel(nil, for: .claude)
        #expect(controls.model(for: .claude) == nil)
        #expect(controls.model(for: .codex) == "gpt-6.2-sol")
        controls.setModel("  ", for: .codex)
        #expect(controls.isEmpty)
    }

    @Test func aModelsNameIsNeverAnOption() {
        for name in ["sonnet", "claude-opus-4-5[1m]", "gpt-6.2-sol", "openrouter/some:model", "o3"] {
            #expect(OrchestratorControls.isModelName(name), "\(name)")
        }
        for name in ["", "--dangerously-skip-permissions", "-m", "a b", "a;b", "$(id)", "é", "a\nb", String(repeating: "a", count: 81)] {
            #expect(!OrchestratorControls.isModelName(name), "\(name)")
        }
        var controls = OrchestratorControls()
        controls.setModel("--sandbox", for: .codex)
        #expect(controls.model(for: .codex) == nil)
        // One written into the file by something else isn't used either.
        controls.models = ["codex": "--sandbox danger-full-access", "claude": "opus"]
        #expect(controls.model(for: .codex) == nil)
        #expect(controls.model(for: .claude) == "opus")
        #expect(controls.checked.models == ["claude": "opus"])
    }

    @Test func theModelGoesOnTheCommandLine() {
        let usual = HeadlessAgent.arguments(.claude, instructions: "i", schema: "{}", session: nil)
        #expect(usual[usual.firstIndex(of: "--model")! + 1] == "sonnet")
        let opus = HeadlessAgent.arguments(.claude, instructions: "i", schema: "{}", session: "s", model: "opus")
        #expect(opus[opus.firstIndex(of: "--model")! + 1] == "opus")

        #expect(!HeadlessAgent.arguments(.codex, instructions: "i", schema: "{}", session: nil).contains("--model"))
        let fresh = HeadlessAgent.arguments(.codex, instructions: "i", schema: "{}", session: nil, model: "gpt-6.2-sol")
        #expect(fresh.first == "exec")
        #expect(fresh[fresh.firstIndex(of: "--model")! + 1] == "gpt-6.2-sol")
        // Before the "--": after it everything is the session and the prompt.
        #expect(fresh.firstIndex(of: "--model")! < fresh.firstIndex(of: "--")!)
        let resumed = HeadlessAgent.arguments(.codex, instructions: "i", schema: "{}", session: "thread", model: "gpt-6.2-sol")
        #expect(resumed.first == "exec")
        #expect(resumed.firstIndex(of: "--model")! < resumed.firstIndex(of: "resume")!)
        #expect(Array(resumed.suffix(2)) == ["thread", "-"])
    }

    @Test func codexsOwnListIsRead() {
        let json = """
        {"models": [
          {"slug": "gpt-6.2-sol", "display_name": "GPT-6.2-Sol", "visibility": "list"},
          {"slug": "hidden-one", "display_name": "Hidden", "visibility": "hide"},
          {"slug": "gpt-6.2-sol", "display_name": "Twice", "visibility": "list"},
          {"slug": "--bad", "display_name": "Bad", "visibility": "list"},
          {"slug": "plain", "visibility": "list"},
          {"display_name": "No slug"}
        ]}
        """
        let choices = OrchestratorModels.codex(from: Data(json.utf8))
        #expect(choices.map(\.name) == ["gpt-6.2-sol", "plain"])
        #expect(choices.map(\.title) == ["GPT-6.2-Sol", "plain"])
        #expect(OrchestratorModels.codex(from: Data("not json".utf8)).isEmpty)
        #expect(OrchestratorModels.codex(from: Data("[1, 2]".utf8)).isEmpty)
        #expect(OrchestratorModels.codex(from: Data("{\"models\": \"x\"}".utf8)).isEmpty)
    }

    @Test func theMenuShowsWhatIsInUse() {
        let claude = OrchestratorModels.options(for: .claude, codex: [], chosen: nil)
        #expect(claude.map(\.title) == ["Sonnet", "Opus", "Fable", "Haiku"])
        #expect(claude.filter(\.isOn).map(\.title) == ["Sonnet"])
        // Sonnet is the usual one: choosing it stores nothing.
        #expect(claude[0].model == nil)
        #expect(claude[1].model == "opus")

        let typed = OrchestratorModels.options(for: .claude, codex: [], chosen: "claude-opus-4-5")
        #expect(typed.last?.title == "claude-opus-4-5")
        #expect(typed.filter(\.isOn).count == 1)
        #expect(typed.last?.isOn == true)

        let listed = [OrchestratorModels.Choice(name: "gpt-6.2-sol", title: "GPT-6.2-Sol")]
        let codex = OrchestratorModels.options(for: .codex, codex: listed, chosen: nil)
        #expect(codex.map(\.title) == ["Codex's Own Model", "GPT-6.2-Sol"])
        #expect(codex[0].isOn && codex[0].model == nil)
        #expect(OrchestratorModels.options(for: .codex, codex: listed, chosen: "gpt-6.2-sol")[1].isOn)
        // With no list at all (Codex never ran, or keeps none), there's still its own model and Other.
        #expect(OrchestratorModels.options(for: .codex, codex: [], chosen: nil).count == 1)

        #expect(OrchestratorModels.title(nil, engine: .claude, codex: []) == "Sonnet")
        #expect(OrchestratorModels.title("gpt-6.2-sol", engine: .codex, codex: listed) == "GPT-6.2-Sol")
        #expect(OrchestratorModels.title("mine", engine: .codex, codex: listed) == "mine")
    }

    // MARK: What it may start

    @Test func withNothingSetItMayStartAnything() {
        let controls = OrchestratorControls()
        #expect(all.allSatisfy(controls.mayStart))
        #expect(controls.usualStart == "claude")
        #expect(OrchestratorControls.startLine(installed: installed, controls: nil) == "Installed agents: claude, codex, gemini.")
        #expect(OrchestratorControls.startLine(installed: [], controls: controls) == "Installed agents: none found.")
    }

    @Test func turningOneOffLeavesTheOthers() {
        var controls = OrchestratorControls()
        controls.setMayStart(false, "codex", among: all)
        #expect(controls.starts == ["claude", "gemini", "shell"])
        #expect(!controls.mayStart("codex"))
        #expect(controls.mayStart("claude"))
        #expect(OrchestratorControls.startLine(installed: installed, controls: controls)
                == "You may start only: claude, gemini, shell. That's the user's choice; a spawn of anything else is refused.")
        // Back on: no list is kept, so an agent installed later is allowed too.
        controls.setMayStart(true, "codex", among: all)
        #expect(controls.starts == nil)
        #expect(controls.isEmpty)
    }

    @Test func onlyOneMakersAgents() {
        var controls = OrchestratorControls()
        for name in ["claude", "gemini", "shell"] { controls.setMayStart(false, name, among: all) }
        #expect(controls.starts == ["codex"])
        #expect(controls.usualStart == "codex")
        #expect(OrchestratorControls.startLine(installed: installed, controls: controls).hasPrefix("You may start only: codex."))
        // Allowed but not installed isn't offered.
        #expect(OrchestratorControls.startLine(installed: ["claude"], controls: controls)
                == "The user has turned off starting agents here: don't spawn, work with the wired ones.")
    }

    @Test func everythingOffMeansNoSpawns() {
        var controls = OrchestratorControls()
        for name in all { controls.setMayStart(false, name, among: all) }
        #expect(controls.starts == [])
        #expect(!controls.isEmpty)
        #expect(controls.usualStart == nil)
        #expect(OrchestratorControls.startLine(installed: installed, controls: controls)
                == "The user has turned off starting agents here: don't spawn, work with the wired ones.")
    }

    @Test func whatIsKeptIsChecked() {
        let controls = OrchestratorControls(models: ["claude": "opus", "gpt": "x", "codex": "a b"],
                                            starts: ["shell", "rm -rf", "codex", "codex"])
        #expect(controls.checked == OrchestratorControls(models: ["claude": "opus"], starts: ["codex", "shell"]))
        #expect(OrchestratorControls(models: [:], starts: nil).checked.isEmpty)
    }

    @Test func aProjectsRecordKeepsThem() throws {
        var record = ClassicOrchestratorRecord()
        #expect(record.isEmpty)
        record.controls = OrchestratorControls(models: ["codex": "gpt-6.2-sol"], starts: ["claude"])
        #expect(!record.isEmpty)
        let back = try JSONDecoder().decode(ClassicOrchestratorRecord.self, from: JSONEncoder().encode(record.checked))
        #expect(back.controls == record.controls)
        // A record from before has none, and one with nothing usable in it keeps none.
        let before = try JSONDecoder().decode(ClassicOrchestratorRecord.self, from: Data("{\"goal\": \"Ship\"}".utf8))
        #expect(before.controls == nil)
        record.controls = OrchestratorControls(models: ["codex": "--x"], starts: nil)
        #expect(record.checked.controls == nil)
        // A team saved before controls existed has no such key, and reads as it did; one with controls keeps them.
        var team = OrchestratorTeam(id: UUID())
        let plain = try JSONEncoder().encode(team)
        #expect(!String(decoding: plain, as: UTF8.self).contains("controls"))
        #expect(try JSONDecoder().decode(OrchestratorTeam.self, from: plain) == team)
        team.controls = OrchestratorControls(models: ["claude": "opus"], starts: ["codex", "shell"])
        #expect(try JSONDecoder().decode(OrchestratorTeam.self, from: JSONEncoder().encode(team)) == team)
    }

    // MARK: Spawns

    private func restricted(_ starts: [String]) -> FakeOrchestratorHost {
        let host = FakeOrchestratorHost()
        host.team.controls = OrchestratorControls(starts: starts)
        return host
    }

    @Test func aSpawnOfSomethingNotAllowedIsRefused() {
        let host = restricted(["claude"])
        let said = host.performOrchestration(OrchestratorAction(type: "spawn", agent: "codex", role: "Reviewer"), for: host.id, handles: [:])
        #expect(said == "Not started: this orchestrator may not start Codex (see its controls)")
        #expect(host.spawned.isEmpty)
        // By its kind's name too, and whatever the case.
        #expect(host.performOrchestration(OrchestratorAction(type: "spawn", agent: "Cursor"), for: host.id, handles: [:])?
            .hasPrefix("Not started") == true)
        #expect(host.performOrchestration(OrchestratorAction(type: "spawn", agent: "shell"), for: host.id, handles: [:])
                == "Not started: this orchestrator may not start plain terminals (see its controls)")
        #expect(host.spawned.isEmpty)
        #expect(host.performOrchestration(OrchestratorAction(type: "spawn", agent: "claude"), for: host.id, handles: [:]) == "Started Claude Code")
        #expect(host.spawned.map(\.agent) == ["claude"])
    }

    @Test func aSpawnThatNamesNoAgentStartsAnAllowedOne() {
        let host = restricted(["codex", "shell"])
        #expect(host.performOrchestration(OrchestratorAction(type: "spawn", role: "Coder"), for: host.id, handles: [:]) == "Started Codex · Coder")
        #expect(host.spawned.map(\.agent) == ["codex"])
        let open = FakeOrchestratorHost()
        #expect(open.performOrchestration(OrchestratorAction(type: "spawn"), for: open.id, handles: [:]) == "Started Claude Code")
        let none = restricted([])
        #expect(none.performOrchestration(OrchestratorAction(type: "spawn"), for: none.id, handles: [:])
                == "Not started: this orchestrator may not start agents (see its controls)")
        #expect(none.spawned.isEmpty)
    }

    @Test func nothingElseIsHeldBack() {
        let host = restricted([])
        let ada = host.wire("Ada")
        #expect(host.spawnRefusal(OrchestratorAction(type: "send", agent: "A1", text: "go"), for: host.id) == nil)
        #expect(host.performOrchestration(OrchestratorAction(type: "send", agent: "A1", text: "go"), for: host.id, handles: ["A1": ada]) != nil)
        #expect(host.delivered.count == 1)
        // An agent nobody knows is turned away by name, as before.
        #expect(host.performOrchestration(OrchestratorAction(type: "spawn", agent: "hal"), for: host.id, handles: [:])?.hasPrefix("Not started: there's no agent called \"hal\"") == true)
    }

    @Test func theBrainSaysWhatItCouldNotStart() {
        let host = restricted(["claude"])
        let brain = OrchestratorBrain(host: host, id: host.id)
        brain.apply(OrchestratorReply(say: "Starting two.", actions: [
            OrchestratorAction(type: "spawn", agent: "codex"), OrchestratorAction(type: "spawn", agent: "claude"),
        ], done: false), handles: [:])
        #expect(host.spawned.map(\.agent) == ["claude"])
        #expect(brain.log.map(\.kind) == [.say, .error, .action])
        #expect(brain.log[1].text == "Not started: this orchestrator may not start Codex (see its controls)")
    }

    @Test func theBrainIsToldWhatItMayStart() {
        let host = restricted(["codex"])
        let text = host.orchestratorContext(host.id, agents: AgentCLI.catalog.filter { ["claude", "codex"].contains($0.binary) }).text
        #expect(text.hasSuffix("You may start only: codex. That's the user's choice; a spawn of anything else is refused."))
        #expect(!text.contains("Installed agents"))
    }

    /// Lets the brain's turns (each a moment apart, with replies given ahead) run out.
    @MainActor private func settle(_ brain: OrchestratorBrain) async {
        for _ in 0..<100 where brain.running || brain.busy { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    @Test @MainActor func aRunWaitsForAnAgentStoppedAtAPermissionPrompt() async {
        let host = FakeOrchestratorHost()
        let ada = host.wire("Ada", kind: .claude, activity: .needsPermission)
        let brain = OrchestratorBrain(host: host, id: host.id)
        // Nothing new to hand out, and Ada is mid-turn, waiting for you to allow something.
        brain.canned = [OrchestratorReply(say: "Waiting on Ada.", actions: [OrchestratorAction(type: "wait")], done: false)]
        brain.command("Ship it")
        for _ in 0..<40 where brain.busy || brain.turn < 1 { try? await Task.sleep(nanoseconds: 100_000_000) }
        #expect(brain.running && brain.ending == nil)
        // Once she's simply idle, the same answer means there's nothing left to wait for.
        host.infos[ada]?.activity = .ready
        brain.canned = [OrchestratorReply(say: "Nothing to do.", actions: [OrchestratorAction(type: "wait")], done: false)]
        brain.agentsChanged([.init(tile: ada, name: "Ada", activity: .done, detail: nil, answer: "Done.")])
        for _ in 0..<40 where brain.busy || brain.running { try? await Task.sleep(nanoseconds: 100_000_000) }
        #expect(!brain.running && brain.ending == .done)
    }

    @Test @MainActor func whatCouldNotBeDoneIsToldAndNotWaitedFor() async {
        let host = FakeOrchestratorHost()
        let brain = OrchestratorBrain(host: host, id: host.id)
        // The role went where the agent's name goes: nothing starts, and it hears why.
        brain.canned = [
            OrchestratorReply(say: "", actions: [OrchestratorAction(type: "spawn", agent: "essay writer", task: "Write it")], done: false),
            OrchestratorReply(say: "", actions: [OrchestratorAction(type: "spawn", agent: "claude", role: "essay writer", task: "Write it")], done: false),
        ]
        brain.command("Write the essay")
        for _ in 0..<60 where brain.turn < 2 || brain.busy { try? await Task.sleep(nanoseconds: 100_000_000) }
        #expect(brain.turn == 2 && host.spawned.count == 1)
        #expect(brain.log.contains { $0.kind == .error && $0.text.hasPrefix("Not started: there's no agent called") })
        #expect(brain.lastBody?.contains("Not done last turn") == true)
        #expect(host.carryOut(OrchestratorAction(type: "spawn", agent: "hal"), for: host.id, handles: [:])?.done == false)
        #expect(host.carryOut(OrchestratorAction(type: "spawn", agent: "claude"), for: host.id, handles: [:])?.done == true)
        brain.stop(quietly: true)
    }

    @Test @MainActor func aTurnThatOnlyAskedForWhatItMayNotStartIsToldSo() async {
        let host = restricted(["claude"])
        let brain = OrchestratorBrain(host: host, id: host.id)
        // It asks for Codex alone; told no, it starts what it may.
        brain.canned = [
            OrchestratorReply(say: "", actions: [OrchestratorAction(type: "spawn", agent: "codex")], done: false),
            OrchestratorReply(say: "", actions: [OrchestratorAction(type: "spawn", agent: "claude")], done: true),
        ]
        brain.command("Review this")
        await settle(brain)
        #expect(brain.turn == 2)
        #expect(host.spawned.map(\.agent) == ["claude"])
        #expect(brain.log.map(\.kind) == [.user, .error, .action])
        #expect(brain.ending == .done)
    }

    @Test @MainActor func aBrainThatAsksAgainIsNotGivenTurnAfterTurn() async {
        let host = restricted([])
        let brain = OrchestratorBrain(host: host, id: host.id)
        let again = OrchestratorReply(say: "", actions: [OrchestratorAction(type: "spawn", agent: "codex")], done: false)
        brain.canned = [again, again, again]
        brain.command("Review this")
        await settle(brain)
        #expect(brain.turn == 2)
        #expect(brain.canned.count == 1)
        #expect(host.spawned.isEmpty)
        #expect(!brain.running)
    }

    // MARK: Mythos

    private func claudeHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("projects/-work-app"), withIntermediateDirectories: true)
        return url
    }

    @Test func mythosIsSeenInTheSettingsOrInALatestSession() throws {
        let home = try claudeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = home.appendingPathComponent("settings.json"), projects = home.appendingPathComponent("projects")
        #expect(!OrchestratorModels.mythosSeen(settings: settings, projects: projects))
        // A session that ran on something else says nothing.
        let session = projects.appendingPathComponent("-work-app/a.jsonl")
        try Data(#"{"type":"assistant","message":{"id":"m","model":"claude-fable-5-2","usage":{}}}"#.utf8).write(to: session)
        #expect(!OrchestratorModels.mythosSeen(settings: settings, projects: projects))
        try Data(#"{"type":"assistant","message":{"id":"m","model":"claude-mythos-5-2","usage":{}}}"#.utf8).write(to: session)
        #expect(OrchestratorModels.mythosSeen(settings: settings, projects: projects))
        // Or it's simply the model Claude Code is set to.
        try FileManager.default.removeItem(at: session)
        try Data(#"{"model":"claude-mythos-5-2[1m]"}"#.utf8).write(to: settings)
        #expect(OrchestratorModels.mythosSeen(settings: settings, projects: projects))
    }

    @Test @MainActor func mythosIsOfferedOnlyWhereItHasBeenSeen() {
        let was = OrchestratorModels.hasMythos
        defer { OrchestratorModels.hasMythos = was }
        OrchestratorModels.hasMythos = false
        #expect(!OrchestratorModels.options(for: .claude, codex: [], chosen: nil).contains { $0.title == "Mythos" })
        // Chosen by name anyway, it still goes by its name and shows as the one in use.
        let typed = OrchestratorModels.options(for: .claude, codex: [], chosen: OrchestratorModels.mythos.name)
        #expect(typed.last?.title == "Mythos" && typed.last?.isOn == true)
        OrchestratorModels.hasMythos = true
        let offered = OrchestratorModels.options(for: .claude, codex: [], chosen: nil)
        #expect(offered.map(\.title) == ["Sonnet", "Opus", "Fable", "Haiku", "Mythos"])
        #expect(offered.last?.model == "claude-mythos-5-2" && OrchestratorControls.isModelName(OrchestratorModels.mythos.name))
        #expect(OrchestratorModels.title(OrchestratorModels.mythos.name, engine: .claude, codex: []) == "Mythos")
    }
}
