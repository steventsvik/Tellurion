import Foundation
import Testing

@testable import Ghostty

/// A `status` that fails, from the launcher's answer through a look to what the window
/// says. This is the path a Dock launch took before Docker's folders were on the PATH: the
/// launcher answered that it couldn't find `docker`, and the window asked whether Docker
/// was running.
extension DecepticonWorkspaceTests {
    /// What release 2.2.2's launcher prints when it can't find Docker's command.
    private nonisolated static let noDocker = "✗ docker compose ps --format json: exec: \"docker\": executable file not found in $PATH: \n"

    /// A set-up install whose launcher fails `status` with those words, and answers anything else.
    private func withFailingStatus(_ body: (DecepticonWorkspace) async throws -> Void) async throws {
        let model = DecepticonWorkspace.shared
        await model.startOver()
        let home = DecepticonEnvironment.home
        let hadHome = FileManager.default.fileExists(atPath: home.path)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "DECEPTICON_MODEL_PROFILE=eco\n".write(to: DecepticonEnvironment.file(), atomically: true, encoding: .utf8)
        DecepticonStack.filesOverride = DecepticonFake.stackFiles
        try DecepticonFake.writeStack(to: home)
        DecepticonWorkspace.runnerOverride = { arguments in
            let failed = arguments.first == "status"
            return ProcessRunner.Output(status: failed ? 1 : 0, stdout: Data(), stderr: Data((failed ? Self.noDocker : "").utf8))
        }
        model.dismissAlert()
        defer {
            model.dismissAlert()
            DecepticonWorkspace.runnerOverride = nil
            DecepticonStack.filesOverride = nil
            if !hadHome { try? FileManager.default.removeItem(at: home) }
        }
        try await body(model)
    }

    @Test func aLookKeepsWhatAFailedStatusSaid() async throws {
        try await withFailingStatus { _ in
            let look = await Task.detached { DecepticonWorkspace.look() }.value
            #expect(look.standing == .pinned && look.setUp)
            #expect(look.services == nil)
            #expect(look.said?.contains("executable file not found in $PATH") == true)
        }
    }

    @Test func aStatusThatFailsIsSaidInTheWindowInTheLaunchersWords() async throws {
        try await withFailingStatus { model in
            // The window's own looks, one after another, until it says something.
            var looks = 0
            for _ in 0..<1200 where model.alert == nil {
                if looks < 4 { model.poll() }
                looks += 1
                try? await Task.sleep(nanoseconds: 25_000_000)
            }
            let alert = try #require(model.alert)
            #expect(alert.hasPrefix(DecepticonWorkspace.statusFailed))
            #expect(alert.contains("executable file not found in $PATH"))
            #expect(alert != DecepticonWorkspace.unanswered)
            #expect(model.state == .installed)
        }
    }
}
