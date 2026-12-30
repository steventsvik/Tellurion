import Foundation
import os
import Testing

@testable import Ghostty

/// A launch and the images its services need: looked for, and downloaded, before the scope
/// file and its time limit are written. The launcher, Docker and the run are stand-ins.
extension DecepticonWorkspaceTests {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [[String]] = []
        private var up = false
        /// Whether `status` answers with a service that runs.
        var running: Bool {
            get { lock.withLock { up } }
            set { lock.withLock { up = newValue } }
        }
        var all: [[String]] { lock.withLock { kept } }
        var verbs: [String] { all.compactMap(\.first) }
        func answer(_ given: [String]) -> ProcessRunner.Output? {
            let arguments = given.filter { $0 != "--no-update" }
            lock.withLock { kept.append(arguments) }
            var text = ""
            if arguments.first == "status" { text = running ? #"[{"Service":"litellm","State":"running"}]"# : "[]" }
            return ProcessRunner.Output(status: 0, stdout: Data(text.utf8), stderr: Data())
        }
    }

    private struct Lab {
        let home: URL
        let calls: Calls
        func scope(_ name: String) -> Bool { DecepticonScope.exists(name: name, home: home) }
        func folder(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: home.appendingPathComponent("workspace/\(name)").path)
        }
        var env: String { (try? String(contentsOf: home.appendingPathComponent(".env"), encoding: .utf8)) ?? "" }
        /// A launch as the window makes it, in this lab's folder. Off the main thread.
        func bringUp(_ name: String, downloading: @escaping @Sendable () -> Void = {},
                     step: @escaping @Sendable (String) -> Void = { _ in }) async -> Result<DecepticonWorkspace.Started, DecepticonSession.Failure> {
            let home = home
            return await Task.detached {
                DecepticonWorkspace.bringUp(DecepticonFake.form(name), home: home, downloading: downloading, step: step)
            }.value
        }
    }

    private nonisolated static let untouched = "DECEPTICON_MODEL_PROFILE=eco\n"

    /// A folder of its own with a finished install's files, and stand-ins for everything a
    /// launch would run. Docker is whatever the test puts in `imagesOverride`.
    private func withLab(_ body: (Lab) async throws -> Void) async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("decepticon-lab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Self.untouched.write(to: home.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try DecepticonFake.writeStack(to: home)
        let calls = Calls()
        DecepticonStack.filesOverride = DecepticonFake.stackFiles
        DecepticonWorkspace.runnerOverride = { calls.answer($0) }
        DecepticonWorkspace.sessionOverride = { _ in .success("thread-1") }
        DecepticonWorkspace.clockOverride = { DecepticonFake.fixedNow }
        DecepticonWorkspace.openDownload()
        defer {
            DecepticonStack.filesOverride = nil
            DecepticonWorkspace.runnerOverride = nil
            DecepticonWorkspace.sessionOverride = nil
            DecepticonWorkspace.clockOverride = nil
            DecepticonWorkspace.imagesOverride = nil
            DecepticonWorkspace.openDownload()
            try? FileManager.default.removeItem(at: home)
        }
        try await body(Lab(home: home, calls: calls))
    }

    private func reached(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<1200 where !condition() { try? await Task.sleep(nanoseconds: 25_000_000) }
        #expect(condition(), "\(what)")
    }

    private func message(_ result: Result<DecepticonWorkspace.Started, DecepticonSession.Failure>) -> String? {
        if case .failure(let failure) = result { return failure.message }
        return nil
    }

    @Test func imagesThatAreHereDelayNothingAndTheLaunchGoesOn() async throws {
        try await withLab { lab in
            let asked = OSAllocatedUnfairLock(initialState: 0)
            DecepticonWorkspace.imagesOverride = { _, _ in
                asked.withLock { $0 += 1 }
                return .present
            }
            let downloads = OSAllocatedUnfairLock(initialState: 0)
            let result = await lab.bringUp("here", downloading: { downloads.withLock { $0 += 1 } })
            let started = try result.get()
            #expect(started.thread == "thread-1")
            #expect(asked.withLock { $0 } == 1)
            // No download began, so there was nothing to stop.
            #expect(downloads.withLock { $0 } == 0)
            #expect(lab.scope("here"))
            #expect(lab.calls.verbs == ["status", "serve"])
        }
    }

    @Test func theDownloadIsOverBeforeTheScopeAndItsTimeAreWritten() async throws {
        try await withLab { lab in
            // The download takes two hours of an engagement that is allowed one.
            let now = OSAllocatedUnfairLock(initialState: DecepticonFake.fixedNow)
            DecepticonWorkspace.clockOverride = { now.withLock { $0 } }
            let seen = OSAllocatedUnfairLock(initialState: [String]())
            DecepticonWorkspace.imagesOverride = { began, step in
                began()
                step(DecepticonImages.progress(done: 0, of: 6))
                // While it runs there is no scope, no folder, no key of Tellurion's in `.env`,
                // and no service was asked to start.
                seen.withLock {
                    $0 = [lab.scope("slow") ? "scope" : "", lab.folder("slow") ? "folder" : "",
                          lab.env == Self.untouched ? "" : "env", lab.calls.verbs.contains("serve") ? "serve" : ""]
                }
                now.withLock { $0 = $0.addingTimeInterval(2 * 3600) }
                return .pulled
            }
            let steps = OSAllocatedUnfairLock(initialState: [String]())
            let downloads = OSAllocatedUnfairLock(initialState: 0)
            let result = await lab.bringUp("slow", downloading: { downloads.withLock { $0 += 1 } },
                                           step: { text in steps.withLock { $0.append(text) } })
            let started = try result.get()
            #expect(seen.withLock { $0 } == ["", "", "", ""])
            #expect(downloads.withLock { $0 } == 1)
            // The time limit counts from when the scope was written, after the download: all of
            // it is still ahead. The clock was not moved; it was read later.
            let hours = TimeInterval(DecepticonFake.form("slow").hours)
            #expect(started.until == DecepticonFake.fixedNow.addingTimeInterval(2 * 3600 + hours * 3600))
            #expect(lab.scope("slow"))
            // The scope is on disk before any service starts, as before. After a download the
            // services are asked about once more.
            #expect(lab.calls.verbs == ["status", "status", "serve"])
            let told = steps.withLock { $0 }
            #expect(told.first == DecepticonImages.progress(done: 0, of: 6))
            #expect(told.dropFirst().first == "Writing the limits…")
        }
    }

    @Test func aDownloadThatFailsLeavesNothingBehind() async throws {
        try await withLab { lab in
            let said = DecepticonImages.failure(["ghcr.io/bittersecurity/decepticon-langgraph:2.2.2"],
                                                ProcessRunner.Output(status: 1, stdout: Data(), stderr: Data("manifest unknown\n".utf8)))
            DecepticonWorkspace.imagesOverride = { _, _ in .failed(said) }
            let result = await lab.bringUp("no-images")
            #expect(message(result) == said)
            #expect(said.contains("decepticon-langgraph:2.2.2") && said.contains("manifest unknown"))
            #expect(!lab.scope("no-images") && !lab.folder("no-images"))
            #expect(lab.env == Self.untouched)
            // Nothing was started, stopped or cancelled: there was nothing to.
            #expect(lab.calls.verbs == ["status"])
        }
    }

    @Test func aStoppedDownloadLeavesNoEngagement() async throws {
        try await withLab { lab in
            DecepticonWorkspace.imagesOverride = { began, _ in
                began()
                return .cancelled
            }
            let result = await lab.bringUp("stopped")
            #expect(message(result) == DecepticonImages.cancelledText)
            #expect(!lab.scope("stopped") && !lab.folder("stopped"))
            #expect(lab.env == Self.untouched)
            #expect(lab.calls.verbs == ["status"])
        }
    }

    @Test func servicesStartedDuringTheDownloadStopTheLaunch() async throws {
        try await withLab { lab in
            // Free when the launch began; something else starts them while the images come.
            DecepticonWorkspace.imagesOverride = { began, _ in
                began()
                lab.calls.running = true
                return .pulled
            }
            let result = await lab.bringUp("taken")
            #expect(message(result) == DecepticonWorkspace.servicesRunning)
            #expect(!lab.scope("taken") && !lab.folder("taken"))
            #expect(lab.env == Self.untouched)
            // Asked before the download and again after it, and nothing else.
            #expect(lab.calls.verbs == ["status", "status"])
        }
    }

    @Test func servicesStartedDuringTheDownloadAreStoppedWhenTheUserSaidSo() async throws {
        try await withLab { lab in
            DecepticonWorkspace.imagesOverride = { began, _ in
                began()
                lab.calls.running = true
                return .pulled
            }
            let home = lab.home
            let result = await Task.detached {
                DecepticonWorkspace.bringUp(DecepticonFake.form("stops-them"), home: home, stoppingServices: true)
            }.value
            _ = try result.get()
            // Found running only at the second look, and stopped before `serve`, with the
            // scope already on disk.
            #expect(lab.calls.verbs == ["status", "status", "stop", "serve"])
            #expect(lab.scope("stops-them"))
        }
    }

    @Test func aStopAskedAsTheDownloadEndsStillStopsTheLaunch() async throws {
        try await withLab { lab in
            // The download finishes, and the stop arrives before the launch goes on: the
            // download itself never saw it.
            DecepticonWorkspace.imagesOverride = { began, _ in
                began()
                _ = DecepticonWorkspace.askDownloadToStop()
                return .pulled
            }
            let result = await lab.bringUp("late-stop")
            #expect(message(result) == DecepticonImages.cancelledText)
            #expect(!lab.scope("late-stop") && !lab.folder("late-stop"))
            #expect(lab.env == Self.untouched)
            #expect(!lab.calls.verbs.contains("serve") && !lab.calls.verbs.contains("stop"))
            // The same with images that were here all along.
            DecepticonWorkspace.openDownload()
            DecepticonWorkspace.imagesOverride = { _, _ in
                _ = DecepticonWorkspace.askDownloadToStop()
                return .present
            }
            #expect(message(await lab.bringUp("late-stop")) == DecepticonImages.cancelledText)
            #expect(!lab.folder("late-stop"))
        }
    }

    @Test func aStopAfterTheDownloadIsOverIsNotTaken() async throws {
        try await withLab { lab in
            DecepticonWorkspace.imagesOverride = { began, _ in
                began()
                return .pulled
            }
            // Asked while the run is being started: long after the download.
            let taken = OSAllocatedUnfairLock(initialState: true)
            DecepticonWorkspace.sessionOverride = { _ in
                taken.withLock { $0 = DecepticonWorkspace.askDownloadToStop() }
                return .success("thread-1")
            }
            let started = try (await lab.bringUp("too-late")).get()
            #expect(started.thread == "thread-1")
            #expect(!taken.withLock { $0 })
            // Nothing was marked as stopped, so nothing later can read it as a stop.
            #expect(!DecepticonWorkspace.downloadStopAsked)
            #expect(DecepticonWorkspace.downloadGate.withLock { $0 } == .init(stopAsked: false, over: true))
            #expect(lab.scope("too-late"))
            // A new launch can be stopped again.
            DecepticonWorkspace.openDownload()
            #expect(DecepticonWorkspace.askDownloadToStop())
        }
    }

    @Test func aChangedComposeFileStopsTheLaunchBeforeTheImages() async throws {
        try await withLab { lab in
            let asked = OSAllocatedUnfairLock(initialState: 0)
            DecepticonWorkspace.imagesOverride = { _, _ in
                asked.withLock { $0 += 1 }
                return .present
            }
            try "services: {other: {image: elsewhere/latest}}\n".write(to: lab.home.appendingPathComponent("docker-compose.yml"),
                                                                     atomically: true, encoding: .utf8)
            let result = await lab.bringUp("changed")
            #expect(message(result)?.contains("docker-compose.yml") == true)
            #expect(asked.withLock { $0 } == 0)
            #expect(!lab.scope("changed") && !lab.folder("changed"))
            #expect(lab.calls.verbs.isEmpty)
        }
    }

    @Test func aSlowStartAfterADownloadSaysSo() async throws {
        try await withLab { lab in
            // The clock is read when the scope is written and again after the services start.
            let ticks = OSAllocatedUnfairLock(initialState: 0)
            DecepticonWorkspace.clockOverride = {
                let tick = ticks.withLock { value -> Int in
                    value += 1
                    return value
                }
                return DecepticonFake.fixedNow.addingTimeInterval(tick == 1 ? 0 : 30 * 3600)
            }
            DecepticonWorkspace.imagesOverride = { _, _ in .pulled }
            #expect(message(await lab.bringUp("first")) == DecepticonWorkspace.tookTooLongAfterDownload)
            #expect(!lab.folder("first"))
            ticks.withLock { $0 = 0 }
            DecepticonWorkspace.imagesOverride = { _, _ in .present }
            #expect(message(await lab.bringUp("again")) == DecepticonWorkspace.tookTooLong)
            #expect(DecepticonWorkspace.tookTooLongAfterDownload.contains("first start after the images were downloaded"))
            #expect(DecepticonWorkspace.tookTooLong.contains("a download wasn't the reason"))
        }
    }

    // MARK: The window

    @Test func theWindowCanStopADownloadAndNothingElse() async throws {
        let model = DecepticonWorkspace.shared
        let home = DecepticonEnvironment.home
        let hadHome = FileManager.default.fileExists(atPath: home.path)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Self.untouched.write(to: DecepticonEnvironment.file(), atomically: true, encoding: .utf8)
        try DecepticonFake.writeStack(to: home)
        let calls = Calls()
        DecepticonStack.filesOverride = DecepticonFake.stackFiles
        DecepticonWorkspace.runnerOverride = { calls.answer($0) }
        DecepticonWorkspace.sessionOverride = { _ in .success("thread-1") }
        DecepticonWorkspace.consoleOverride = { _ in }
        DecepticonWorkspace.notifyOverride = { _, _ in }
        // A download that goes on until it is told to stop.
        DecepticonWorkspace.imagesOverride = { began, step in
            began()
            step(DecepticonImages.progress(done: 1, of: 6))
            for _ in 0..<400 where !DecepticonWorkspace.downloadStopAsked { usleep(10_000) }
            return DecepticonWorkspace.downloadStopAsked ? .cancelled : .failed("never stopped")
        }
        defer {
            model.setRun(nil)
            model.form = DecepticonLaunch()
            model.dismissAlert()
            DecepticonStack.filesOverride = nil
            DecepticonWorkspace.runnerOverride = nil
            DecepticonWorkspace.sessionOverride = nil
            DecepticonWorkspace.consoleOverride = nil
            DecepticonWorkspace.notifyOverride = nil
            DecepticonWorkspace.imagesOverride = nil
            DecepticonWorkspace.openDownload()
            if !hadHome { try? FileManager.default.removeItem(at: home) }
        }
        model.setRun(nil)
        model.dismissAlert()
        model.apply(DecepticonWorkspace.Look(standing: .pinned, setUp: true, services: []))
        // Not downloading: there is nothing to stop.
        model.stopDownload()
        #expect(!DecepticonWorkspace.downloadStopAsked)
        model.form = DecepticonFake.form("stop-download")
        model.launch()
        #expect(!model.downloading)
        await reached("the download began") { model.downloading }
        #expect(model.launchStep == DecepticonImages.progress(done: 1, of: 6))
        model.stopDownload()
        await reached("the launch finished") { model.launchStep == nil }
        #expect(!model.downloading)
        #expect(model.alert == DecepticonImages.cancelledText)
        #expect(model.run == nil)
        #expect(!DecepticonScope.exists(name: "stop-download"))
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("workspace/stop-download").path))
        #expect(!calls.verbs.contains("serve"))
        // The next launch starts with nothing stopped. Its download ends, and the launch waits
        // at the run's start while Stop is pressed: too late, so the button goes and the
        // launch is not told it was stopped.
        let hold = DispatchSemaphore(value: 0)
        let waiting = OSAllocatedUnfairLock(initialState: false)
        DecepticonWorkspace.imagesOverride = { began, step in
            began()
            step(DecepticonImages.progress(done: 6, of: 6))
            return .pulled
        }
        DecepticonWorkspace.sessionOverride = { _ in
            waiting.withLock { $0 = true }
            hold.wait()
            return .success("thread-1")
        }
        model.dismissAlert()
        model.form = DecepticonFake.form("after-stop")
        model.launch()
        await reached("the run is being started") { waiting.withLock { $0 } }
        let step = model.launchStep
        model.stopDownload()
        #expect(!model.downloading)
        #expect(model.launchStep == step && step != "Stopping the download…")
        hold.signal()
        await reached("the second launch finished") { model.launchStep == nil }
        #expect(model.run?.name == "after-stop")
        #expect(model.alert == nil)
        #expect(!model.downloading)
    }
}
