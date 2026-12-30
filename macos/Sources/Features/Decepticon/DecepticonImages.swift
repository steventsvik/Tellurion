#if os(macOS)
import Foundation
import os

/// The container images an engagement's services run from, looked for and, when any is
/// missing, downloaded before the engagement's scope is written.
///
/// The launcher has no command that only downloads: `serve` leaves it to Docker, as part of
/// starting the services, after the scope file with its time limit is on disk. A first
/// download of several gigabytes then runs on the engagement's authorized time. So this one
/// step asks Docker directly, and nothing else of Decepticon's does: which images the two
/// services `serve` starts need, whether they are here, and `docker compose pull` for those
/// services when they aren't. It is the launcher's own Compose project, file and `--env-file`.
/// The file is the one checked against the hash built into Tellurion, read again here, and
/// the image tag is the pinned version, said in the environment, which Compose puts before
/// anything in `.env`. Tellurion passes `.env` by its path and never opens it.
enum DecepticonImages {
    /// What `serve` starts: Compose brings up what these two depend on with them.
    static let services = ["langgraph", "skillogy"]

    enum Outcome: Equatable {
        /// Every image was here already: nothing was downloaded.
        case present
        case pulled
        /// The user stopped the download.
        case cancelled
        case failed(String)
    }

    /// Runs `docker` with these arguments. `line` is given what it prints, a line at a time,
    /// as it comes. It stops early, with the program stopped, once `cancelled` says so.
    typealias Docker = (_ arguments: [String], _ timeout: TimeInterval, _ line: ((String) -> Void)?,
                        _ cancelled: () -> Bool) -> ProcessRunner.Output

    static let cancelledText = "The download of Decepticon's images was stopped. No engagement was made, and no authorized time has begun."

    /// The arguments every Compose call starts with: the launcher's project name, its file and
    /// its `--env-file`. `stack` is `DECEPTICON_STACK_NAME`, as the launcher reads it.
    static func compose(home: URL, stack: String?) -> [String] {
        let project = "decepticon" + ((stack?.isEmpty == false) ? "-" + (stack ?? "") : "")
        return ["compose", "--progress", "plain", "-p", project,
                "-f", home.appendingPathComponent("docker-compose.yml").path,
                "--env-file", home.appendingPathComponent(".env").path]
    }

