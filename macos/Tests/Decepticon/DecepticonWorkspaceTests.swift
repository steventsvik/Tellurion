import Foundation
import os
import Testing

@testable import Ghostty

/// The workspace with stand-ins for the launcher, the download, the run's start, the console
/// and the notification. One test at a time: the stand-ins are shared.
@Suite(.serialized)
@MainActor
struct DecepticonWorkspaceTests {
    // MARK: What the launcher prints

    @Test func theServiceRowsComeFromItsJSON() {
        let rows = """
        [
          {"Service":"litellm","State":"running","Health":"healthy"},
          {"Name":"sandbox","Status":"exited"}
        ]
        """
        let services = DecepticonWorkspace.parseServices(rows)
        #expect(services.map(\.name) == ["litellm", "sandbox"])
        #expect(services[0].running)
        #expect(!services[1].running)
        #expect(DecepticonWorkspace.parseServices("not JSON").isEmpty)
        #expect(DecepticonWorkspace.parseServices("[]").isEmpty)
    }

    /// The launcher's own rows: two spaces, the name padded to forty, a space, the state.
    private func row(_ name: String, approved: Bool) -> String {
        "  " + name.padding(toLength: max(40, name.count), withPad: " ", startingAt: 0)
            + " " + (approved ? "red approved" : "not approved") + "\n"
    }

    @Test func savedEngagementsKeepTheirApprovalState() {
        let engagements = DecepticonWorkspace.parseEngagements(
            row("payments-lab", approved: true) + row("staging", approved: false))
        #expect(engagements.map(\.name) == ["payments-lab", "staging"])
        #expect(engagements.map(\.ready) == [true, false])
        #expect(DecepticonWorkspace.parseEngagements("No engagements yet — run 'decepticon start' to create one.").isEmpty)
        #expect(DecepticonWorkspace.parseEngagements("").isEmpty)
    }

    @Test func anUnapprovedEngagementIsNeverReady() {
        let engagements = DecepticonWorkspace.parseEngagements(
            "ready-one  red approved\nunreviewed  not approved\nplain-name\n"
                + "odd  approved\nother  red approved?\nshout  RED APPROVED\n../up  red approved\n")
        #expect(engagements.filter(\.ready).map(\.name) == ["ready-one"])
        #expect(engagements.contains { $0.name == "unreviewed" && !$0.ready })
        #expect(engagements.contains { $0.name == "plain-name" && !$0.ready })
        // A row it can't read is left out, never shown as a name with its state in it.
        #expect(engagements.allSatisfy { DecepticonLaunch.isName($0.name) })
    }

    @Test func aNameLongerThanTheColumnKeepsItsState() {
        let long = String(repeating: "a", count: 48)
        let engagements = DecepticonWorkspace.parseEngagements(row(long, approved: false) + row(long + "b", approved: true))
        #expect(engagements == [.init(name: long, ready: false), .init(name: long + "b", ready: true)])
    }

    @Test func onlyAnApprovedEngagementSaysRedCanStart() {
        let engagements = DecepticonWorkspace.parseEngagements(
            row("approved", approved: true) + row("unapproved", approved: false) + "bare\n")
        // Said in plain words: what "red approved" and "not approved" mean for the user.
        let notes = engagements.map(\.scopeNote)
        #expect(notes[0].hasPrefix("Has a scope on file"))
        #expect(notes[1].hasPrefix("No scope on file") && notes[1] == notes[2])
        #expect(notes.allSatisfy { !$0.contains("Red.") && !$0.contains("review") })
    }

    @Test func doctorOnlyReportsAFailedChecksObject() {
        #expect(DecepticonWorkspace.doctorProblem(#"{"ok":false}"#))
        #expect(!DecepticonWorkspace.doctorProblem(#"{"ok":true}"#))
        #expect(!DecepticonWorkspace.doctorProblem(#"{"checks":[]}"#))
        #expect(!DecepticonWorkspace.doctorProblem("not JSON"))
    }

    @Test func aPageIsOfferedOnlyWhenItCanWork() {
        typealias Page = DecepticonWorkspace.Page
        func offered(_ state: DecepticonWorkspace.State) -> [Page] { Page.allCases.filter { $0.offered(in: state) } }
        // Nothing installed, or not the release's: no form to fill in, no console to open.
        for state in [DecepticonWorkspace.State.unknown, .notInstalled, .otherLauncher, .needsFiles] {
            #expect(offered(state) == [.overview, .engagements, .diagnostics], "\(state)")
        }
        // Setup happens in the console; an engagement needs setup done.
        #expect(offered(.needsSetup) == [.overview, .engagements, .console, .diagnostics])
        #expect(offered(.installed) == Page.allCases)
        #expect(offered(.running) == Page.allCases)
    }

    @Test func everyWorkspacePageIsReachable() {
        #expect(DecepticonWorkspace.Page.allCases == [.overview, .new, .engagements, .console, .diagnostics])
        #expect(DecepticonWorkspace.Page.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.symbol.isEmpty })
    }

    // MARK: Looks

    private typealias Look = DecepticonWorkspace.Look
    private let up = [DecepticonWorkspace.Service(name: "litellm", state: "running", health: "healthy")]

    @Test func aPicturesModelHoldsWhatItIsGivenAndLooksForNothing() {
        let needed = DecepticonNeeds.shared.count
        let ask = DecepticonApprovals.Request(id: "a", agent: "recon", tool: "dump_credentials", reason: "", arguments: "", created: Date(), timeout: 300)
        let model = DecepticonWorkspace(picture: .init(state: .running, page: .engagements, services: up, approvals: [ask], docker: .running))
        model.attach()
        #expect(!model.polling)
        #expect(!model.watching)
        #expect(model.state == .running)
        #expect(model.page == .engagements)
        #expect(model.services == up)
        #expect(model.approvals == [ask])
        #expect(DecepticonNeeds.shared.count == needed)
        #expect(model !== DecepticonWorkspace.shared)
    }

    @Test func theFirstLookWithoutALauncherShowsTheInstallPrompt() {
        let next = DecepticonWorkspace.after(Look(standing: .missing, setUp: false, services: nil), state: .unknown, services: [], misses: 0)
        #expect(next.state == .notInstalled)
        let other = DecepticonWorkspace.after(Look(standing: .other, setUp: true, services: nil), state: .running, services: up, misses: 0)
        #expect(other.state == .otherLauncher)
        #expect(other.services.isEmpty)
        let fresh = DecepticonWorkspace.after(Look(standing: .pinned, setUp: false, services: nil), state: .unknown, services: [], misses: 0)
        #expect(fresh.state == .needsSetup)
    }

    @Test func oneLookWithoutAnAnswerChangesNothing() {
        let running = DecepticonWorkspace.after(Look(standing: .pinned, setUp: true, services: up), state: .unknown, services: [], misses: 0)
        #expect(running.state == .running)
        let missed = DecepticonWorkspace.after(Look(standing: .pinned, setUp: true, services: nil), state: running.state,
                                               services: running.services, misses: running.misses)
        #expect(missed.state == .running)
        #expect(missed.services == up)
        let again = DecepticonWorkspace.after(Look(standing: .pinned, setUp: true, services: nil), state: missed.state,
                                              services: missed.services, misses: missed.misses)
        #expect(again.state == .installed)
        #expect(again.services.isEmpty)
        let back = DecepticonWorkspace.after(Look(standing: .pinned, setUp: true, services: up), state: again.state,
                                             services: again.services, misses: again.misses)
        #expect(back.state == .running)
        #expect(back.misses == 0)
        let stopped = DecepticonWorkspace.after(Look(standing: .pinned, setUp: true, services: []), state: .running, services: up, misses: 0)
        #expect(stopped.state == .installed)
    }

    // MARK: With stand-ins

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [[String]] = []
        var hold: DispatchSemaphore?
        /// Run when `serve` is asked for, before it answers.
        var onServe: (@Sendable () -> Void)?
        var failing: Set<String> = []
        var running = false

        var calls: [[String]] { lock.withLock { kept } }
        func verbs() -> [String] { calls.compactMap(\.first) }
        func calls(of verbs: Set<String>) -> [[String]] {
            var result: [[String]] = []
            for call in calls where verbs.contains(call.first ?? "") { result.append(call) }
            return result
        }
        func count(of call: [String]) -> Int { calls(of: [call.first ?? ""]).reduce(0) { $0 + ($1 == call ? 1 : 0) } }

