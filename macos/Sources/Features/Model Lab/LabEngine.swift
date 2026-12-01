#if os(macOS)
import Foundation

/// The lab's own Python: a folder with MLX in it and nothing else, so what's installed for
/// your other work can't break a run (and a run can't change it).
enum LabEnvironment {
    enum State: Equatable {
        case unknown
        /// Not set up yet.
        case missing
        /// Being set up; the line is what it's doing.
        case settingUp(String)
        case ready(python: String, mlx: String, mlxLM: String)
        case failed(String)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    /// The versions of MLX's language-model package the runner is written against.
    static let package = "mlx-lm>=0.30,<0.34"

    static var python: URL { LabStore.environment.appendingPathComponent("bin/python") }

    /// Training with MLX needs Apple silicon.
    static var isSupported: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    /// The runner inside this app.
    static var runner: URL? {
        HookInstaller.bundled.map { $0.appendingPathComponent("lab_run.py") }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// What a lab process is started with: only what it needs. None of your shell's Python
    /// settings (another Python's packages on the path break MLX in ways that say nothing),
    /// no tokens, and where Hugging Face keeps its models if you moved that.
    static func processEnvironment(_ own: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                           "LANG": "en_US.UTF-8", "PYTHONUNBUFFERED": "1", "PYTHONDONTWRITEBYTECODE": "1",
                           "HF_HUB_DISABLE_TELEMETRY": "1", "TOKENIZERS_PARALLELISM": "false"]
        for key in ["HF_HOME", "HF_HUB_CACHE", "HF_ENDPOINT", "TMPDIR", "USER", "LOGNAME", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY",
                    "https_proxy", "http_proxy", "no_proxy"] {
            if let value = own[key], !value.isEmpty { environment[key] = value }
        }
        return environment
    }

    /// What's installed, from the runner's own answer. Call off the main thread.
    static func check() -> State {
        guard isSupported else { return .failed("Training needs a Mac with Apple silicon.") }
        guard FileManager.default.isExecutableFile(atPath: python.path) else { return .missing }
        guard let runner else { return .failed("This copy of Tellurion is missing the lab's runner.") }
        let process = Process()
        process.executableURL = python
        process.arguments = [runner.path, "check"]
        process.environment = processEnvironment()
        let result = ProcessRunner.run(process, timeout: 60)
        for line in result.text.split(whereSeparator: \.isNewline) {
            if case .versions(let python, let mlx, let mlxLM)? = LabEvent.parse(String(line)) {
                guard let python, let mlx, let mlxLM else { return .missing }
                return .ready(python: python, mlx: mlx, mlxLM: mlxLM)
            }
        }
        return .missing
    }

    /// One step of setting up: a program and its arguments, and what to say while it runs.
    struct Step: Equatable {
        let says: String
        let tool: String
        let arguments: [String]
    }

    /// How the environment is made with what's on this Mac: with `uv` when it's there (it
    /// brings its own Python and takes seconds), else with a Python that's new enough.
    static func steps(uv: String?, python: String?, folder: String = LabStore.environment.path) -> [Step]? {
        let target = folder + "/bin/python"
        if let uv {
            return [Step(says: "Making a Python of the lab's own", tool: uv, arguments: ["venv", folder, "--python", "3.12", "--quiet", "--allow-existing"]),
                    Step(says: "Installing MLX (about 400 MB)", tool: uv, arguments: ["pip", "install", "--python", target, "--quiet", package])]
        }
        guard let python else { return nil }
        return [Step(says: "Making a Python of the lab's own", tool: python, arguments: ["-m", "venv", folder]),
                Step(says: "Updating its installer", tool: target, arguments: ["-m", "pip", "install", "--quiet", "--upgrade", "pip"]),
                Step(says: "Installing MLX (about 400 MB)", tool: target, arguments: ["-m", "pip", "install", "--quiet", package])]
    }

    /// A Python on this Mac that MLX runs on (3.10 or newer); the one macOS ships is older.
    /// Call off the main thread.
    static func suitablePython() -> String? {
        let home = NSHomeDirectory()
        var candidates = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", home + "/.local/bin/python3"]
        for minor in (10...13).reversed() {
            candidates += ["/opt/homebrew/bin/python3.\(minor)", "/usr/local/bin/python3.\(minor)"]
        }
        return candidates.first { path in
            guard FileManager.default.isExecutableFile(atPath: path) else { return false }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = ["-c", "import sys; print(sys.version_info[0], sys.version_info[1])"]
            process.environment = processEnvironment()
            let parts = ProcessRunner.run(process, timeout: 10).text.split(separator: " ").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return parts.count == 2 && parts[0] == 3 && parts[1] >= 10
        }
    }

