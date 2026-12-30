#if os(macOS)
import Foundation
import os

/// The steps of an install, a launch and an opening that hold no state of the window's: each
/// blocks, is run off the main thread, and says how it ended. Nothing in them runs unless
/// the launcher is the pinned one and the files beside it are the release's.
extension DecepticonWorkspace {
    /// The install, a step at a time; the first that fails ends it. What is already the
    /// release's is not fetched again. The version marker is written last, so it never says
    /// 2.2.2 beside files that aren't. Blocks: off the main thread.
    nonisolated static func installAll(home: URL = DecepticonEnvironment.home) -> Result<Void, HookInstaller.Failure> {
        func fetched(_ url: URL?, then place: (URL) throws -> Void) -> HookInstaller.Failure? {
            guard let url else { return HookInstaller.Failure(message: "Couldn't download Decepticon \(DecepticonPin.version).") }
            switch download(url) {
            case .failure(let failure): return failure
            case .success(let file):
                do { try place(file) } catch { return HookInstaller.Failure(message: error.localizedDescription) }
                return nil
            }
        }
        if DecepticonPin.standing(fresh: true) != .pinned,
           let failure = fetched(DecepticonPin.url(), then: { try DecepticonPin.place($0) }) {
            return .failure(failure)
        }
        for file in DecepticonStack.pinned
        where DecepticonPin.standing(of: home.appendingPathComponent(file.path), expected: file.sha256, fresh: true) != .pinned {
            if let failure = fetched(DecepticonStack.url(file), then: { try DecepticonStack.place($0, as: file, home: home) }) {
                return .failure(failure)
            }
        }
        do {
            try DecepticonStack.writeVersion(home: home)
        } catch {
            return .failure(HookInstaller.Failure(message: "Couldn't write ~/.decepticon/.version. \(error.localizedDescription)"))
        }
        return .success(())
    }

    /// How one try at a download ended.
    enum Fetch: Equatable {
        case fetched(URL)
        /// The server answered with this status and no file.
        case refused(Int)
        /// No answer: what the system said (no network, a timeout, a name not found).
        case failed(String)

        /// Worth another try: nothing came back, or the server said to come back (it was
        /// busy, or asked for fewer requests). A file that isn't there stays not there.
        var passing: Bool {
            switch self {
            case .fetched: return false
            case .refused(let status): return status == 408 || status == 429 || status >= 500
            case .failed: return true
            }
        }
    }

    /// How often a download is tried, and how long is waited before each further try.
    nonisolated static let downloadTries = 3
    nonisolated static let downloadWait: TimeInterval = 2

    /// What couldn't be downloaded, where from and why, for the page.
    nonisolated static func downloadProblem(_ url: URL, _ fetch: Fetch, tries: Int) -> String {
        let what = "Couldn't download \(url.lastPathComponent) of Decepticon \(DecepticonPin.version) from \(url.host ?? "its server")"
        let again = tries > 1 ? " Tried \(tries) times." : ""
        switch fetch {
        case .fetched: return what + "."
        case .refused(404): return what + ": it isn't there (HTTP 404). The release may have been changed or withdrawn." + again
        case .refused(let status): return what + ": the server answered HTTP \(status)." + again
        case .failed(let why): return what + ". " + DecepticonText.plain(why, limit: 200) + again
        }
    }

    /// Fetches `url` to a temporary file: up to `tries` times when a try ends in something
    /// that can pass, with a short wait before each further one. Blocks: off the main thread.
    nonisolated static func download(_ url: URL, tries: Int = downloadTries, wait: TimeInterval = downloadWait,
                                     once: (URL) -> Fetch = fetchOnce) -> Result<URL, HookInstaller.Failure> {
        #if TELLURION_TEST_HOOKS
        if let downloadOverride { return downloadOverride(url) }
        #endif
        var made = 0
        var last = Fetch.failed("The download didn't finish.")
        while made < max(1, tries) {
            if made > 0, wait > 0 { Thread.sleep(forTimeInterval: wait * Double(made)) }
            made += 1
            last = once(url)
            if case .fetched(let file) = last { return .success(file) }
            if !last.passing { break }
        }
        return .failure(HookInstaller.Failure(message: downloadProblem(url, last, tries: made)))
    }

