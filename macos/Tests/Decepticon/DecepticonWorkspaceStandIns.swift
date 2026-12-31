import Foundation
import os
import Testing

@testable import Ghostty

extension DecepticonWorkspaceTests {
    // MARK: With stand-ins

    final class Recorder: @unchecked Sendable {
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

    struct World {
        let model: DecepticonWorkspace
        let recorder: Recorder
        let fake: DecepticonFake
        let consoles: () -> [String?]
        let notes: () -> [String]
    }

    /// Puts the stand-ins in, gives the test home a `.env`, and takes it all back afterwards.
    func withStandIns(featureOn: Bool = true, _ body: (World) async throws -> Void) async throws {
        let model = DecepticonWorkspace.shared
        // Nothing of the test before is still at work when this one's stand-ins go in.
        await model.startOver()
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
    func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<1200 where !condition() { try? await Task.sleep(nanoseconds: 25_000_000) }
        #expect(condition(), "\(what)")
    }

    func settle() async { try? await Task.sleep(nanoseconds: 300_000_000) }
}
