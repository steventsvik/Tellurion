import Foundation
import Testing

@testable import Ghostty

/// A download for the install: tried again when the failure can pass, a bounded number of
/// times, and a failure that names the file, the server and the reason. Nothing is fetched:
/// each try is a stand-in.
struct DecepticonDownloadTests {
    private typealias Fetch = DecepticonWorkspace.Fetch
    private let launcher = URL(string: "https://github.com/BitterSecurity/Decepticon/releases/download/v2.2.2/decepticon-darwin-arm64")!
    private let compose = URL(string: "https://raw.githubusercontent.com/BitterSecurity/Decepticon/d839e0ab/docker-compose.yml")!
    private let file = URL(fileURLWithPath: "/tmp/fetched")

    /// Runs a download whose tries end as `ends` says, in order. Returns the result and how
    /// many tries were made.
    private func download(_ url: URL, _ ends: [Fetch], tries: Int = 3) -> (Result<URL, HookInstaller.Failure>, Int) {
        var made = 0
        let result = DecepticonWorkspace.download(url, tries: tries, wait: 0) { _ in
            defer { made += 1 }
            return ends[min(made, ends.count - 1)]
        }
        return (result, made)
    }

    private func message(_ result: Result<URL, HookInstaller.Failure>) -> String {
        if case .failure(let failure) = result { return failure.message }
        return ""
    }

    @Test func theFirstFileThatComesIsTaken() throws {
        let (result, made) = download(launcher, [.fetched(file)])
        #expect(try result.get() == file)
        #expect(made == 1)
    }

    @Test func aFailureThatCanPassIsTriedAgain() throws {
        let (dropped, afterDrop) = download(launcher, [.failed("The network connection was lost."), .fetched(file)])
        #expect(try dropped.get() == file && afterDrop == 2)
        let (busy, afterBusy) = download(launcher, [.refused(503), .refused(429), .fetched(file)])
        #expect(try busy.get() == file && afterBusy == 3)
    }

    @Test func itStopsAfterThreeTriesAndSaysSo() {
        let (result, made) = download(launcher, [.failed("The request timed out.")])
        #expect(made == 3)
        #expect(message(result) == "Couldn't download decepticon-darwin-arm64 of Decepticon 2.2.2 from github.com. "
            + "The request timed out. Tried 3 times.")
        // Never fewer than one try, never more than asked for.
        #expect(download(launcher, [.refused(500)], tries: 0).1 == 1)
        #expect(download(launcher, [.refused(500)], tries: 2).1 == 2)
    }

    @Test func aFileThatIsNotThereIsNotAskedForAgain() {
        let (result, made) = download(compose, [.refused(404), .fetched(file)])
        #expect(made == 1)
        #expect(message(result) == "Couldn't download docker-compose.yml of Decepticon 2.2.2 from raw.githubusercontent.com: "
            + "it isn't there (HTTP 404). The release may have been changed or withdrawn.")
        let (denied, tries) = download(launcher, [.refused(403)])
        #expect(tries == 1)
        #expect(message(denied) == "Couldn't download decepticon-darwin-arm64 of Decepticon 2.2.2 from github.com: the server answered HTTP 403.")
    }

    @Test func whatCanPassAndWhatCannot() {
        #expect(Fetch.failed("offline").passing)
        for status in [408, 429, 500, 502, 503, 504] { #expect(Fetch.refused(status).passing) }
        for status in [301, 400, 401, 403, 404, 410] { #expect(!Fetch.refused(status).passing) }
        #expect(!Fetch.fetched(file).passing)
    }

    @Test func theReasonIsShownPlainAndBounded() {
        let text = DecepticonWorkspace.downloadProblem(launcher, .failed("one\ntwo " + String(repeating: "x", count: 900)), tries: 1)
        #expect(!text.contains("\n"))
        #expect(text.count < 320)
        #expect(!text.contains("Tried"))
        #expect(!text.contains("GitHub didn't have the file"))
    }
}