    /// One try. Blocks.
    nonisolated static func fetchOnce(_ url: URL) -> Fetch {
        let done = DispatchSemaphore(value: 0)
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("decepticon-\(UUID().uuidString)")
        let outcome = OSAllocatedUnfairLock<Fetch>(initialState: .failed("The download didn't finish."))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 600
        let task = URLSession(configuration: configuration).downloadTask(with: url) { file, response, error in
            defer { done.signal() }
            let status = (response as? HTTPURLResponse)?.statusCode
            let result: Fetch
            if let error {
                result = .failed(error.localizedDescription)
            } else if let status, status != 200 {
                result = .refused(status)
            } else if let file, status == 200 {
                do {
                    try FileManager.default.moveItem(at: file, to: kept)
                    result = .fetched(kept)
                } catch {
                    result = .failed("The downloaded file couldn't be kept. \(error.localizedDescription)")
                }
            } else {
                result = .failed("The server sent no file.")
            }
            outcome.withLock { $0 = result }
        }
        task.resume()
        done.wait()
        return outcome.withLock { $0 }
    }

    /// A run that started: the thread it is on, and when its engagement's authorized time ends.
    struct Started: Equatable {
        let thread: String
        let until: Date
    }

    nonisolated static func clock() -> Date {
        #if TELLURION_TEST_HOOKS
        if let clockOverride { return clockOverride() }
        #endif
        return Date()
    }

    nonisolated static let tookTooLong = "Starting Decepticon's services took longer than the engagement's time limit, so its authorized time is over and nothing was run. Its images were here before that time began, so a download wasn't the reason: Run Decepticon's Diagnostics shows what the services wait for."
    /// The same, when this launch downloaded the images first: the start after a first
    /// download is the slow one, and the next is not.
    nonisolated static let tookTooLongAfterDownload = "Starting Decepticon's services took longer than the engagement's time limit, so its authorized time is over and nothing was run. This was their first start after the images were downloaded, which is the slowest one. Launch it again."

    /// A launch's download and the user's Stop, kept together so that one of two things is
    /// true and never something between: the stop was asked while the download could still
    /// be stopped, and the launch ends with nothing written; or the download was over first,
    /// and the stop is not taken.
    struct DownloadGate: Equatable {
        var stopAsked = false
        var over = false
    }

    nonisolated static let downloadGate = OSAllocatedUnfairLock(initialState: DownloadGate())

    /// A launch begins: nothing is stopped and its download is not over.
    nonisolated static func openDownload() { downloadGate.withLock { $0 = DownloadGate() } }

    /// Whether a stop was asked for. The download looks at this as it runs.
    nonisolated static var downloadStopAsked: Bool { downloadGate.withLock { $0.stopAsked } }

    /// The user's Stop. False when the download is already over: nothing is stopped then.
    nonisolated static func askDownloadToStop() -> Bool {
        downloadGate.withLock { gate in
            guard !gate.over else { return false }
            gate.stopAsked = true
            return true
        }
    }

    /// The image step returned. From here a stop is too late; true when one was asked before.
    nonisolated static func closeDownload() -> Bool {
        downloadGate.withLock { gate in
            gate.over = true
            return gate.stopAsked
        }
    }

    /// The images `serve` needs, before a launch writes anything. With the launcher stood
    /// in for by a test, Docker is not asked either.
    nonisolated static func images(began: () -> Void, step: (String) -> Void) -> DecepticonImages.Outcome {
        #if TELLURION_TEST_HOOKS
        if let imagesOverride { return imagesOverride(began, step) }
        if runnerOverride != nil { return .present }
        #endif
        return DecepticonImages.ready(cancelled: { downloadStopAsked }, began: began, step: step)
    }

