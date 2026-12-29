import Foundation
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
        #expect(engagements.map(\.scopeNote) == [
            "Scope loaded; Red can start.", "Scope needs review before Red.", "Scope needs review before Red.",
        ])
    }

    @Test func doctorOnlyReportsAFailedChecksObject() {
        #expect(DecepticonWorkspace.doctorProblem(#"{"ok":false}"#))
        #expect(!DecepticonWorkspace.doctorProblem(#"{"ok":true}"#))
        #expect(!DecepticonWorkspace.doctorProblem(#"{"checks":[]}"#))
        #expect(!DecepticonWorkspace.doctorProblem("not JSON"))
    }

    @Test func everyWorkspacePageIsReachable() {
        #expect(DecepticonWorkspace.Page.allCases == [.overview, .new, .engagements, .console, .diagnostics])
        #expect(DecepticonWorkspace.Page.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.symbol.isEmpty })
    }

    // MARK: Looks

    private typealias Look = DecepticonWorkspace.Look
    private let up = [DecepticonWorkspace.Service(name: "litellm", state: "running", health: "healthy")]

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

        func answer(_ arguments: [String]) -> ProcessRunner.Output? {
            lock.withLock { kept.append(arguments) }
            let verb = arguments.first ?? ""
            if verb == "serve" { hold?.wait() }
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
        if !DecepticonEnvironment.isSetUp() {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try "DECEPTICON_MODEL_PROFILE=eco\n".write(to: DecepticonEnvironment.file(), atomically: true, encoding: .utf8)
        }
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
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 25_000_000) }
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
            model.launch()
            // The box is for one launch: unticked the moment it begins.
            #expect(!model.form.authorized)
            await until("the launch finished") { model.launchStep == nil && model.run != nil }

            let calls = Array(world.recorder.calls(of: ["status", "stop", "serve"]).prefix(3))
            #expect(calls == [["status", "--json"], ["stop"], ["serve", "--engagement", "in-order", "--no-update"]])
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

            model.ask(toOpen: engagement, continuing: true)
            asked = try #require(model.opening)
            model.open(asked, authorized: true)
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
            #expect(world.notes() == ["Decepticon asks before an action"])
            // Looking again doesn't notify again, and writes no decision by itself.
            model.watch()
            await settle()
            #expect(world.notes().count == 1)
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("decisions.jsonl").path))

            model.decide(model.approvals[0], allow: false)
            #expect(model.approvals.isEmpty)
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

    @Test func installPutsOnlyThePinnedLauncherInPlace() async throws {
        try await withStandIns { world in
            let model = world.model, fake = world.fake
            DecepticonWorkspace.runnerOverride = nil
            DecepticonPin.launcherOverride = fake.launcher
            let good = fake.root.appendingPathComponent("good"), bad = fake.root.appendingPathComponent("bad")
            try Data("pinned launcher".utf8).write(to: good)
            try Data("something else".utf8).write(to: bad)
            DecepticonPin.expectedOverride = try #require(DecepticonPin.sha256(of: good))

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

            DecepticonPin.expectedOverride = try #require(DecepticonPin.sha256(of: fake.launcher))
            let output = await Task.detached { DecepticonWorkspace.launcher(["--version"], timeout: 10) }.value
            #expect(output?.text == "Decepticon 2.2.2\n")
            #expect(fake.calls == ["--version"])

            // Changed after it was checked: the next run is refused.
            try "#!/bin/sh\necho changed >> '\(fake.log.path)'\n".write(to: fake.launcher, atomically: true, encoding: .utf8)
            let after = await Task.detached { DecepticonWorkspace.launcher(["status", "--json"], timeout: 10) }.value
            #expect(after == nil)
            #expect(fake.calls == ["--version"])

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
            DecepticonPin.expectedOverride = try #require(DecepticonPin.sha256(of: fake.launcher))
            let started = Date()
            let output = try #require(await Task.detached { DecepticonWorkspace.launcher(["status", "--json"], timeout: 30) }.value)
            #expect(output.ok)
            #expect(!output.timedOut)
            #expect(output.truncated)
            #expect(output.stdout.count == 1 << 20)
            #expect(Date().timeIntervalSince(started) < 20)
        }
    }
}