    /// Makes the environment, saying what it's doing as it goes. Call off the main thread.
    static func setUp(progress: @escaping (String) -> Void) -> State {
        guard isSupported else { return .failed("Training needs a Mac with Apple silicon.") }
        let uv = ToolPath.find("uv")
        guard let steps = steps(uv: uv, python: uv == nil ? suitablePython() : nil) else {
            return .failed("The lab needs uv, or Python 3.10 or newer, to set itself up. The quickest way is to run “brew install uv” in a terminal, then try again.")
        }
        try? FileManager.default.createDirectory(at: LabStore.folder, withIntermediateDirectories: true)
        for step in steps {
            progress(step.says)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: step.tool)
            process.arguments = step.arguments
            process.environment = processEnvironment()
            let result = ProcessRunner.run(process, timeout: 1800)
            guard result.status == 0 else {
                let said = (result.launchError ?? (result.errorText.isEmpty ? result.text : result.errorText)).trimmingCharacters(in: .whitespacesAndNewlines)
                let tail = said.split(whereSeparator: \.isNewline).suffix(3).joined(separator: " ")
                return .failed("\(step.says) didn't work." + (tail.isEmpty ? "" : " " + String(tail.prefix(400))))
            }
        }
        progress("Checking it")
        let state = check()
        return state.isReady ? state : .failed("It installed, but MLX doesn't start. Remove the lab's environment and set it up again.")
    }

    /// Removes the environment (to set it up afresh, or to get the space back).
    static func remove() {
        try? FileManager.default.removeItem(at: LabStore.environment)
    }
}

/// One run of the lab's runner: started, listened to line by line, and stopped.
final class LabProcess {
    private let process = Process()
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.lab-process")
    private var buffer = Data()
    private var errors = Data()
    private var finished = false
    /// Whether it said how it ended ("done", "stopped" or an error) before it exited.
    private var concluded = false

    /// Each event, on the main queue; then `ended` once, with the last of what it wrote
    /// to standard error when it went without a word.
    private let onEvent: (LabEvent) -> Void

    init(arguments: [String], onEvent: @escaping (LabEvent) -> Void) {
        self.onEvent = onEvent
        process.arguments = arguments
    }

    var isRunning: Bool { process.isRunning }

    /// Starts it. False when the lab isn't set up.
    @discardableResult
    func start() -> Bool {
        guard let runner = LabEnvironment.runner, FileManager.default.isExecutableFile(atPath: LabEnvironment.python.path) else {
            onEvent(.failed("The lab isn't set up yet."))
            return false
        }
        process.executableURL = LabEnvironment.python
        process.arguments = [runner.path] + (process.arguments ?? [])
        process.environment = LabEnvironment.processEnvironment()
        try? FileManager.default.createDirectory(at: LabStore.folder, withIntermediateDirectories: true)
        process.currentDirectoryURL = LabStore.folder
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.queue.async { self?.take(data) }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.queue.async {
                guard let self, !data.isEmpty else { return }
                // Progress bars and notes: only the end is ever wanted, to explain a crash.
                self.errors.append(data)
                if self.errors.count > 16_384 { self.errors.removeFirst(self.errors.count - 8192) }
            }
        }
        process.terminationHandler = { [weak self] process in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let rest = (try? out.fileHandleForReading.readToEnd()) ?? Data()
            self?.queue.async { self?.end(rest, status: process.terminationStatus) }
        }
        do {
            try process.run()
            return true
        } catch {
            onEvent(.failed("Couldn't start the lab's Python: \(error.localizedDescription)"))
            return false
        }
    }

    private func take(_ data: Data) {
        guard !data.isEmpty, !finished else { return }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            emit(line)
        }
        // A line this long isn't one of ours.
        if buffer.count > LabEvent.longest { buffer.removeAll() }
    }

    private func emit(_ line: Data) {
        guard let event = LabEvent.parse(String(decoding: line, as: UTF8.self)) else { return }
        switch event {
        case .done, .stopped, .failed, .fetched: concluded = true
        default: break
        }
        DispatchQueue.main.async { self.onEvent(event) }
    }

    private func end(_ rest: Data, status: Int32) {
        guard !finished else { return }
        take(rest)
        if !buffer.isEmpty { emit(buffer) }
        finished = true
        guard !concluded else { return }
        // It went without saying how: killed, or crashed inside a library.
        let said = String(decoding: errors, as: UTF8.self)
        let message = Self.explain(status: status, errors: said)
        DispatchQueue.main.async { self.onEvent(status == SIGTERM || status == 15 ? .stopped : .failed(message)) }
    }

    /// Why a run that died without a word probably did.
    static func explain(status: Int32, errors: String) -> String {
        let lower = errors.lowercased()
        if lower.contains("out of memory") || lower.contains("insufficient memory") || status == 9 || status == 137 {
            return "It ran out of memory. Try a smaller model, a smaller batch, or fewer layers."
        }
        let last = errors.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty && !$0.contains("it/s]") && !$0.contains("%|") }
        return "It stopped unexpectedly." + (last.map { " The last thing it said: " + String($0.prefix(300)) } ?? "")
    }

    func pause() {
        if process.isRunning { kill(process.processIdentifier, SIGSTOP) }
    }

    func resume() {
        if process.isRunning { kill(process.processIdentifier, SIGCONT) }
    }

    /// Asks it to stop, and ends it a few seconds later if it didn't. A paused one is
    /// woken first, or it would never hear.
    func stop() {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        kill(pid, SIGCONT)
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) { [process] in
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}
#endif