    /// The launch, in order: the launcher's pin and the files beside it, the services' state,
    /// the images the services run from (downloaded now if they aren't here, so that a long
    /// download is not on the engagement's time),
    /// Tellurion's keys in `.env`, the engagement's folder with its scope file, services
    /// stopped if they run and the user said so (so the containers read the new limits),
    /// `serve` for this engagement, then the run itself, and last a look that the scope file
    /// is still the one written. Nothing is written or made before the launcher is known to be
    /// the pinned one and the services are known to be free, and the scope is on disk before
    /// any service starts. Blocks; off the main thread.
    nonisolated static func bringUp(_ form: DecepticonLaunch, home: URL = DecepticonEnvironment.home,
                                    stoppingServices: Bool = false, downloading: () -> Void = {},
                                    step: (String) -> Void = { _ in }) -> Result<Started, DecepticonSession.Failure> {
        // Asked again here: this is what a caller that skipped `launch()` would reach.
        guard form.launchProblems.isEmpty else {
            return .failure(.init(message: form.launchProblems.first ?? DecepticonLaunch.authorizationProblem))
        }
        let name = form.cleanName
        guard !DecepticonScope.exists(name: name, home: home) else {
            return .failure(.init(message: "An engagement named “\(name)” already has a scope."))
        }
        guard verifiedForConsole() != nil else { return .failure(.init(message: DecepticonPin.notPinnedText)) }
        if let problem = DecepticonStack.problem(home: home, fresh: true) { return .failure(.init(message: problem)) }
        guard let status = launcher(["status", "--json"], timeout: 20) else {
            return .failure(.init(message: DecepticonPin.notPinnedText))
        }
        var running = status.ok && parseServices(status.text).contains(where: \.running)
        guard !running || stoppingServices else { return .failure(.init(message: servicesRunning)) }
        // Before anything of the engagement exists, and before its time is written down: a
        // download that fails or is stopped leaves nothing behind and has used none of it.
        let downloaded: Bool
        let outcome = images(began: downloading, step: step)
        // A stop asked as the download ended is still a stop: it is looked for once more, and
        // in the same breath the download is marked over, so a later one is known to be late.
        let stopAsked = closeDownload()
        switch outcome {
        case .cancelled: return .failure(.init(message: DecepticonImages.cancelledText))
        case .failed(let message): return .failure(.init(message: message))
        case .present, .pulled:
            guard !stopAsked else { return .failure(.init(message: DecepticonImages.cancelledText)) }
            downloaded = outcome == .pulled
        }
        // A download can last an hour: whether the services are free is asked again after
        // one, before anything is written. Something else may have started them meanwhile.
        if downloaded {
            guard let again = launcher(["status", "--json"], timeout: 20) else {
                return .failure(.init(message: DecepticonPin.notPinnedText))
            }
            running = again.ok && parseServices(again.text).contains(where: \.running)
            guard !running || stoppingServices else { return .failure(.init(message: servicesRunning)) }
        }
        // A name taken while the download ran is found here, not after the scope is half made.
        guard !DecepticonScope.exists(name: name, home: home) else {
            return .failure(.init(message: "An engagement named “\(name)” already has a scope."))
        }
        step("Writing the limits…")
        // The scope is the form's own lists, the ones shown beside the authorization box.
        let targets = form.targets, exclusions = form.exclusions
        let written: DecepticonScope.Written
        do {
            try DecepticonEnvironment.write(form.environmentValues, home: home)
            written = try DecepticonScope.create(name: name, targets: targets, exclusions: exclusions, hours: form.hours,
                                                 home: home, now: clock())
        } catch {
            return .failure(.init(message: error.localizedDescription))
        }
        // Until the run is asked for, nothing has started: what was made is taken away again
        // when the launch ends here, so no engagement is left that never ran.
        func ended(_ message: String) -> Result<Started, DecepticonSession.Failure> {
            DecepticonScope.discard(written, name: name, home: home)
            return .failure(.init(message: message))
        }
        if running {
            step("Stopping the services, so they start with the new limits…")
            let stop = launcher(["stop"], timeout: 300)
            guard stop?.ok == true else {
                return ended(complaint(stop, otherwise: "Decepticon's services couldn't be stopped."))
            }
        }
        step("Starting Decepticon's services…")
        let serve = launcher(["serve", "--engagement", name], timeout: 3600)
        guard serve?.ok == true else {
            return ended(complaint(serve, otherwise: "Decepticon's services didn't start."))
        }
        guard clock() < written.until else { return ended(downloaded ? tookTooLongAfterDownload : tookTooLong) }
        guard DecepticonScope.holds(written, name: name, home: home) else {
            return .failure(.init(message: scopeChanged(name)))
        }
        step("Starting the run…")
        let start: Result<String, DecepticonSession.Failure>
        #if TELLURION_TEST_HOOKS
        if let sessionOverride {
            start = sessionOverride(form)
        } else {
            start = DecepticonSession.start(name: name, targets: targets, exclusions: exclusions, goal: form.cleanGoal)
        }
        #else
        start = DecepticonSession.start(name: name, targets: targets, exclusions: exclusions, goal: form.cleanGoal)
        #endif
        switch start {
        case .failure(let failure):
            // No answer is not "no run": whatever may have started is cancelled.
            _ = launcher(["cancel", name], timeout: 60)
            return .failure(failure)
        case .success(let thread):
            // The run is held to the file in the engagement's folder. If that is no longer
            // what the user confirmed, the run doesn't go on.
            guard DecepticonScope.holds(written, name: name, home: home) else {
                _ = launcher(["cancel", name], timeout: 60)
                return .failure(.init(message: scopeChanged(name) + " Its run was cancelled."))
            }
            return .success(Started(thread: thread, until: written.until))
        }
    }

