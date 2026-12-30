import Foundation
import os
import Testing

@testable import Ghostty

extension DecepticonWorkspaceTests {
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
}
