import Foundation
import os
import Testing

@testable import Ghostty

extension DecepticonWorkspaceTests {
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