    /// The images named in what `config --images` printed: one a line, no more than 32, and
    /// nothing that isn't an image's name.
    static func names(_ output: String) -> [String] {
        var seen = Set<String>(), result: [String] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let name = line.trimmingCharacters(in: .whitespaces)
            guard isName(name), seen.insert(name).inserted else { continue }
            result.append(name)
        }
        return Array(result.prefix(32))
    }

    static func isName(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, text.utf8.count <= 255,
              CharacterSet.alphanumerics.contains(first), first.isASCII else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/:@-")
        return text.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// Decepticon's own images carry the pinned version as their tag. One that doesn't is not
    /// this release's, whatever made Compose name it.
    static func unpinned(_ images: [String]) -> [String] {
        images.filter { $0.lowercased().contains("/decepticon-") && !$0.hasSuffix(":" + DecepticonPin.version) }
    }

    /// The images Docker says it doesn't have, from what `image inspect` printed.
    static func missing(_ errorText: String, of images: [String]) -> [String] {
        let marker = "No such image: "
        var named = Set<String>()
        for line in errorText.split(whereSeparator: \.isNewline) {
            guard let range = line.range(of: marker) else { continue }
            named.insert(line[range.upperBound...].trimmingCharacters(in: .whitespaces))
        }
        return images.filter(named.contains)
    }

    /// The image a line of the download's progress says is done; nil for any other line.
    static func pulled(_ line: String) -> String? {
        let words = line.split(separator: " ")
        guard words.count == 3, words[0] == "Image", words[2] == "Pulled" else { return nil }
        return String(words[1])
    }

    static let progressPrefix = "Downloading Decepticon's images"

    static func progress(done: Int, of total: Int) -> String {
        progressPrefix + ", several gigabytes the first time: \(done) of \(total) are here. "
            + "The engagement's time hasn't begun…"
    }

    /// Why Docker failed, from what it printed: its last line that says anything.
    static func reason(_ output: ProcessRunner.Output) -> String {
        if let error = output.launchError { return "Docker's command couldn't be run. " + DecepticonText.plain(error, limit: 200) }
        if output.timedOut { return "It took too long and was stopped." }
        let lines = (output.errorText + "\n" + output.text).split(whereSeparator: \.isNewline)
            .map { DecepticonText.plain(String($0), limit: 300) }.filter { !$0.isEmpty }
        let telling = lines.last { $0.lowercased().contains("error") || $0.lowercased().contains("denied") } ?? lines.last
        return telling.map { "Docker said: " + $0 } ?? "Docker gave no reason."
    }

    static func failure(_ images: [String], _ output: ProcessRunner.Output) -> String {
        let named = images.prefix(3).joined(separator: ", ") + (images.count > 3 ? " and \(images.count - 3) more" : "")
        let what = images.isEmpty ? "Decepticon's images" : (images.count == 1 ? "Decepticon's image " : "Decepticon's images ") + named
        return "Couldn't download \(what). \(reason(output)) No engagement was made, and no authorized time has begun."
    }

    /// Makes sure the images `serve` needs are here, downloading what is missing. Nothing of
    /// an engagement exists yet when this runs, and nothing is started by it. `began` is
    /// called when a download starts. Blocks; off the main thread.
    static func ready(home: URL = DecepticonEnvironment.home, stack: String? = DecepticonEnvironment.additions()["DECEPTICON_STACK_NAME"],
                      stackProblem: (URL) -> String? = { DecepticonStack.problem(home: $0, fresh: true) },
                      docker: Docker? = DecepticonImages.found(), cancelled: () -> Bool = { false },
                      began: () -> Void = {}, step: (String) -> Void = { _ in }) -> Outcome {
        // Only the release's own compose file says which images: with it changed, nothing is asked.
        if let problem = stackProblem(home) { return .failed(problem) }
        guard let docker else { return .failed(DecepticonDocker.noCommandText) }
        let base = compose(home: home, stack: stack)
        let listed = docker(base + ["config", "--images"] + services, 30, nil, cancelled)
        guard listed.ok else {
            return .failed("Docker couldn't say which images Decepticon needs. \(reason(listed)) No engagement was made.")
        }
        let images = names(listed.text)
        guard !images.isEmpty else { return .failed("Docker named no images for Decepticon's services. No engagement was made.") }
        let wrong = unpinned(images)
        guard wrong.isEmpty else {
            return .failed("Not release \(DecepticonPin.version)'s image: \(wrong.prefix(3).joined(separator: ", ")). Nothing was downloaded or started.")
        }
        /// The images that aren't here, or why Docker couldn't say.
        func absent() -> (gone: [String], problem: String?) {
            let asked = docker(["image", "inspect", "--format", "{{.Id}}"] + images, 30, nil, cancelled)
            if asked.ok { return ([], nil) }
            let gone = missing(asked.errorText, of: images)
            guard gone.isEmpty else { return (gone, nil) }
            return ([], "Docker couldn't say which of Decepticon's images are here. \(reason(asked)) No engagement was made.")
        }
        let (before, problem) = absent()
        if let problem { return .failed(problem) }
        guard !before.isEmpty else { return .present }
        guard !cancelled() else { return .cancelled }
        began()
        let here = OSAllocatedUnfairLock(initialState: Set(images).subtracting(before))
        step(progress(done: images.count - before.count, of: images.count))
        let pull = withoutActuallyEscaping(step) { step in
            docker(base + ["pull", "--include-deps"] + services, 3600, { line in
                guard let image = pulled(line), images.contains(image) else { return }
                let done = here.withLock { $0.insert(image); return $0.count }
                step(progress(done: done, of: images.count))
            }, cancelled)
        }
        guard !cancelled() else { return .cancelled }
        // Asked again whatever the download answered: what counts is what is here now.
        let after = absent()
        if let problem = after.problem { return .failed(pull.ok ? problem : failure(before, pull)) }
        if after.gone.isEmpty, pull.ok { return .pulled }
        return .failed(failure(after.gone.isEmpty ? before : after.gone, pull))
    }

    /// Docker's command where the launcher would find it, ready to be run; nil when it isn't
    /// on this Mac.
    static func found() -> Docker? {
        let environment = DecepticonEnvironment.process()
        let home = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
        guard let binary = DecepticonDocker.command(home: home, environment: environment,
                                                    exists: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return { arguments, timeout, line, cancelled in
            run(binary, arguments, environment: environment, timeout: timeout, line: line, cancelled: cancelled)
        }
    }

    /// Runs one program to its end, handing on what it prints a line at a time, and stops it
    /// when `cancelled` says so or its time is up: asked first, then killed. The arguments go
    /// to the program as they are; no shell reads them. Blocks.
    static func run(_ binary: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval,
                    line: ((String) -> Void)?, cancelled: () -> Bool, maxOutput: Int = 1 << 20) -> ProcessRunner.Output {
        OffMain.require("running Docker")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = environment.merging(["COMPOSE_ANSI": "never"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        struct Kept { var out = Data(); var err = Data(); var partial = Data() }
        let kept = OSAllocatedUnfairLock(initialState: Kept())
        let reading = DispatchGroup()
        func read(_ pipe: Pipe, error: Bool) {
            reading.enter()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    reading.leave()
                    return
                }
                let lines: [String] = kept.withLock { kept in
                    if error {
                        if kept.err.count < maxOutput { kept.err.append(data.prefix(maxOutput - kept.err.count)) }
                    } else if kept.out.count < maxOutput {
                        kept.out.append(data.prefix(maxOutput - kept.out.count))
                    }
                    // Progress is on standard error; only its whole lines are handed on.
                    guard error else { return [] }
                    kept.partial.append(data)
                    var whole: [String] = []
                    while let end = kept.partial.firstIndex(of: 0x0A) {
                        whole.append(String(decoding: kept.partial[kept.partial.startIndex..<end], as: UTF8.self))
                        kept.partial = Data(kept.partial[kept.partial.index(after: end)...])
                    }
                    if kept.partial.count > 65_536 { kept.partial = Data() }
                    return whole
                }
                for text in lines { line?(text) }
            }
        }
        do {
            try process.run()
        } catch {
            return ProcessRunner.Output(status: -1, stdout: Data(), stderr: Data(), launchError: "\(error)")
        }
        read(out, error: false)
        read(err, error: true)
        let deadline = Date().addingTimeInterval(max(timeout, 0))
        var timedOut = false, asked: Date?
        while process.isRunning {
            if let asked {
                if Date().timeIntervalSince(asked) > ProcessRunner.stopGrace { kill(process.processIdentifier, SIGKILL) }
            } else if cancelled() || Date() >= deadline {
                timedOut = !cancelled()
                process.terminate()
                asked = Date()
            }
            usleep(50_000)
        }
        // Whatever it left running may hold the pipes: what it printed is waited for briefly.
        if reading.wait(timeout: .now() + 2) == .timedOut {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
        }
        let result = kept.withLock { $0 }
        return ProcessRunner.Output(status: process.terminationStatus, stdout: result.out, stderr: result.err, timedOut: timedOut)
    }
}
#endif
