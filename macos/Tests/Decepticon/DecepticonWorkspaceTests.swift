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

    @Test func savedEngagementsKeepTheirApprovalState() {
        let engagements = DecepticonWorkspace.parseEngagements(
            "payments-lab  red approved\nstaging  not approved\n")
        #expect(engagements.map(\.name) == ["payments-lab", "staging"])
        #expect(engagements.map(\.ready) == [true, false])
        #expect(DecepticonWorkspace.parseEngagements("No engagements yet").isEmpty)
    }

    @Test func anUnapprovedEngagementIsNeverReady() {
        let engagements = DecepticonWorkspace.parseEngagements(
            "ready-one  red approved\nunreviewed  not approved\nplain-name\n")
        #expect(engagements.map(\.ready) == [true, false, false])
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

    @Test func stopWorksWhileALaunchIsInProgress() {
        let model = DecepticonWorkspace.shared
        let oldOverride = DecepticonWorkspace.executableOverride
        let oldStopRunner = DecepticonWorkspace.stopRunnerOverride
        let wasBusy = model.busy
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        DecepticonWorkspace.executableOverride = "/bin/sleep"
        DecepticonWorkspace.stopRunnerOverride = { _ in process }
        defer {
            DecepticonWorkspace.executableOverride = oldOverride
            DecepticonWorkspace.stopRunnerOverride = oldStopRunner
            if !wasBusy { model.busy = false }
            if process.isRunning { process.terminate() }
        }

        model.launch()
        model.stopServices()
        #expect(model.sessionState == .stopped)
        // stopServices ran despite launch's busy state, and launch's completion cleared it.
        #expect(!model.busy)
        process.terminate()
        process.waitUntilExit()
        model.finishStop(process)
        #expect(!model.busy)
    }
}
