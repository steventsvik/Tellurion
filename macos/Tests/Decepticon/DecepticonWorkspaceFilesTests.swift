import Foundation
import os
import Testing

@testable import Ghostty

extension DecepticonWorkspaceTests {
    // MARK: The release's files, and the scope Tellurion writes (2.2.2)

    func workspace(_ name: String) -> URL { DecepticonEnvironment.home.appendingPathComponent("workspace/\(name)") }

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
}