    nonisolated static func scopeChanged(_ name: String) -> String {
        "The scope file of “\(name)” is no longer the one Tellurion wrote from the form: it is missing or was changed."
    }

    /// Before a saved engagement opens: the launcher's pin, then the limits in `.env`. When
    /// a cap is missing or approval is off, the defaults are written and the services are
    /// stopped and served again, so the containers read them. True when that was done.
    /// Blocks; off the main thread.
    nonisolated static func prepare(name: String, home: URL = DecepticonEnvironment.home,
                                    step: (String) -> Void = { _ in }) -> Result<Bool, DecepticonSession.Failure> {
        guard DecepticonLaunch.isName(name), verifiedForConsole() != nil else {
            return .failure(.init(message: DecepticonPin.notPinnedText))
        }
        // `attach` in the console brings the services up when they are down, so this is
        // asked whether or not `serve` is run below.
        if let problem = DecepticonStack.problem(home: home, fresh: true) { return .failure(.init(message: problem)) }
        let repairs = DecepticonEnvironment.limits(home: home).repairs
        guard !repairs.isEmpty else { return .success(false) }
        guard let status = launcher(["status", "--json"], timeout: 20) else {
            return .failure(.init(message: DecepticonPin.notPinnedText))
        }
        do {
            try DecepticonEnvironment.write(repairs, home: home)
        } catch {
            return .failure(.init(message: error.localizedDescription))
        }
        if status.ok, parseServices(status.text).contains(where: \.running) {
            step("Stopping the services, so they start with the limits…")
            let stop = launcher(["stop"], timeout: 300)
            guard stop?.ok == true else {
                return .failure(.init(message: complaint(stop, otherwise: "Decepticon's services couldn't be stopped.")))
            }
        }
        step("Starting Decepticon's services…")
        let serve = launcher(["serve", "--engagement", name], timeout: 3600)
        guard serve?.ok == true else {
            return .failure(.init(message: complaint(serve, otherwise: "Decepticon's services didn't start.")))
        }
        return .success(true)
    }
}
#endif
