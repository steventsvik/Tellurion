import Foundation
import os
import Testing

@testable import Ghostty

/// The images an engagement's services need: looked for, and downloaded when missing, before
/// anything of the engagement exists. Docker is a stand-in here: nothing is asked of a real
/// one and nothing is downloaded.
struct DecepticonImagesTests {
    private static let six = [
        "ghcr.io/bittersecurity/decepticon-skillogy:2.2.2", "neo4j:5.26.28-community", "postgres:17-alpine",
        "ghcr.io/bittersecurity/decepticon-sandbox:2.2.2", "ghcr.io/bittersecurity/decepticon-litellm:2.2.2",
        "ghcr.io/bittersecurity/decepticon-langgraph:2.2.2",
    ]

    /// A Docker that has some images and can be told how a download goes.
    private final class Docker: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [[String]] = []
        private var here: Set<String>
        var listing = DecepticonImagesTests.six
        /// What a download does: the images it brings, what it prints, and how it ends.
        var brings: [String] = DecepticonImagesTests.six
        var printing: [String] = []
        var pullStatus: Int32 = 0
        /// Run in the middle of a download, after its first line.
        var during: (() -> Void)?

        init(here: [String] = []) { self.here = Set(here) }

        var calls: [[String]] { lock.withLock { kept } }
        var pulls: [[String]] { calls.filter { $0.contains("pull") } }

        private func output(_ status: Int32, _ out: String = "", _ err: String = "") -> ProcessRunner.Output {
            ProcessRunner.Output(status: status, stdout: Data(out.utf8), stderr: Data(err.utf8))
        }