        /// Whether every call so far carried `--no-update`. The calls are kept without it.
        var allWithoutUpdate: Bool { lock.withLock { carried } }
        private var carried = true

        func answer(_ given: [String]) -> ProcessRunner.Output? {
            var arguments: [String] = []
            for argument in given where argument != "--no-update" { arguments.append(argument) }
            lock.withLock {
                kept.append(arguments)
                carried = carried && given.contains("--no-update")
            }
            let verb = arguments.first ?? ""
            if verb == "serve" {
                onServe?()
                hold?.wait()
            }
            var text = ""
            if verb == "status" { text = running ? #"[{"Service":"litellm","State":"running"}]"# : "[]" }
            if verb == "engagements" { text = "  lab  red approved\n" }
            return ProcessRunner.Output(status: failing.contains(verb) ? 1 : 0, stdout: Data(text.utf8), stderr: Data())
        }
    }

    private struct World {
        let model: DecepticonWorkspace
        let recorder: Recorder
        let fake: DecepticonFake
        let consoles: () -> [String?]
        let notes: () -> [String]
    }

    /// Puts the stand-ins in, gives the test home a `.env`, and takes it all back afterwards.
    private func withStandIns(featureOn: Bool = true, _ body: (World) async throws -> Void) async throws {
        let model = DecepticonWorkspace.shared
        let recorder = Recorder()
        let fake = try DecepticonFake()
        var consoles: [String?] = [], notes: [String] = []
        let key = TellurionFeature.decepticon.key
        let wasOn = UserDefaults.standard.object(forKey: key)
        let home = DecepticonEnvironment.home
        let hadHome = FileManager.default.fileExists(atPath: home.path)
        // The same file for every test, whatever the one before wrote: set up, and nothing
        // of Tellurion's in it yet.
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "DECEPTICON_MODEL_PROFILE=eco\n".write(to: DecepticonEnvironment.file(), atomically: true, encoding: .utf8)
        DecepticonStack.filesOverride = DecepticonFake.stackFiles
        try DecepticonFake.writeStack(to: home)
        UserDefaults.standard.set(featureOn, forKey: key)
        DecepticonWorkspace.runnerOverride = { recorder.answer($0) }
        DecepticonWorkspace.sessionOverride = { _ in .success("thread-1") }
        DecepticonWorkspace.consoleOverride = { consoles.append($0) }
        DecepticonWorkspace.notifyOverride = { title, _ in notes.append(title) }
        model.setRun(nil)
        model.form = DecepticonLaunch()
        model.dismissAlert()
        defer {
            recorder.hold?.signal()
            model.detach()
            model.setRun(nil)
            model.form = DecepticonLaunch()
            model.opening = nil
            model.dismissAlert()
            DecepticonWorkspace.runnerOverride = nil
            DecepticonWorkspace.sessionOverride = nil
            DecepticonWorkspace.downloadOverride = nil
            DecepticonWorkspace.clockOverride = nil
            DecepticonStack.filesOverride = nil
            DecepticonWorkspace.consoleOverride = nil
            DecepticonWorkspace.notifyOverride = nil
            DecepticonPin.launcherOverride = nil
            DecepticonPin.expectedOverride = nil
            if let wasOn { UserDefaults.standard.set(wasOn, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            if !hadHome { try? FileManager.default.removeItem(at: home) }
            fake.remove()
        }
        try await body(World(model: model, recorder: recorder, fake: fake, consoles: { consoles }, notes: { notes }))
    }

    /// Waits for work that goes off the main thread and comes back.
    private func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<1200 where !condition() { try? await Task.sleep(nanoseconds: 25_000_000) }
        #expect(condition(), "\(what)")
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 300_000_000) }

    @Test func stopWorksWhileALaunchIsInProgress() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.hold = DispatchSemaphore(value: 0)
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.form = DecepticonFake.form("stop-during-launch")
            model.launch()
            await until("the launch reaches serve") { world.recorder.verbs().contains("serve") }
            #expect(model.launchStep != nil)

            model.stopServices()
            #expect(model.stopping)
            // Stop went ahead although the launch is still waiting on serve…
            await until("stop ran") { world.recorder.verbs().contains("stop") }
            await until("stop finished") { !model.stopping }
            // …as a process of its own: no console was opened and nothing was typed anywhere.
            #expect(world.consoles().isEmpty)
            #expect(model.launchStep != nil)

