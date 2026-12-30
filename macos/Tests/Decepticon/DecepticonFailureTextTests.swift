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
}
