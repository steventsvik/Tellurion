import Foundation
import Testing

@testable import Ghostty

/// What the window says when something of Decepticon's fails: the reason, in the words of
/// whatever failed, and not a guess that points somewhere else.
struct DecepticonFailureTextTests {
    private func output(_ status: Int32, out: String = "", err: String = "", timedOut: Bool = false) -> ProcessRunner.Output {
        ProcessRunner.Output(status: status, stdout: Data(out.utf8), stderr: Data(err.utf8), timedOut: timedOut)
    }

    /// What release 2.2.2's launcher prints for `status` when it is run with a Dock launch's PATH.
    private let noDocker = "✗ docker compose ps --format json: exec: \"docker\": executable file not found in $PATH: \n"

    // MARK: A failed status

    @Test func aFailedStatusIsSaidInTheLaunchersWords() {
        let text = DecepticonWorkspace.statusProblem(output(1, err: noDocker))
        #expect(text.hasPrefix(DecepticonWorkspace.statusFailed))
        #expect(text.contains("executable file not found in $PATH"))
        #expect(!text.contains("Is Docker running"))
        // On one line, and bounded however much was printed.
        #expect(!text.contains("\n"))
        let long = DecepticonWorkspace.statusProblem(output(1, err: String(repeating: "x", count: 5000)))
        #expect(long.count < 400)
    }