            world.recorder.hold?.signal()
            await until("the launch finished") { model.launchStep == nil }
        }
    }

    @Test func stopIsItsOwnProcessAndASecondPressStartsNothingMore() async throws {
        try await withStandIns { world in
            world.model.stopServices()
            world.model.stopServices()
            await until("stop finished") { !world.model.stopping }
            #expect(world.recorder.count(of: ["stop"]) == 1)
            #expect(world.consoles().isEmpty)
        }
    }

    @Test func aStopThatFailsSaysSo() async throws {
        try await withStandIns { world in
            world.recorder.failing = ["stop"]
            world.model.stopServices()
            await until("stop finished") { !world.model.stopping }
            #expect(world.model.alert?.hasPrefix("Decepticon's services couldn't be stopped.") == true)
        }
    }

    @Test func aLaunchDoesItsStepsInOrderAndOpensTheConsoleOnTheEngagement() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.running = true
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.form = DecepticonFake.form("in-order")
            #expect(model.launchProblems().isEmpty)
            model.launch(stoppingServices: true)
            // The box is for one launch: unticked the moment it begins.
            #expect(!model.form.authorized)
            await until("the launch finished") { model.launchStep == nil && model.run != nil }

            let calls = Array(world.recorder.calls(of: ["status", "stop", "serve"]).prefix(3))
            #expect(calls == [["status", "--json"], ["stop"], ["serve", "--engagement", "in-order"]])
            #expect(world.recorder.allWithoutUpdate)
            let never: Set<String> = ["start", "onboard", "update", "remove"]
            #expect(never.isDisjoint(with: world.recorder.verbs()))
            #expect(model.run?.name == "in-order")
            #expect(model.run?.thread == "thread-1")
            #expect(model.watching)
            let console = try #require(world.consoles().first ?? nil)
            #expect(console.contains("attach 'in-order' --no-update"))
            #expect(console.contains("-u GHOSTTY_EXTREME_EVENT_TOKEN -u TELLURION_VENICE_TOKEN"))
            #expect(world.consoles().count == 1)
            let env = try String(contentsOf: DecepticonEnvironment.file(), encoding: .utf8)
            #expect(env.contains("DECEPTICON_BUDGET__ENGAGEMENT_USD=10\n"))
            #expect(env.contains("DECEPTICON_HITL__ENABLED=true\n"))
            #expect(env.contains("DECEPTICON_MODEL_PROFILE=eco\n"))
            try? FileManager.default.removeItem(at: DecepticonEnvironment.home.appendingPathComponent("workspace/in-order"))
        }
    }

    @Test func nothingStartsWithoutTheAuthorization() async throws {
        try await withStandIns { world in
            let model = world.model
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            var form = DecepticonFake.form("not-authorized")
            form.authorized = false
            model.form = form
            model.launch()
            await settle()
            #expect(model.launchStep == nil)
            #expect(world.recorder.calls.isEmpty)
            #expect(world.consoles().isEmpty)
            #expect(model.run == nil)
            #expect(model.alert == DecepticonLaunch.authorizationProblem)
            // The step behind the button refuses too, for a caller that skips the button.
            let result = await Task.detached { DecepticonWorkspace.bringUp(form) }.value
            #expect(result == .failure(.init(message: DecepticonLaunch.authorizationProblem)))
            #expect(world.recorder.calls.isEmpty)
        }
    }

    @Test func aLaunchIsRefusedForEachThingInItsWay() async throws {
        try await withStandIns { world in
            let model = world.model
            model.form = DecepticonFake.form("refused")
            for look in [Look(standing: .missing, setUp: false, services: nil), Look(standing: .other, setUp: true, services: nil),
                         Look(standing: .pinned, setUp: false, services: nil)] {
                model.apply(look)
                #expect(!model.launchProblems().isEmpty)
                model.launch()
                #expect(model.launchStep == nil)
            }
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            #expect(model.launchProblems().isEmpty)
            // One run at a time.
            model.setRun(.init(name: "other", thread: "t", started: Date(), deadline: Date().addingTimeInterval(3600)))
            #expect(model.launchProblems().first?.contains("one run at a time") == true)
            model.setRun(nil)
            // A scope that exists is never written over: a new scope is a new engagement.
            let plan = DecepticonEnvironment.home.appendingPathComponent("workspace/refused/plan")
            try FileManager.default.createDirectory(at: plan, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: plan.deletingLastPathComponent()) }
            try Data("{}".utf8).write(to: plan.appendingPathComponent("roe.json"))
            #expect(model.launchProblems().first?.contains("already has a scope") == true)
            await settle()
            #expect(world.recorder.verbs().allSatisfy { $0 != "serve" })
            #expect(world.consoles().isEmpty)
        }
    }

    @Test func aFailedLaunchClearsTheBoxAndOpensNothing() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.failing = ["serve"]
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.form = DecepticonFake.form("fails")
            model.launch()
            await until("the launch finished") { model.launchStep == nil }
            #expect(!model.form.authorized)
            #expect(model.run == nil)
            #expect(world.consoles().isEmpty)
            #expect(model.alert?.hasPrefix("Decepticon's services didn't start.") == true)
            try? FileManager.default.removeItem(at: DecepticonEnvironment.home.appendingPathComponent("workspace/fails"))
        }
    }

    @Test func openingASavedEngagementAsksAgainEveryTime() async throws {
        try await withStandIns { world in
            let model = world.model
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            let folder = DecepticonEnvironment.home.appendingPathComponent("workspace/saved-one")
            defer { try? FileManager.default.removeItem(at: folder) }
            let engagement = DecepticonWorkspace.Engagement(name: "saved-one", ready: true)

            // No scope file: it can't be opened from Tellurion, ticked or not.
            model.ask(toOpen: engagement, continuing: false)
            var asked = try #require(model.opening)
            #expect(asked.scope == nil)
            model.open(asked, authorized: true)
            #expect(world.consoles().isEmpty)

            try FileManager.default.createDirectory(at: folder.appendingPathComponent("plan"), withIntermediateDirectories: true)
            let scope: [String: Any] = ["machine_enforcement": ["in_scope": ["staging.example.com"], "out_of_scope": ["pay.example.com"]]]
            try JSONSerialization.data(withJSONObject: scope).write(to: folder.appendingPathComponent("plan/roe.json"))

            model.ask(toOpen: engagement, continuing: false)
            asked = try #require(model.opening)
            #expect(asked.scope == DecepticonScope(targets: ["staging.example.com"], exclusions: ["pay.example.com"]))
            // Asking runs nothing and opens nothing.
            #expect(world.consoles().isEmpty)
            model.open(asked, authorized: false)
            #expect(world.consoles().isEmpty)
            #expect(model.opening == nil)
            #expect(model.alert == DecepticonLaunch.authorizationProblem)
            #expect(world.recorder.calls.isEmpty)

            model.ask(toOpen: engagement, continuing: true)
            asked = try #require(model.opening)
            model.open(asked, authorized: true)
            await until("it opened") { !world.consoles().isEmpty }
            let console = try #require(world.consoles().first ?? nil)
            #expect(console.contains("attach 'saved-one' --continue --no-update"))
            // The next time, the question is there again.
            model.ask(toOpen: engagement, continuing: false)
            #expect(model.opening != nil)
            #expect(world.consoles().count == 1)
        }
    }

    @Test func nothingIsOpenedWithALauncherThatIsNotThePinnedOne() async throws {
        try await withStandIns { world in
            world.model.apply(Look(standing: .other, setUp: true, services: nil))
            world.model.open(.init(name: "x", continuing: false, scope: nil), authorized: true)
            #expect(world.consoles().isEmpty)
            #expect(DecepticonWorkspace.attachCommand(name: "bad name; rm -rf /", continuing: false) == nil)
            #expect(DecepticonWorkspace.attachCommand(name: "$(id)", continuing: false) == nil)
        }
    }

    @Test func atLaunchNothingIsStartedOrRun() async throws {
        try await withStandIns { world in
            world.model.resumeAtLaunch()
            await settle()
            #expect(world.recorder.calls.isEmpty)
            #expect(world.consoles().isEmpty)
            #expect(!world.model.polling)
            #expect(world.model.launchStep == nil)
        }
        try await withStandIns(featureOn: false) { world in
            world.model.resumeAtLaunch()
            await settle()
            #expect(world.recorder.calls.isEmpty)
        }
    }

    @Test func pollingAsksOnlyForStatusAndStartsAgainWhenTheWindowReopens() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.running = true
            model.attach()
            #expect(model.polling)
            await until("the first look") { model.state == .running }
            model.poll()
            model.poll()
            await settle()
            // A look is one `status --json`: no doctor, no version, and engagements only once.
            #expect(Set(world.recorder.verbs()) == ["status", "engagements"])
            #expect(world.recorder.verbs().filter { $0 == "engagements" }.count == 1)
            #expect(DecepticonWorkspace.pollEvery >= 30)

            model.detach()
            #expect(!model.polling)
            model.attach()
            #expect(model.polling)
            // A Decepticon that is only running needs nothing from the user.
            #expect(model.approvals.isEmpty)
            #expect(world.notes().isEmpty)
        }
    }

    @Test func doctorRunsOnlyWhenAskedFor() async throws {
        try await withStandIns { world in
            world.model.runDoctor()
            await until("doctor finished") { !world.model.checking }
            #expect(world.recorder.calls == [["doctor", "--json"]])
            #expect(world.model.doctorSummary != nil)
        }
    }

    @Test func aPendingApprovalNeedsTheUserAndOnlyAClickAnswersIt() async throws {
        try await withStandIns { world in
            let model = world.model
            let name = "approval-run"
            let folder = DecepticonApprovals.folder(name: name)
            defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            model.setRun(.init(name: name, thread: "t", started: Date(), deadline: Date().addingTimeInterval(3600)))
            await settle()
            #expect(model.approvals.isEmpty)

            let row = try JSONSerialization.data(withJSONObject: DecepticonFake.request("r-1"))
            try (String(decoding: row, as: UTF8.self) + "\n").write(to: folder.appendingPathComponent("requests.jsonl"), atomically: true, encoding: .utf8)
            model.watch()
            await until("the request shows") { model.approvals.count == 1 }
            #expect(DecepticonNeeds.shared.count == 1)
            #expect(world.notes() == ["Decepticon asks before an action"])
            // Looking again doesn't notify again, and writes no decision by itself.
            model.watch()
            await settle()
            #expect(world.notes().count == 1)
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("decisions.jsonl").path))

            model.decide(model.approvals[0], allow: false)
            #expect(model.approvals.isEmpty)
            #expect(DecepticonNeeds.shared.count == 0)
            let decision = try String(contentsOf: folder.appendingPathComponent("decisions.jsonl"), encoding: .utf8)
            #expect(decision.contains(#""action":"deny""#) && decision.contains(#""request_id":"r-1""#))
            model.watch()
            await settle()
            #expect(model.approvals.isEmpty)
            #expect(world.recorder.calls.isEmpty)
        }
    }

    @Test func whenTheTimeIsUpTheRunIsCancelled() async throws {
        try await withStandIns { world in
            let model = world.model
            model.setRun(.init(name: "timed", thread: "t", started: Date().addingTimeInterval(-7300), deadline: Date().addingTimeInterval(3600)))
            await settle()
            #expect(world.recorder.calls.isEmpty)
            model.watch(now: Date().addingTimeInterval(3601))
            await until("the run was cancelled") { model.run == nil }
            #expect(world.recorder.calls == [["cancel", "timed"]])
            #expect(!model.watching)
        }
    }

    // MARK: Saved engagements and the limits in .env

    private func saved(_ name: String, env: String) throws -> (DecepticonWorkspace.Engagement, URL) {
        let folder = DecepticonEnvironment.home.appendingPathComponent("workspace/\(name)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("plan"), withIntermediateDirectories: true)
        let scope: [String: Any] = ["machine_enforcement": ["in_scope": ["staging.example.com"], "out_of_scope": []]]
        try JSONSerialization.data(withJSONObject: scope).write(to: folder.appendingPathComponent("plan/roe.json"))
        try env.write(to: DecepticonEnvironment.file(), atomically: true, encoding: .utf8)
        return (.init(name: name, ready: true), folder)
    }

    private func env() throws -> String { try String(contentsOf: DecepticonEnvironment.file(), encoding: .utf8) }

    @Test func anEngagementMadeOutsideTheFormOpensWithTheDefaultLimits() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.running = true
            model.apply(Look(standing: .pinned, setUp: true, services: up))
            // Upstream's defaults: no cap, approval off, nothing of Tellurion's in the file.
            let (engagement, folder) = try saved("made-outside", env: "DECEPTICON_MODEL_PROFILE=eco\n")
            defer { try? FileManager.default.removeItem(at: folder) }

            model.ask(toOpen: engagement, continuing: false)
            let asked = try #require(model.opening)
            // The sheet says what is missing; asking wrote nothing and ran nothing.
            #expect(asked.lacking.count == 3)
            #expect(try env() == "DECEPTICON_MODEL_PROFILE=eco\n")
            #expect(world.recorder.calls.isEmpty)

            model.open(asked, authorized: true)
            await until("it opened") { !world.consoles().isEmpty }
            let text = try env()
            #expect(text.contains("DECEPTICON_BUDGET__ENGAGEMENT_USD=10\n"))
            #expect(text.contains("DECEPTICON_BUDGET__PER_AGENT_USD=5\n"))
            #expect(text.contains("DECEPTICON_BUDGET__SOFT_WARN_AT_PCT=0.7\n"))
            #expect(text.contains("DECEPTICON_HITL__ENABLED=true\n"))
            #expect(text.hasPrefix("DECEPTICON_MODEL_PROFILE=eco\n"))
            // The containers are made anew so they read it, before the console attaches.
            #expect(world.recorder.calls == [["status", "--json"], ["stop"], ["serve", "--engagement", "made-outside"]]
                || world.recorder.calls(of: ["status", "stop", "serve"]).prefix(3)
                == [["status", "--json"], ["stop"], ["serve", "--engagement", "made-outside"]])
            #expect(world.recorder.allWithoutUpdate)
            #expect((world.consoles().first ?? nil)?.contains("attach 'made-outside' --no-update") == true)
            // And it is watched like a run of Tellurion's: approvals, and a time limit.
            #expect(model.run?.name == "made-outside")
            #expect(model.watching)
            let left = try #require(model.run).deadline.timeIntervalSinceNow
            #expect(left > 7000 && left <= 7200)
        }
    }

    @Test func approvalLeftOffByAnEarlierLaunchIsBackOnBeforeContinue() async throws {
        try await withStandIns { world in
            let model = world.model
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            // What a launch with approval switched off leaves behind; the cap was the user's.
            let (engagement, folder) = try saved("left-off", env: """
            DECEPTICON_BUDGET__ENGAGEMENT_USD=40
            DECEPTICON_BUDGET__PER_AGENT_USD=5
            DECEPTICON_BUDGET__SOFT_WARN_AT_PCT=0.7
            DECEPTICON_HITL__ENABLED=false

            """)
            defer { try? FileManager.default.removeItem(at: folder) }
            model.ask(toOpen: engagement, continuing: true)
            let asked = try #require(model.opening)
            #expect(asked.lacking == ["Asking before high-impact actions is switched off. Tellurion switches it back on."])
            model.open(asked, authorized: true)
            await until("it opened") { !world.consoles().isEmpty }
            let text = try env()
            #expect(text.contains("DECEPTICON_HITL__ENABLED=true\n"))
            #expect(!text.contains("DECEPTICON_HITL__ENABLED=false"))
            #expect(text.contains("DECEPTICON_BUDGET__ENGAGEMENT_USD=40\n"))
            // Nothing was running, so nothing is stopped; the services are served for it.
            #expect(world.recorder.verbs().contains("serve"))
            #expect(!world.recorder.verbs().contains("stop"))
            #expect((world.consoles().first ?? nil)?.contains("attach 'left-off' --continue --no-update") == true)
        }
    }

    @Test func aCapOfZeroIsNoCap() async throws {
        try await withStandIns { world in
            let model = world.model
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            let (engagement, folder) = try saved("zero-cap", env: """
            DECEPTICON_BUDGET__ENGAGEMENT_USD=0
            DECEPTICON_BUDGET__PER_AGENT_USD=5
            DECEPTICON_HITL__ENABLED=true

            """)
            defer { try? FileManager.default.removeItem(at: folder) }
            model.ask(toOpen: engagement, continuing: false)
            let asked = try #require(model.opening)
            #expect(asked.lacking.count == 1)
            model.open(asked, authorized: true)
            await until("it opened") { !world.consoles().isEmpty }
            #expect(try env().contains("DECEPTICON_BUDGET__ENGAGEMENT_USD=10\n"))
            #expect(world.recorder.verbs().contains("serve"))
        }
    }

    @Test func withLimitsInPlaceOpeningRestartsNothing() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.running = true
            model.apply(Look(standing: .pinned, setUp: true, services: up))
            let before = """
            DECEPTICON_BUDGET__ENGAGEMENT_USD=25
            DECEPTICON_BUDGET__PER_AGENT_USD=5
            DECEPTICON_HITL__ENABLED=true

            """
            let (engagement, folder) = try saved("in-place", env: before)
            defer { try? FileManager.default.removeItem(at: folder) }
            model.ask(toOpen: engagement, continuing: false)
            let asked = try #require(model.opening)
            #expect(asked.lacking.isEmpty)
            model.open(asked, authorized: true)
            await until("it opened") { !world.consoles().isEmpty }
            #expect(try env() == before)
            #expect(world.recorder.calls(of: ["stop", "serve"]).isEmpty)
            #expect(model.run?.name == "in-place")
        }
    }

    @Test func openingGoesThroughTheSameListAsANewEngagement() async throws {
        try await withStandIns { world in
            let model = world.model
            let (engagement, folder) = try saved("listed", env: "DECEPTICON_MODEL_PROFILE=eco\n")
            defer { try? FileManager.default.removeItem(at: folder) }
            // What is opened is what was shown: the question carries the scope it showed.
            let asked = DecepticonWorkspace.Opening(name: engagement.name, continuing: false,
                                                    scope: DecepticonScope.read(name: engagement.name))

            for look in [Look(standing: .missing, setUp: false, services: nil), Look(standing: .other, setUp: true, services: nil),
                         Look(standing: .pinned, setUp: false, services: nil)] {
                model.apply(look)
                #expect(model.openProblems(asked, authorized: true).count == 1)
                model.open(asked, authorized: true)
            }
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            #expect(model.openProblems(asked, authorized: true).isEmpty)
            // The authorization is last in the list, and alone stops it too.
            #expect(model.openProblems(asked, authorized: false) == [DecepticonLaunch.authorizationProblem])
            // One run at a time: another engagement's run is in the way, its own is not.
            model.setRun(.init(name: "other", thread: "t", started: Date(), deadline: Date().addingTimeInterval(3600)))
            #expect(model.openProblems(asked, authorized: true).first?.contains("one run at a time") == true)
            model.open(asked, authorized: true)
            model.setRun(.init(name: "listed", thread: "t", started: Date(), deadline: Date().addingTimeInterval(3600)))
            #expect(model.openProblems(asked, authorized: true).isEmpty)
            model.setRun(nil)
            #expect(model.openProblems(.init(name: "no-such-one", continuing: false, scope: nil), authorized: true).count == 1)
            await settle()
            // Refused each time: nothing was run, written or opened.
            #expect(world.recorder.calls.isEmpty)
            #expect(world.consoles().isEmpty)
            #expect(try env() == "DECEPTICON_MODEL_PROFILE=eco\n")
        }
    }

    @Test func anOpeningThatCannotStartItsServicesOpensNothing() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.failing = ["serve"]
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            let (engagement, folder) = try saved("no-serve", env: "DECEPTICON_MODEL_PROFILE=eco\n")
            defer { try? FileManager.default.removeItem(at: folder) }
            model.ask(toOpen: engagement, continuing: false)
            model.open(try #require(model.opening), authorized: true)
            await until("it gave up") { model.launchStep == nil && model.alert != nil }
            #expect(world.consoles().isEmpty)
            #expect(model.run == nil)
            #expect(model.alert?.hasPrefix("Decepticon's services didn't start.") == true)
        }
    }

    // MARK: Launching beside what runs

    @Test func aLaunchStopsRunningServicesOnlyWhenToldTo() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.running = true
            model.apply(Look(standing: .pinned, setUp: true, services: up))
            model.form = DecepticonFake.form("beside")
            #expect(model.servicesInUse)
            #expect(model.launchProblems() == [DecepticonWorkspace.servicesRunning])
            #expect(model.launchProblems(stoppingServices: true).isEmpty)
            model.launch()
            await settle()
            #expect(model.launchStep == nil)
            #expect(world.recorder.calls.isEmpty)
            #expect(model.form.authorized)
            // The step behind the button says no too, from what status says then.
            let form = DecepticonFake.form("beside")
            let result = await Task.detached { DecepticonWorkspace.bringUp(form) }.value
            #expect(result == .failure(.init(message: DecepticonWorkspace.servicesRunning)))
            #expect(world.recorder.calls == [["status", "--json"]])
            let text = try env()
            #expect(text == "DECEPTICON_MODEL_PROFILE=eco\n")
            #expect(!FileManager.default.fileExists(atPath: DecepticonEnvironment.home.appendingPathComponent("workspace/beside").path))
        }
    }

    @Test func aLauncherThatIsNotThePinnedOneChangesNothing() async throws {
        try await withStandIns { world in
            let fake = world.fake
            DecepticonWorkspace.runnerOverride = nil
            try fake.writeLauncher()
            try fake.writeEnv("DECEPTICON_MODEL_PROFILE=eco\n")
            DecepticonPin.launcherOverride = fake.launcher
            DecepticonPin.expectedOverride = String(repeating: "0", count: 64)
            let form = DecepticonFake.form("not-pinned"), home = fake.home
            let launched = await Task.detached { DecepticonWorkspace.bringUp(form, home: home, stoppingServices: true) }.value
            #expect(launched == .failure(.init(message: DecepticonPin.notPinnedText)))
            let opened = await Task.detached { DecepticonWorkspace.prepare(name: "not-pinned", home: home) }.value
            #expect(opened == .failure(.init(message: DecepticonPin.notPinnedText)))
            // Checked first: the file is as it was, no folder was made, nothing was run.
            #expect(try String(contentsOf: fake.home.appendingPathComponent(".env"), encoding: .utf8) == "DECEPTICON_MODEL_PROFILE=eco\n")
            #expect(!FileManager.default.fileExists(atPath: fake.home.appendingPathComponent("workspace").path))
            #expect(fake.calls.isEmpty)
        }
    }

    // MARK: A run that can't be stopped, or ended by itself

    private func overdue(_ name: String) -> DecepticonWorkspace.Run {
        .init(name: name, thread: "t", started: Date().addingTimeInterval(-7300), deadline: Date().addingTimeInterval(-100))
    }

    @Test func aCancelThatFailsWithNothingRunningClearsTheRun() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.failing = ["cancel"]
            model.setRun(overdue("ended"))
            await until("the run was cleared") { model.run == nil }
            #expect(world.recorder.calls == [["cancel", "ended"], ["status", "--json"]])
            #expect(model.alert?.contains("has ended") == true)
            #expect(!model.watching)
            #expect(model.launchProblems().allSatisfy { !$0.contains("one run at a time") })
        }
    }

    @Test func aCancelThatKeepsFailingIsTriedLessAndLessOftenAndSaidOnce() async throws {
        try await withStandIns { world in
            let model = world.model
            // Docker stopped: neither cancel nor status answers.
            world.recorder.failing = ["cancel", "status"]
            let start = Date()
            model.setRun(overdue("stuck"))
            await until("the first try") { model.nextCancel != nil }
            #expect(world.recorder.count(of: ["cancel", "stuck"]) == 1)
            #expect(model.run != nil)
            let first = try #require(model.nextCancel)
            #expect(first.timeIntervalSince(start) >= 19)
            #expect(model.alert?.hasPrefix("The run of “stuck” couldn't be stopped.") == true)

            // The ticks in between try nothing.
            model.watch(now: start.addingTimeInterval(10))
            model.watch(now: start.addingTimeInterval(15))
            await settle()
            #expect(world.recorder.count(of: ["cancel", "stuck"]) == 1)

            // The next try is later still, and the alert isn't put back once dismissed.
            model.dismissAlert()
            model.watch(now: first.addingTimeInterval(1))
            await until("the second try") { world.recorder.count(of: ["cancel", "stuck"]) == 2 && model.nextCancel != first }
            let second = try #require(model.nextCancel)
            #expect(second.timeIntervalSince(first) >= 39)
            #expect(model.alert == nil)

            // A press on Stop Run still says what happened.
            model.stopRun()
            await until("the third try") { world.recorder.count(of: ["cancel", "stuck"]) == 3 && model.alert != nil }
            #expect(model.run != nil)

            // Services up and the cancel refused: it stays, and waits.
            world.recorder.failing = ["cancel"]
            world.recorder.running = true
            model.stopRun()
            await until("the fourth try") { world.recorder.count(of: ["cancel", "stuck"]) == 4 }
            await settle()
            #expect(model.run != nil)
        }
    }

    @Test func theWaitBetweenTriesDoublesUpToTenMinutes() {
        var wait = DecepticonWorkspace.watchEvery
        var waits: [TimeInterval] = []
        for _ in 0..<8 {
            let next = DecepticonWorkspace.afterFailedCancel(services: nil, wait: wait)
            #expect(!next.clear)
            wait = next.wait
            waits.append(wait)
        }
        #expect(waits == [20, 40, 80, 160, 320, 600, 600, 600])
        #expect(!DecepticonWorkspace.afterFailedCancel(services: up, wait: 10).clear)
        #expect(DecepticonWorkspace.afterFailedCancel(services: [], wait: 320).clear)
        let down = [DecepticonWorkspace.Service(name: "litellm", state: "exited", health: "")]
        #expect(DecepticonWorkspace.afterFailedCancel(services: down, wait: 10).clear)
    }

    @Test func aRunWhoseServicesStoppedIsNoLongerTheRun() async throws {
        try await withStandIns { world in
            let model = world.model
            // Just started: a look taken before it is not believed.
            model.setRun(.init(name: "fresh", thread: "t", started: Date(), deadline: Date().addingTimeInterval(3600)))
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            #expect(model.run != nil)
            model.setRun(.init(name: "old", thread: "t", started: Date().addingTimeInterval(-600), deadline: Date().addingTimeInterval(3600)))
            // No answer says nothing about it; services up, it stays.
            model.apply(Look(standing: .pinned, setUp: true, services: nil))
            model.apply(Look(standing: .pinned, setUp: true, services: up))
            #expect(model.run != nil)
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            #expect(model.run == nil)
            #expect(model.launchProblems().allSatisfy { !$0.contains("one run at a time") })
            #expect(world.recorder.calls.isEmpty)
        }
    }

    @Test func aSecondStopHearsHowTheFirstEnded() async throws {
        try await withStandIns { world in
            var heard: [Bool] = []
            world.model.stopServices { heard.append($0) }
            // Turning off while that stop is under way: no second stop, and still an answer.
            world.model.stopServices { heard.append($0) }
            await until("both heard") { heard.count == 2 }
            #expect(heard == [true, true])
            #expect(world.recorder.count(of: ["stop"]) == 1)
        }
    }

    @Test func everyCallOfTheLauncherForbidsAnUpdate() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.running = true
            model.attach()
            await until("the first look") { model.state == .running }
            model.runDoctor()
            await until("doctor finished") { !model.checking }
            model.setRun(.init(name: "all-calls", thread: "t", started: Date(), deadline: Date().addingTimeInterval(3600)))
            model.stopRun()
            await until("cancelled") { model.run == nil }
            model.stopServices()
            await until("stopped") { !model.stopping && world.recorder.verbs().contains("stop") }
            #expect(Set(world.recorder.verbs()) == ["status", "engagements", "doctor", "cancel", "stop"])
            #expect(world.recorder.allWithoutUpdate)
            #expect(DecepticonWorkspace.withoutUpdate(["serve", "--no-update"]) == ["serve", "--no-update"])
        }
    }

    @Test func installPutsOnlyThePinnedLauncherInPlace() async throws {
        try await withStandIns { world in
            let model = world.model, fake = world.fake
            DecepticonWorkspace.runnerOverride = nil
            DecepticonPin.launcherOverride = fake.launcher
            let good = fake.root.appendingPathComponent("good"), bad = fake.root.appendingPathComponent("bad")
            try Data("pinned launcher".utf8).write(to: good)
            try Data("something else".utf8).write(to: bad)
            DecepticonPin.expectedOverride = DecepticonPin.sha256(of: good)

            var asked: [URL] = []
            DecepticonWorkspace.downloadOverride = { url in
                DispatchQueue.main.sync { asked.append(url) }
                return .success(bad)
            }
            model.install()
            await until("the download was refused") { !model.installing }
            #expect(!FileManager.default.fileExists(atPath: fake.launcher.path))
            #expect(!FileManager.default.fileExists(atPath: bad.path))
            #expect(model.alert?.contains("checksum differs") == true)
            #expect(asked == [DecepticonPin.url()].compactMap { $0 })

            DecepticonWorkspace.downloadOverride = { _ in .success(good) }
            model.install()
            await until("it was installed") { !model.installing }
            #expect(try Data(contentsOf: fake.launcher) == Data("pinned launcher".utf8))
            #expect(DecepticonPin.standing() == .pinned)
            #expect(model.alert == nil)
        }
    }

    @Test func theLauncherIsRunOnlyWithThePinnedHash() async throws {
        try await withStandIns { world in
            let fake = world.fake
            DecepticonWorkspace.runnerOverride = nil
            try fake.writeLauncher()
            DecepticonPin.launcherOverride = fake.launcher
            DecepticonPin.expectedOverride = String(repeating: "0", count: 64)
            let refused = await Task.detached { DecepticonWorkspace.launcher(["--version"], timeout: 10) }.value
            #expect(refused == nil)
            #expect(await Task.detached { DecepticonWorkspace.look() }.value.standing == .other)
            #expect(DecepticonWorkspace.attachCommand(name: "lab", continuing: false) == nil)
            // Nothing was run: the stand-in logs every call.
            #expect(fake.calls.isEmpty)

            DecepticonPin.expectedOverride = DecepticonPin.sha256(of: fake.launcher)
            let output = await Task.detached { DecepticonWorkspace.launcher(["--version"], timeout: 10) }.value
            #expect(output?.text == "Decepticon 2.2.2\n")
            #expect(fake.calls == ["--version --no-update"])

            // Changed after it was checked: the next run is refused.
            try "#!/bin/sh\necho changed >> '\(fake.log.path)'\n".write(to: fake.launcher, atomically: true, encoding: .utf8)
            let after = await Task.detached { DecepticonWorkspace.launcher(["status", "--json"], timeout: 10) }.value
            #expect(after == nil)
            #expect(fake.calls == ["--version --no-update"])

            DecepticonPin.launcherOverride = fake.root.appendingPathComponent("bin/none")
            #expect(await Task.detached { DecepticonWorkspace.launcher(["--version"], timeout: 10) }.value == nil)
        }
    }

    @Test func aLauncherThatWritesALotDoesNotStallOrTimeOut() async throws {
        try await withStandIns { world in
            let fake = world.fake
            DecepticonWorkspace.runnerOverride = nil
            // Far more than a pipe holds, on both outputs, before it exits.
            try "#!/bin/sh\nhead -c 3000000 /dev/zero | tr '\\0' 'e' >&2\nhead -c 3000000 /dev/zero | tr '\\0' 'o'\n"
                .write(to: fake.launcher, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.launcher.path)
            DecepticonPin.launcherOverride = fake.launcher
            DecepticonPin.expectedOverride = DecepticonPin.sha256(of: fake.launcher)
            let output = try #require(await Task.detached { DecepticonWorkspace.launcher(["status", "--json"], timeout: 120) }.value)
            #expect(output.ok)
            #expect(!output.timedOut)
            #expect(output.truncated)
            #expect(output.stdout.count == 1 << 20)
        }
    }

    // MARK: The release's files, and the scope Tellurion writes (2.2.2)

    private func workspace(_ name: String) -> URL { DecepticonEnvironment.home.appendingPathComponent("workspace/\(name)") }

    @Test func installPlacesTheLauncherTheTwoFilesAndTheVersion() async throws {
        try await withStandIns { world in
            let fake = world.fake
            DecepticonWorkspace.runnerOverride = nil
            DecepticonPin.launcherOverride = fake.launcher
            try FileManager.default.createDirectory(at: fake.home, withIntermediateDirectories: true)
            let pinned = fake.root.appendingPathComponent("pinned")
            try Data("pinned launcher".utf8).write(to: pinned)
            DecepticonPin.expectedOverride = DecepticonPin.sha256(of: pinned)
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            let root = fake.root
            /// Serves each URL's own bytes, or `wrong` for the one named.
            func serve(wrong: String?) {
                DecepticonWorkspace.downloadOverride = { url in
                    asked.withLock { $0.append(url.absoluteString) }
                    let path = DecepticonFake.stackContents.keys.first { url.absoluteString.hasSuffix("/" + $0) }
                    let text = path.flatMap { $0 == wrong ? "not the release's\n" : DecepticonFake.stackContents[$0] } ?? "pinned launcher"
                    let file = root.appendingPathComponent("download-\(UUID().uuidString)")
                    try? Data(text.utf8).write(to: file)
                    return .success(file)
                }
            }
            let home = fake.home
            // A configuration file that isn't the release's: it is not kept, and the marker
            // that would make the launcher trust the folder is not written.
            serve(wrong: "docker-compose.yml")
            let refused = await Task.detached { DecepticonWorkspace.installAll(home: home) }.value
            guard case .failure(let failure) = refused else {
                Issue.record("a wrong file was installed")
                return
            }
            #expect(failure.message.contains("docker-compose.yml") && failure.message.contains("checksum differs"))
            #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("docker-compose.yml").path))
            #expect(!FileManager.default.fileExists(atPath: DecepticonStack.versionFile(home: home).path))
            #expect(DecepticonStack.problem(home: home, fresh: true) != nil)

            asked.withLock { $0 = [] }
            serve(wrong: nil)
            let done = await Task.detached { DecepticonWorkspace.installAll(home: home) }.value
            guard case .success = done else {
                Issue.record("the install failed")
                return
            }
            #expect(DecepticonStack.problem(home: home, fresh: true) == nil)
            #expect(try String(contentsOf: DecepticonStack.versionFile(home: home), encoding: .utf8) == "2.2.2\n")
            // The launcher was already the pinned one: only what was missing is fetched, each
            // by the release's commit.
            let commit = "/BitterSecurity/Decepticon/\(DecepticonPin.commit)/"
            #expect(asked.withLock { $0.count } == 2)
            #expect(asked.withLock { $0.allSatisfy { $0.hasPrefix("https://raw.githubusercontent.com" + commit) } })
            #expect(!asked.withLock { $0.joined() }.contains("latest"))

            // Nothing is fetched again once it is all there.
            asked.withLock { $0 = [] }
            _ = await Task.detached { DecepticonWorkspace.installAll(home: home) }.value
            #expect(asked.withLock { $0.isEmpty })
        }
    }

    @Test func nothingIsStartedFromFilesThatAreNotTheReleases() async throws {
        try await withStandIns { world in
            let model = world.model, home = DecepticonEnvironment.home
            defer { try? DecepticonFake.writeStack(to: home) }
            for breakIt in [
                { try "services: {latest: true}\n".write(to: home.appendingPathComponent("docker-compose.yml"), atomically: true, encoding: .utf8) },
                { try FileManager.default.removeItem(at: home.appendingPathComponent("config/litellm.yaml")) },
                { try FileManager.default.removeItem(at: DecepticonStack.versionFile(home: home)) },
                { try "latest\n".write(to: DecepticonStack.versionFile(home: home), atomically: true, encoding: .utf8) },
            ] {
                try DecepticonFake.writeStack(to: home)
                try breakIt()
                let form = DecepticonFake.form("not-the-release")
                let launched = await Task.detached { DecepticonWorkspace.bringUp(form, stoppingServices: true) }.value
                guard case .failure(let failure) = launched else {
                Issue.record("it launched")
                return
            }
                #expect(failure.message.contains("Tellurion starts nothing"))
                let opened = await Task.detached { DecepticonWorkspace.prepare(name: "not-the-release") }.value
                guard case .failure = opened else {
                Issue.record("it opened")
                return
            }
                #expect(DecepticonWorkspace.attachCommand(name: "not-the-release", continuing: false) == nil)
                // The page says so, and offers the rest of the install, not an engagement.
                model.apply(DecepticonWorkspace.look())
                #expect(model.state == .needsFiles)
                #expect(model.stackProblem != nil)
                model.form = form
                #expect(model.launchProblems().contains(DecepticonStack.cardTitle + "."))
            }
            // Nothing was written, made or run in any of them.
            #expect(world.recorder.calls.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: workspace("not-the-release").path))
            #expect(try env() == "DECEPTICON_MODEL_PROFILE=eco\n")
            try DecepticonFake.writeStack(to: home)
            model.apply(DecepticonWorkspace.look())
            #expect(model.state == .installed && model.stackProblem == nil)
        }
    }

    @Test func theScopeIsOnDiskBeforeAnyServiceStartsAndIsTheFormsOwnList() async throws {
        try await withStandIns { world in
            let model = world.model, folder = workspace("scoped")
            defer { try? FileManager.default.removeItem(at: folder) }
            let now = DecepticonFake.fixedNow
            DecepticonWorkspace.clockOverride = { now }
            let atServe = OSAllocatedUnfairLock<DecepticonScope?>(initialState: nil)
            world.recorder.onServe = { atServe.withLock { $0 = DecepticonScope.read(name: "scoped") } }
            let asked = OSAllocatedUnfairLock(initialState: [[String]]())
            DecepticonWorkspace.sessionOverride = { form in
                asked.withLock { $0 = [form.targets, form.exclusions] }
                return .success("thread-7")
            }
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            var form = DecepticonFake.form("scoped")
            form.target = "https://Staging.Example.com:8443/login"
            form.alsoInScope = "10.0.0.77/24, api.example.com"
            form.hours = 3
            model.form = form
            let confirmed = (form.targets, form.exclusions)
            #expect(confirmed.0 == ["staging.example.com", "10.0.0.0/24", "api.example.com"])
            model.launch()
            await until("the launch finished") { model.launchStep == nil && model.run != nil }

            // When `serve` was asked for, the file was there already, with exactly the lists
            // the form showed beside the authorization box.
            let seen = try #require(atServe.withLock { $0 })
            #expect(seen.targets == confirmed.0 && seen.exclusions == confirmed.1)
            let after = try #require(DecepticonScope.read(name: "scoped"))
            #expect(after == seen)
            // The start tool is given the same lists.
            #expect(asked.withLock { $0 } == [confirmed.0, confirmed.1])
            // The time limit is the end of the scope's authorized time, counted from Launch.
            #expect(after.windows.map(\.end) == [now.addingTimeInterval(3 * 3600)])
            #expect(model.run?.deadline == now.addingTimeInterval(3 * 3600))
            #expect(model.run?.thread == "thread-7")
            let mode = (try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int ?? 0) & 0o777
            #expect(mode == 0o700)
            // It is listed as an engagement with a scope from now on, and can't be made twice.
            model.form = form
            #expect(model.launchProblems().contains { $0.contains("already has a scope") })
        }
    }

    @Test func aLaunchThatStartedNothingLeavesNoEngagementBehind() async throws {
        try await withStandIns { world in
            let model = world.model
            world.recorder.failing = ["serve"]
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.form = DecepticonFake.form("left-nothing")
            model.launch()
            await until("the launch finished") { model.launchStep == nil }
            #expect(model.alert?.hasPrefix("Decepticon's services didn't start.") == true)
            #expect(!FileManager.default.fileExists(atPath: workspace("left-nothing").path))
            // The name is free for the next try.
            world.recorder.failing = []
            model.form = DecepticonFake.form("left-nothing")
            #expect(model.launchProblems().isEmpty)
            // But a folder the services wrote into by then is not Tellurion's to delete.
            world.recorder.failing = ["serve"]
            let folder = workspace("left-something")
            defer { try? FileManager.default.removeItem(at: folder) }
            world.recorder.onServe = { try? "x".write(to: folder.appendingPathComponent("trace.log"), atomically: true, encoding: .utf8) }
            model.form = DecepticonFake.form("left-something")
            model.launch()
            await until("the second launch finished") { model.launchStep == nil }
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("plan/roe.json").path))
        }
    }

    @Test func aScopeThatIsNotTheOneConfirmedEndsTheRun() async throws {
        try await withStandIns { world in
            let model = world.model, folder = workspace("swapped")
            defer { try? FileManager.default.removeItem(at: folder) }
            // While the run is being started, the file becomes another scope.
            DecepticonWorkspace.sessionOverride = { _ in
                let wider = #"{"engagement_name":"swapped","machine_enforcement":{"in_scope":["*"],"out_of_scope":[]}}"#
                try? wider.write(to: folder.appendingPathComponent("plan/roe.json"), atomically: true, encoding: .utf8)
                return .success("thread-1")
            }
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.form = DecepticonFake.form("swapped")
            model.launch()
            await until("the launch finished") { model.launchStep == nil }
            #expect(model.run == nil)
            #expect(world.consoles().isEmpty)
            #expect(model.alert?.contains("no longer the one Tellurion wrote") == true)
            #expect(model.alert?.contains("cancelled") == true)
            #expect(world.recorder.calls.last { $0.first == "cancel" } == ["cancel", "swapped"])
        }
    }

    @Test func aStartThatDidNotAnswerIsCancelledAndNotCalledARun() async throws {
        try await withStandIns { world in
            let model = world.model, folder = workspace("silent")
            defer { try? FileManager.default.removeItem(at: folder) }
            DecepticonWorkspace.sessionOverride = { _ in .failure(.init(message: "Decepticon didn't answer when asked to start the run.")) }
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.form = DecepticonFake.form("silent")
            model.launch()
            await until("the launch finished") { model.launchStep == nil }
            #expect(model.run == nil)
            #expect(world.consoles().isEmpty)
            #expect(world.recorder.count(of: ["cancel", "silent"]) == 1)
            // The services started, so the engagement stays, with its scope, to be opened.
            #expect(DecepticonScope.read(name: "silent") != nil)
        }
    }

    @Test func aStartThatOutlastsTheTimeLimitRunsNothing() async throws {
        try await withStandIns { world in
            let model = world.model
            let ticks = OSAllocatedUnfairLock(initialState: 0)
            // The first look at the clock is the launch; by the second, three hours have gone.
            DecepticonWorkspace.clockOverride = {
                let tick = ticks.withLock { value -> Int in
                    value += 1
                    return value
                }
                return DecepticonFake.fixedNow.addingTimeInterval(tick == 1 ? 0 : 3 * 3600)
            }
            let started = OSAllocatedUnfairLock(initialState: false)
            DecepticonWorkspace.sessionOverride = { _ in
                started.withLock { $0 = true }
                return .success("thread-1")
            }
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.form = DecepticonFake.form("too-late")
            model.launch()
            await until("the launch finished") { model.launchStep == nil }
            #expect(model.alert == DecepticonWorkspace.tookTooLong)
            #expect(!started.withLock { $0 })
            #expect(model.run == nil)
            #expect(!FileManager.default.fileExists(atPath: workspace("too-late").path))
        }
    }

    @Test func anEngagementWhoseAuthorizedTimeIsOverIsNotOpened() async throws {
        try await withStandIns { world in
            let model = world.model, folder = workspace("over")
            defer { try? FileManager.default.removeItem(at: folder) }
            // Made three hours ago with a two-hour limit.
            _ = try DecepticonScope.create(name: "over", targets: ["staging.example.com"], exclusions: [], hours: 2,
                                           now: Date().addingTimeInterval(-3 * 3600))
            try "DECEPTICON_BUDGET__ENGAGEMENT_USD=10\nDECEPTICON_BUDGET__PER_AGENT_USD=5\nDECEPTICON_HITL__ENABLED=true\n"
                .write(to: DecepticonEnvironment.file(), atomically: true, encoding: .utf8)
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.ask(toOpen: .init(name: "over", ready: true), continuing: true)
            let asked = try #require(model.opening)
            #expect(asked.scope?.authorized() == false)
            #expect(model.openProblems(asked, authorized: true) == [DecepticonWorkspace.timeOver("over")])
            model.open(asked, authorized: true)
            await settle()
            #expect(world.recorder.calls.isEmpty)
            #expect(world.consoles().isEmpty)
            #expect(model.run == nil)
        }
    }

    @Test func aScopeThatChangedSinceItWasShownIsAskedAboutAgain() async throws {
        try await withStandIns { world in
            let model = world.model
            let (engagement, folder) = try saved("shown", env: "DECEPTICON_BUDGET__ENGAGEMENT_USD=10\nDECEPTICON_BUDGET__PER_AGENT_USD=5\nDECEPTICON_HITL__ENABLED=true\n")
            defer { try? FileManager.default.removeItem(at: folder) }
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.ask(toOpen: engagement, continuing: false)
            let asked = try #require(model.opening)
            #expect(model.openProblems(asked, authorized: true).isEmpty)
            let wider: [String: Any] = ["machine_enforcement": ["in_scope": ["staging.example.com", "bank.example.com"], "out_of_scope": []]]
            try JSONSerialization.data(withJSONObject: wider).write(to: folder.appendingPathComponent("plan/roe.json"))
            #expect(model.openProblems(asked, authorized: true).first?.contains("changed since it was shown") == true)
            model.open(asked, authorized: true)
            await settle()
            #expect(world.consoles().isEmpty)
        }
    }

    // MARK: What 2.2.2 asks about, its setup, Docker, and the pages

    /// The two requests of the contract's sample, as 2.2.2 writes them (`hitl.py`): a shell
    /// command, which runs unanswered, and a credential dump, which doesn't.
    private static let shell = #"{"kind":"approval_request","request_id":"0b7a6c1e-2f55-4d0b-9a57-0c1d5f0e8a11","engagement_name":"asks","agent_name":"exploit","tool_name":"bash","tool_args_redacted":{"command":"nmap -sV app.example.com"},"matched_rule":{"technique_tag":null,"tool_pattern":"^bash$","timeout_seconds":120,"default_on_timeout":"allow"},"reason":"(informational) bash invocation logged for audit only.","created_at":CREATED,"metadata":{}}"#
    private static let dump = #"{"kind":"approval_request","request_id":"5d0f2a44-8c1b-4e0e-b3a1-7f6f5d2c9e10","engagement_name":"asks","agent_name":"postexploit","tool_name":"bash","tool_args_redacted":{},"matched_rule":{"technique_tag":"T1003","tool_pattern":null,"timeout_seconds":300,"default_on_timeout":"deny"},"reason":"Credential dumping","created_at":CREATED,"metadata":{}}"#

    @Test func aShellCommandThatRunsUnansweredIsListedButDoesNotCallForYou() async throws {
        try await withStandIns { world in
            let model = world.model, folder = workspace("asks")
            defer { try? FileManager.default.removeItem(at: folder) }
            let approvals = DecepticonApprovals.folder(name: "asks")
            try FileManager.default.createDirectory(at: approvals, withIntermediateDirectories: true)
            let now = String(Date().timeIntervalSince1970)
            func write(_ lines: [String]) throws {
                try (lines.map { $0.replacingOccurrences(of: "CREATED", with: now) }.joined(separator: "\n") + "\n")
                    .write(to: approvals.appendingPathComponent("requests.jsonl"), atomically: true, encoding: .utf8)
            }
            try write([Self.shell])
            model.setRun(.init(name: "asks", thread: "t", started: Date(), deadline: Date().addingTimeInterval(3600)))
            await until("the shell request is listed") { model.approvals.count == 1 }
            let shell = try #require(model.approvals.first)
            // Listed with what really happens, and with both buttons' worth: a Deny is written.
            #expect(shell.silence == .runs)
            #expect(shell.silenceText == "No answer in 2 minutes: it runs. Deny stops it.")
            #expect(DecepticonNeeds.shared.count == 0)
            #expect(world.notes().isEmpty)

            try write([Self.shell, Self.dump])
            model.watch()
            await until("the dump request is listed") { model.approvals.count == 2 }
            let dump = try #require(model.approvals.last)
            #expect(dump.silence == .refuses && dump.silenceText == "No answer in time is a refusal.")
            #expect(DecepticonNeeds.shared.count == 1)
            #expect(world.notes().count == 1)

            // Nothing is answered for the user, the one that runs anyway included.
            let decisions = approvals.appendingPathComponent("decisions.jsonl")
            #expect(!FileManager.default.fileExists(atPath: decisions.path))
            model.decide(shell, allow: false)
            let line = try String(contentsOf: decisions, encoding: .utf8)
            #expect(line.contains(#""action":"deny""#) && line.contains(shell.id))
            #expect(model.approvals.map(\.id) == [dump.id])
        }
    }

    @Test func setupRunsThePinnedLauncherByItsFullPathAndShowsThatLine() async throws {
        try await withStandIns { world in
            let model = world.model
            let line = try #require(DecepticonWorkspace.setupCommand())
            // Not "decepticon onboard": ~/.local/bin is on nobody's PATH by Tellurion's doing.
            #expect(line == "\(DecepticonEnvironment.consolePrefix()) '\(DecepticonPin.launcher.path)' onboard --no-update")
            #expect(line.hasPrefix("/usr/bin/env -u GHOSTTY_EXTREME_EVENT_TOKEN -u TELLURION_VENICE_TOKEN "))
            #expect(DecepticonPin.launcher.path.hasPrefix("/"))
            // Only where setup is what's missing, and only on the click.
            for look in [Look(standing: .missing, setUp: false, services: nil), Look(standing: .pinned, setUp: true, services: [])] {
                model.apply(look)
                model.runSetup()
            }
            #expect(world.consoles().isEmpty)
            model.apply(Look(standing: .pinned, setUp: false, services: nil))
            #expect(model.state == .needsSetup)
            #expect(world.consoles().isEmpty)
            model.runSetup()
            // What is typed is the line that is shown, and Tellurion runs nothing itself.
            #expect(world.consoles() == [line + "\n"])
            #expect(model.page == .console)
            #expect(world.recorder.calls.isEmpty)
        }
    }

    @Test func setupIsNotOfferedWithALauncherThatIsNotThePinnedOne() async throws {
        try await withStandIns { world in
            DecepticonWorkspace.runnerOverride = nil
            try world.fake.writeLauncher()
            DecepticonPin.launcherOverride = world.fake.launcher
            DecepticonPin.expectedOverride = String(repeating: "0", count: 64)
            #expect(DecepticonWorkspace.setupCommand() == nil)
            DecepticonPin.expectedOverride = DecepticonPin.sha256(of: world.fake.launcher)
            #expect(DecepticonWorkspace.setupCommand()?.contains("'\(world.fake.launcher.path)' onboard --no-update") == true)
            #expect(world.fake.calls.isEmpty)
        }
    }

    @Test func beforeItIsInstalledThereIsNoFormAndNoConsole() async throws {
        try await withStandIns { world in
            let model = world.model
            model.apply(Look(standing: .missing, setUp: false, services: nil))
            for page in [DecepticonWorkspace.Page.new, .console] {
                model.trigger(page: page)
                #expect(model.page == .overview)
            }
            model.openConsole()
            #expect(world.consoles().isEmpty && model.page == .overview)
            model.trigger(page: .diagnostics)
            #expect(model.page == .diagnostics)
            // Installed and set up: both are there. If the launcher then goes, so do they.
            model.apply(Look(standing: .pinned, setUp: true, services: []))
            model.trigger(page: .new)
            #expect(model.page == .new)
            model.apply(Look(standing: .other, setUp: true, services: nil))
            #expect(model.page == .overview)
            #expect(world.recorder.calls(of: ["serve", "stop", "cancel"]).isEmpty)
        }
    }

    @Test func aStoppedDockerIsSaidByTheDockerLineNotByAGuess() async throws {
        try await withStandIns { world in
            let model = world.model
            model.apply(Look(standing: .pinned, setUp: true, services: [], docker: .running))
            #expect(model.docker == .running)
            // Two looks without an answer, Docker's state not known: the old question.
            for _ in 0..<2 { model.apply(Look(standing: .pinned, setUp: true, services: nil)) }
            #expect(model.alert == DecepticonWorkspace.unanswered)
            // Known to be stopped: the page says that instead.
            model.apply(Look(standing: .pinned, setUp: true, services: nil, docker: .stopped))
            #expect(model.alert == nil)
            #expect(DecepticonDocker.text(model.docker) == DecepticonDocker.stoppedText)
            // Seen before anything is installed, too.
            model.apply(Look(standing: .missing, setUp: false, services: nil, docker: .missing))
            #expect(model.state == .notInstalled)
            #expect(DecepticonDocker.text(model.docker) == DecepticonDocker.missingText)
        }
    }
}
