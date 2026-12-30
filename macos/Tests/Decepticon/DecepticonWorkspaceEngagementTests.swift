import Foundation
import os
import Testing

@testable import Ghostty

extension DecepticonWorkspaceTests {
    // MARK: Saved engagements and the limits in .env

    func saved(_ name: String, env: String) throws -> (DecepticonWorkspace.Engagement, URL) {
        let folder = DecepticonEnvironment.home.appendingPathComponent("workspace/\(name)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("plan"), withIntermediateDirectories: true)
        let scope: [String: Any] = ["machine_enforcement": ["in_scope": ["staging.example.com"], "out_of_scope": []]]
        try JSONSerialization.data(withJSONObject: scope).write(to: folder.appendingPathComponent("plan/roe.json"))
        try env.write(to: DecepticonEnvironment.file(), atomically: true, encoding: .utf8)
        return (.init(name: name, ready: true), folder)
    }

    func env() throws -> String { try String(contentsOf: DecepticonEnvironment.file(), encoding: .utf8) }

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
}
