import Foundation
import Testing

@testable import Ghostty

@MainActor
struct DecepticonWorkspaceTests {
    @Test func theTerminalUsesIsolatedDecepticonFilesAndShowsColor() {
        let environment = DecepticonWorkspace.terminalEnvironment()
        #expect(environment["DECEPTICON_HOME"] == DecepticonWorkspace.home.path)
        #expect(environment["DECEPTICON_ENV_FILE"] == DecepticonWorkspace.generatedEnvironmentFile.path)
        #expect(environment["DECEPTICON_CONFIG_DIR"] == DecepticonWorkspace.generatedConfigDirectory.path)
        #expect(environment["AUTO_UPDATE"] == "false")
        #expect(environment["TERM"] == "xterm-256color")
        #expect(environment["COLORTERM"] == "truecolor")
    }

    @Test func everyWorkspacePageIsReachable() {
        #expect(DecepticonWorkspace.Page.allCases == [.overview, .engagements, .console, .diagnostics])
        #expect(DecepticonWorkspace.Page.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.symbol.isEmpty })
    }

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
                + "odd  approved\nother  red approved?\nshout  RED APPROVED\n")
        #expect(engagements.filter(\.ready).map(\.name) == ["ready-one"])
        #expect(engagements.contains { $0.name == "unreviewed" && !$0.ready })
        #expect(engagements.contains { $0.name == "plain-name" && !$0.ready })
        // A row it can't read is left out, never shown as a name with its state in it.
        #expect(engagements.allSatisfy { !$0.name.contains(" ") })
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
        #expect(engagements.filter { !$0.ready }.allSatisfy { !$0.scopeNote.contains("Red can start") })
    }

    @Test func aSingleEngagementNameStillLooksUp() {
        let engagements = DecepticonWorkspace.parseEngagements("payments-lab\n")
        #expect(engagements == [.init(name: "payments-lab", ready: false)])
    }

    @Test func theCheckedReleaseIsPinned() {
        #expect(DecepticonWorkspace.checkedRelease == "v2.2.2")
    }

    @Test func doctorOnlyReportsAFailedChecksObject() {
        #expect(DecepticonWorkspace.doctorProblem(#"{"ok":false}"#))
        #expect(!DecepticonWorkspace.doctorProblem(#"{"ok":true}"#))
        #expect(!DecepticonWorkspace.doctorProblem(#"{"checks":[]}"#))
        #expect(!DecepticonWorkspace.doctorProblem("not JSON"))
    }

    /// A folder of its own for one test, removed afterwards.
    private func scratch() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("decepticon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func firstSetupWorksBeforeThereIsAnEnvFile() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home/.decepticon")
        let file = root.appendingPathComponent("support/decepticon/decepticon.environment")
        let config = root.appendingPathComponent("support/decepticon/config")

        try DecepticonWorkspace.prepareFiles(home: home, environmentFile: file, configDirectory: config)
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: home.path, isDirectory: &isFolder) && isFolder.boolValue)
        #expect(FileManager.default.fileExists(atPath: config.path, isDirectory: &isFolder) && isFolder.boolValue)
        #expect(try Data(contentsOf: file).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent(".env").path))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func preparingAgainAddsNothingToTheEnvFile() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent(".decepticon")
        let file = root.appendingPathComponent("support/decepticon.environment")
        let config = root.appendingPathComponent("support/config")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "MODEL_PROFILE=eco\n".write(to: home.appendingPathComponent(".env"), atomically: true, encoding: .utf8)

        for _ in 0..<3 {
            try DecepticonWorkspace.prepareFiles(home: home, environmentFile: file, configDirectory: config)
        }
        let body = try String(contentsOf: file, encoding: .utf8)
        #expect(body == "MODEL_PROFILE=eco\n")
        for name in DecepticonWorkspace.terminalEnvironment().keys {
            #expect(!body.contains(name + "="))
        }
    }

    @Test func theInstallersExampleStartsTheEnvFileWhenThereIsNoEnv() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent(".decepticon")
        let file = root.appendingPathComponent("support/decepticon.environment")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "# example\n".write(to: home.appendingPathComponent(".env.example"), atomically: true, encoding: .utf8)
        try DecepticonWorkspace.prepareFiles(home: home, environmentFile: file,
                                             configDirectory: root.appendingPathComponent("support/config"))
        #expect(try String(contentsOf: file, encoding: .utf8) == "# example\n")
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent(".env").path))
    }

    /// Stands in for the launcher, the console's keyboard and the process Stop starts, and
    /// puts the workspace back as it was. Nothing of Decepticon's runs.
    private func withStandIns(_ body: (DecepticonWorkspace, _ typed: () -> [String], _ stops: () -> [String],
                                       _ finish: (Int32) -> Void) -> Void) {
        let model = DecepticonWorkspace.shared
        let old = (DecepticonWorkspace.executableOverride, DecepticonWorkspace.stopRunnerOverride,
                   DecepticonWorkspace.typedOverride, model.busy)
        var typed: [String] = [], stops: [String] = [], done: [(Int32) -> Void] = []
        DecepticonWorkspace.executableOverride = "/nowhere/decepticon"
        DecepticonWorkspace.typedOverride = { typed.append($0) }
        DecepticonWorkspace.stopRunnerOverride = { binary, finished in
            stops.append(binary)
            done.append(finished)
            return true
        }
        model.busy = false
        defer {
            done.forEach { $0(0) }
            DecepticonWorkspace.executableOverride = old.0
            DecepticonWorkspace.stopRunnerOverride = old.1
            DecepticonWorkspace.typedOverride = old.2
            model.busy = old.3
        }
        body(model, { typed }, { stops }, { status in
            let waiting = done
            done = []
            waiting.forEach { $0(status) }
        })
    }

    @Test func stopWorksWhileALaunchIsInProgress() {
        withStandIns { model, typed, stops, finish in
            model.launch()
            #expect(model.busy)
            #expect(typed().count == 1)
            #expect(typed().first?.contains("start --no-update") == true)

            model.stopServices()
            // Stop went ahead although the launch still holds the console…
            #expect(stops() == ["/nowhere/decepticon"])
            #expect(model.stopping)
            // …as a process of its own: nothing more was typed where the agent is running.
            #expect(typed().count == 1)
            #expect(model.busy)

            finish(0)
            #expect(!model.stopping)
            #expect(model.sessionState == .stopped)
        }
    }

    @Test func stopIsNeverTypedIntoTheConsole() {
        withStandIns { model, typed, stops, finish in
            model.stopServices()
            #expect(stops().count == 1)
            #expect(typed().isEmpty)
            // A second press while it runs starts nothing more.
            model.stopServices()
            #expect(stops().count == 1)
            finish(0)
            #expect(!model.stopping)
        }
    }

    @Test func aLaunchInProgressKeepsOtherCommandsOutOfTheConsole() {
        withStandIns { model, typed, _, _ in
            model.launch()
            model.launch()
            model.resumeLatest()
            model.onboard()
            model.attach(.init(name: "payments-lab", ready: true))
            #expect(typed().count == 1)
        }
    }

    @Test func aStopThatFailsSaysSo() {
        withStandIns { model, _, _, finish in
            model.dismissAlert()
            model.stopServices()
            finish(1)
            #expect(!model.stopping)
            #expect(model.alert == "Decepticon's services couldn't be stopped.")
            model.dismissAlert()
        }
    }
}