    @Test func aStatusThatSaidNothingOrNeverEndedSaysThat() {
        #expect(DecepticonWorkspace.statusProblem(output(1)) == DecepticonWorkspace.statusFailed)
        #expect(DecepticonWorkspace.statusProblem(output(-1, timedOut: true))
            == DecepticonWorkspace.statusFailed + " It took too long and was stopped.")
    }

    @Test func theLaunchersWordsComeBeforeTheGuess() {
        let said = DecepticonWorkspace.statusProblem(output(1, err: noDocker))
        func text(_ misses: Int, _ state: DecepticonWorkspace.State = .installed, _ docker: DecepticonDocker.Standing = .running,
                  said: String? = nil) -> String? {
            DecepticonWorkspace.unansweredText(misses: misses, state: state, docker: docker, said: said)
        }
        #expect(text(2, said: said) == said)
        // Nothing was said: the old question is all there is.
        #expect(text(2) == DecepticonWorkspace.unanswered)
        #expect(text(2, .installed, .unknown) == DecepticonWorkspace.unanswered)
        // One slow answer says nothing yet.
        #expect(text(1, said: said) == nil)
        // The Docker line on the page gives the reason: it isn't said twice.
        for docker in [DecepticonDocker.Standing.noCommand, .stopped, .missing] {
            #expect(text(3, .installed, docker, said: said) == nil)
        }
        // Not installed, or not set up: status isn't what is wrong.
        for state in [DecepticonWorkspace.State.notInstalled, .needsSetup, .needsFiles, .otherLauncher, .running] {
            #expect(text(3, state, .running, said: said) == nil)
        }
    }

    // MARK: The doctor's answer

    /// Release 2.2.2's `doctor --json`, run with a Dock launch's PATH and the services stopped.
    private let dockDoctor = """
    {"ok":false,"checks":[\
    {"name":"docker","required":true,"ok":false,"detail":"Docker executable presence",\
    "recovery":"Open https://docs.docker.com/get-docker/ and install Docker; then run `docker version`"},\
    {"name":"docker_daemon","required":true,"ok":false,"detail":"Docker daemon response (3s timeout)",\
    "recovery":"Start Docker Desktop or run `sudo systemctl start docker`; retry `decepticon doctor`"},\
    {"name":"config","required":true,"ok":true,"detail":"Readable configuration and Compose file presence"},\
    {"name":"blue_sensor","required":false,"ok":false,"detail":"Configured host endpoint health response",\
    "recovery":"Run `decepticon logs`"},\
    {"name":"langgraph","required":true,"ok":false,"detail":"LangGraph host request failed (GET http://127.0.0.1:2024/ok)",\
    "recovery":"Inspect LANGGRAPH_PORT and Docker published ports"}]}
    """

    @Test func theChecksThatFailedAreNamedRequiredOnesFirst() {
        let failed = DecepticonWorkspace.failedChecks(dockDoctor)
        #expect(failed.map(\.name) == ["docker", "docker_daemon", "langgraph", "blue_sensor"])
        #expect(failed.map(\.required) == [true, true, true, false])
        #expect(failed[0].detail == "Docker executable presence")
        #expect(failed[0].recovery.hasPrefix("Open https://docs.docker.com/get-docker/"))
        #expect(DecepticonWorkspace.failedChecks("not JSON").isEmpty)
        #expect(DecepticonWorkspace.failedChecks(#"{"ok":false}"#).isEmpty)
    }

    @Test func thePageListsThemInsteadOfPointingAtTheConsole() {
        let lines = DecepticonWorkspace.summary(of: dockDoctor, running: false).components(separatedBy: "\n")
        #expect(lines.count == 5)
        #expect(lines[0] == "Decepticon's diagnostics found 2 problems:")
        #expect(lines[1] == "• docker: Docker executable presence. Open https://docs.docker.com/get-docker/ and install Docker; then run `docker version`")
        #expect(lines[2].hasPrefix("• docker_daemon: Docker daemon response (3s timeout). Start Docker Desktop"))
        #expect(lines[3] == "• langgraph: LangGraph host request failed (GET http://127.0.0.1:2024/ok). "
            + "Expected while the services are stopped: they start with an engagement.")
        #expect(lines[4] == "• blue_sensor (optional): Configured host endpoint health response. Run `decepticon logs`")
        #expect(!lines.joined().contains("in the console to see which"))
    }

    @Test func aStoppedStackIsNotCalledAProblem() {
        let stopped = """
        {"ok":false,"checks":[{"name":"docker","required":true,"ok":true,"detail":"Docker executable presence"},\
        {"name":"langgraph","required":true,"ok":false,"detail":"LangGraph host request failed","recovery":"Inspect LANGGRAPH_PORT"}]}
        """
        let lines = DecepticonWorkspace.summary(of: stopped, running: false).components(separatedBy: "\n")
        #expect(lines[0] == "Decepticon's diagnostics found nothing that keeps it from starting. What they list:")
        #expect(lines[1].hasSuffix("Expected while the services are stopped: they start with an engagement."))
        // With the services up, the same answer is a problem, with what Decepticon says to do.
        let up = DecepticonWorkspace.summary(of: stopped, running: true).components(separatedBy: "\n")
        #expect(up == ["Decepticon's diagnostics found a problem:", "• langgraph: LangGraph host request failed. Inspect LANGGRAPH_PORT"])
    }

    @Test func whatAFailedCheckSaysIsShownPlainAndBounded() {
        let odd = """
        {"ok":false,"checks":[{"name":"docker","required":true,"ok":false,\
        "detail":"line one\\nline two \\u001b[31mred","recovery":"\(String(repeating: "r", count: 900))"}]}
        """
        let text = DecepticonWorkspace.summary(of: odd)
        #expect(text.components(separatedBy: "\n").count == 2)
        #expect(!text.contains("\u{1b}"))
        #expect(text.count < 600)
        // More checks than anyone reads: twenty are shown.
        let many = (0..<40).map { #"{"name":"c\#($0)","required":true,"ok":false}"# }.joined(separator: ",")
        #expect(DecepticonWorkspace.failedChecks(#"{"ok":false,"checks":["# + many + "]}").count == 20)
    }

    @Test func otherAnswersReadAsBefore() {
        #expect(DecepticonWorkspace.summary(of: #"{"ok":true,"checks":[]}"#) == "Decepticon's diagnostics pass.")
        #expect(DecepticonWorkspace.summary(of: #"{"ok":false}"#).contains("`~/.local/bin/decepticon doctor --no-update`"))
        #expect(DecepticonWorkspace.summary(of: "") == "Decepticon's diagnostics gave no answer.")
        #expect(DecepticonWorkspace.summary(of: "docker: not found") == "docker: not found")
    }
}