        func run(_ arguments: [String], _ timeout: TimeInterval, _ line: ((String) -> Void)?, _ cancelled: () -> Bool) -> ProcessRunner.Output {
            lock.withLock { kept.append(arguments) }
            if arguments.contains("config") { return output(0, listing.joined(separator: "\n") + "\n") }
            if arguments.starts(with: ["image", "inspect"]) {
                let asked = arguments.dropFirst(4)
                let gone = lock.withLock { asked.filter { !here.contains($0) } }
                return gone.isEmpty ? output(0, "sha256:0\n")
                    : output(1, "\n", gone.map { "Error response from daemon: No such image: \($0)" }.joined(separator: "\n") + "\n")
            }
            var printed: [String] = []
            for (index, image) in brings.enumerated() {
                if cancelled() { return output(143, "", printed.joined(separator: "\n")) }
                lock.withLock { _ = here.insert(image) }
                let text = " Image \(image) Pulled "
                printed.append(text)
                line?(text)
                if index == 0 { during?() }
            }
            printed += printing
            return output(pullStatus, "", printed.joined(separator: "\n") + "\n")
        }
    }

    private let home = URL(fileURLWithPath: "/tmp/decepticon-home")

    private func ready(_ docker: Docker, cancelled: @escaping () -> Bool = { false }, began: () -> Void = {},
                       step: (String) -> Void = { _ in }) -> DecepticonImages.Outcome {
        DecepticonImages.ready(home: home, stack: nil, stackProblem: { _ in nil }, docker: docker.run, cancelled: cancelled,
                               began: began, step: step)
    }

    // MARK: Present

    @Test func imagesThatAreHereAreNotDownloaded() {
        let docker = Docker(here: Self.six)
        var began = 0, steps: [String] = []
        #expect(ready(docker, began: { began += 1 }, step: { steps.append($0) }) == .present)
        // Two questions, and no download, no progress and nothing to cancel.
        #expect(docker.calls.count == 2)
        #expect(docker.pulls.isEmpty)
        #expect(began == 0 && steps.isEmpty)
    }

    @Test func dockerIsAskedAsTheLauncherAsksIt() {
        let docker = Docker()
        #expect(ready(docker) == .pulled)
        let base = ["compose", "--progress", "plain", "-p", "decepticon", "-f", "/tmp/decepticon-home/docker-compose.yml",
                    "--env-file", "/tmp/decepticon-home/.env"]
        #expect(docker.calls[0] == base + ["config", "--images", "langgraph", "skillogy"])
        #expect(docker.calls[1] == ["image", "inspect", "--format", "{{.Id}}"] + Self.six)
        // Only the two services `serve` starts, and what they depend on.
        #expect(docker.calls[2] == base + ["pull", "--include-deps", "langgraph", "skillogy"])
        // Nothing starts a service, and the launcher's update is never asked for.
        for call in docker.calls {
            #expect(!call.contains("up") && !call.contains("run") && !call.contains("start") && !call.contains("update"))
        }
        // A test copy's project is its own, as the launcher names it.
        #expect(DecepticonImages.compose(home: home, stack: "tellurion-test")[4] == "decepticon-tellurion-test")
        #expect(DecepticonImages.compose(home: home, stack: "")[4] == "decepticon")
    }

    // MARK: A download

    @Test func missingImagesAreDownloadedWithProgress() {
        let docker = Docker(here: Array(Self.six.prefix(2)))
        var began = 0, steps: [String] = []
        #expect(ready(docker, began: { began += 1 }, step: { steps.append($0) }) == .pulled)
        #expect(docker.pulls.count == 1 && began == 1)
        #expect(steps.first == DecepticonImages.progress(done: 2, of: 6))
        #expect(steps.last == DecepticonImages.progress(done: 6, of: 6))
        #expect(steps.allSatisfy { $0.contains("The engagement's time hasn't begun") })
        // Asked again afterwards: what counts is what is here.
        #expect(docker.calls.count == 4)
    }

    @Test func aFailedDownloadNamesTheImageAndTheReason() {
        let docker = Docker(here: Array(Self.six.prefix(5)))
        docker.brings = []
        docker.pullStatus = 1
        docker.printing = [" Image ghcr.io/bittersecurity/decepticon-langgraph:2.2.2 Pulling ",
                           "Error response from daemon: manifest unknown", "Error: exit status 1 \u{1b}[0m"]
        guard case .failed(let text) = ready(docker) else {
            Issue.record("a failed download was not a failure")
            return
        }
        #expect(text == "Couldn't download Decepticon's image ghcr.io/bittersecurity/decepticon-langgraph:2.2.2. "
            + "Docker said: Error: exit status 1 No engagement was made, and no authorized time has begun.")
        // A download that says it worked and brought nothing is a failure too.
        docker.pullStatus = 0
        docker.printing = []
        guard case .failed(let quiet) = ready(docker) else {
            Issue.record("images that never came were taken as here")
            return
        }
        #expect(quiet.contains("decepticon-langgraph:2.2.2") && quiet.contains("Docker gave no reason."))
    }

    @Test func manyMissingImagesAreNamedShortly() {
        let none = ProcessRunner.Output(status: 1, stdout: Data(), stderr: Data("denied: requires authentication\n".utf8))
        let text = DecepticonImages.failure(Self.six, none)
        #expect(text.contains("decepticon-skillogy:2.2.2, neo4j:5.26.28-community, postgres:17-alpine and 3 more"))
        #expect(text.contains("Docker said: denied: requires authentication"))
        let late = ProcessRunner.Output(status: 15, stdout: Data(), stderr: Data(), timedOut: true)
        #expect(DecepticonImages.failure([], late).hasPrefix("Couldn't download Decepticon's images. It took too long and was stopped."))
    }

    @Test func aStoppedDownloadIsNotAFailure() {
        let stop = OSAllocatedUnfairLock(initialState: false)
        let docker = Docker()
        docker.during = { stop.withLock { $0 = true } }
        #expect(ready(docker, cancelled: { stop.withLock { $0 } }) == .cancelled)
        // It was stopped in the middle, and nothing was asked after it.
        #expect(docker.pulls.count == 1)
        #expect(docker.calls.last?.contains("pull") == true)
        // Stopped before it began: nothing is downloaded at all.
        let early = Docker()
        #expect(ready(early, cancelled: { true }) == .cancelled)
        #expect(early.pulls.isEmpty)
    }

    // MARK: What stands in the way

    @Test func aChangedComposeFileStopsItBeforeDockerIsAsked() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("decepticon-images-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("config"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try (DecepticonPin.version + "\n").write(to: folder.appendingPathComponent(".version"), atomically: true, encoding: .utf8)
        try "services: {}\n".write(to: folder.appendingPathComponent("docker-compose.yml"), atomically: true, encoding: .utf8)
        try "model_list: []\n".write(to: folder.appendingPathComponent("config/litellm.yaml"), atomically: true, encoding: .utf8)
        let docker = Docker()
        // The real check, against the hashes built in: these files are not the release's.
        let outcome = DecepticonImages.ready(home: folder, stack: nil, docker: docker.run)
        guard case .failed(let text) = outcome else {
            Issue.record("a compose file that isn't the release's was used")
            return
        }
        #expect(text.contains("docker-compose.yml") && text.contains("Tellurion starts nothing"))
        #expect(docker.calls.isEmpty)
    }

    @Test func noDockerCommandIsSaidInWords() {
        let outcome = DecepticonImages.ready(home: home, stack: nil, stackProblem: { _ in nil }, docker: nil)
        #expect(outcome == .failed(DecepticonDocker.noCommandText))
    }

    @Test func anImageOfAnotherVersionIsRefused() {
        let docker = Docker()
        docker.listing = ["ghcr.io/bittersecurity/decepticon-langgraph:latest", "postgres:17-alpine"]
        guard case .failed(let text) = ready(docker) else {
            Issue.record("an image tagged latest was accepted")
            return
        }
        #expect(text.contains("decepticon-langgraph:latest") && text.contains("Nothing was downloaded"))
        #expect(docker.calls.count == 1)
        #expect(DecepticonImages.unpinned(Self.six).isEmpty)
    }

    @Test func whatDockerPrintsIsReadCarefully() {
        #expect(DecepticonImages.names("a/b:1\n\n  c:2 \na/b:1\n--flag\nwith space\nx;rm\n") == ["a/b:1", "c:2"])
        #expect(DecepticonImages.names(String(repeating: "i\n", count: 3) + (0..<50).map { "img\($0)" }.joined(separator: "\n")).count == 32)
        #expect(DecepticonImages.pulled(" Image postgres:17-alpine Pulled ") == "postgres:17-alpine")
        #expect(DecepticonImages.pulled(" Image postgres:17-alpine Pulling ") == nil)
        #expect(DecepticonImages.pulled("abc123 Download complete") == nil)
        let text = "\nError response from daemon: No such image: neo4j:5.26.28-community\nError response from daemon: No such image: other:1\n"
        #expect(DecepticonImages.missing(text, of: Self.six) == ["neo4j:5.26.28-community"])
        // Docker not answering is not "everything is missing".
        let docker = Docker()
        docker.listing = []
        #expect(ready(docker) == .failed("Docker named no images for Decepticon's services. No engagement was made."))
    }

    // MARK: A real program, not Docker

    @Test func aProgramIsRunWithItsLinesHandedOnAndCanBeStopped() async {
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        let output = await Task.detached {
            DecepticonImages.run("/bin/sh", ["-c", "echo out; echo one >&2; echo two >&2; exit 3"], environment: [:], timeout: 10,
                                 line: { text in lines.withLock { $0.append(text) } }, cancelled: { false })
        }.value
        #expect(output.status == 3 && output.text == "out\n" && output.errorText == "one\ntwo\n")
        #expect(lines.withLock { $0 } == ["one", "two"])
        // Stopped when asked: well before its minute is over.
        let began = Date()
        let stopped = await Task.detached {
            DecepticonImages.run("/bin/sleep", ["60"], environment: [:], timeout: 60, line: nil,
                                 cancelled: { Date().timeIntervalSince(began) > 0.3 })
        }.value
        #expect(!stopped.ok && !stopped.timedOut)
        #expect(Date().timeIntervalSince(began) < 5)
        let late = await Task.detached {
            DecepticonImages.run("/bin/sleep", ["60"], environment: [:], timeout: 0.2, line: nil, cancelled: { false })
        }.value
        #expect(late.timedOut)
        let none = await Task.detached {
            DecepticonImages.run("/nonexistent/docker", [], environment: [:], timeout: 1, line: nil, cancelled: { false })
        }.value
        #expect(none.launchError != nil)
    }
}
