#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Decepticon's own CLI in a real Tellurion terminal.
///
/// The SwiftUI overview is a launcher and status surface. The terminal below it is the
/// product: every Decepticon mode, slash command, interactive form and streaming Blue
/// notice stays available there, including ones newer than this integration knows about.
@MainActor
final class DecepticonWorkspace: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case overview
        case engagements
        case console
        case diagnostics

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "Overview"
            case .engagements: return "Engagements"
            case .console: return "Console"
            case .diagnostics: return "Diagnostics"
            }
        }

        var detail: String {
            switch self {
            case .overview: return "Start, resume and monitor"
            case .engagements: return "Saved workspaces and scope"
            case .console: return "The full Decepticon CLI"
            case .diagnostics: return "Install, services and logs"
            }
        }

        var symbol: String {
            switch self {
            case .overview: return "shield.lefthalf.filled"
            case .engagements: return "scope"
            case .console: return "apple.terminal"
            case .diagnostics: return "stethoscope"
            }
        }
    }

    enum State: Equatable {
        case unknown
        case notInstalled
        case installed
        case running
    }

    enum SessionState: Equatable {
        case notStarted
        case ready
        case attaching
        case attached
        case stopped
    }

    struct Engagement: Identifiable, Equatable {
        let name: String
        /// The launcher said `red approved` for it, in those words. Never true otherwise.
        let ready: Bool
        var id: String { name }

        /// What the list says under its name.
        var scopeNote: String {
            ready ? "Scope loaded; Red can start." : "Scope needs review before Red."
        }
    }

    struct Service: Identifiable, Equatable {
        let name: String
        let state: String
        let health: String
        var id: String { name }

        var running: Bool {
            ["running", "restarting"].contains(state.lowercased())
        }
    }

    static let shared = DecepticonWorkspace()

    /// The official launcher is the only supported host: it owns onboarding, migrations,
    /// Compose profiles, workspace selection and the CLI's service wiring.
    nonisolated static let repository = "https://github.com/BitterSecurity/Decepticon"
    /// The open-source release whose launcher and CLI contracts this host was checked
    /// against. Decepticon owns migrations and can update its own services.
    nonisolated static let checkedRelease = "v2.2.2"
    nonisolated static var home: URL {
        URL(fileURLWithPath: HookInstaller.home).appendingPathComponent(".decepticon", isDirectory: true)
    }
    @Published var page: Page = .overview
    @Published private(set) var state: State = .unknown
    @Published private(set) var sessionState: SessionState = .notStarted
    @Published private(set) var cli: Ghostty.SurfaceView?
    @Published private(set) var engagements: [Engagement] = []
    @Published private(set) var services: [Service] = []
    @Published private(set) var version = ""
    @Published private(set) var doctorSummary: String?
    @Published var busy = false
    /// `decepticon stop` is running. It is its own process, so it works whatever the console
    /// is doing, a launch in progress included.
    @Published private(set) var stopping = false
    @Published var selectedEngagement: String?
    @Published private(set) var shownPage: Page?
    @Published private(set) var alert: String?

    private weak var host: Ghostty.App?
    private var timer: Timer?
    private var checking = false
    private var surfaceCancellables: Set<AnyCancellable> = []

    #if TELLURION_TEST_HOOKS
    /// Tests stand in for the launcher, for the process Stop starts and for the console's
    /// keyboard, so nothing of Decepticon's runs and what would be typed can be read.
    nonisolated(unsafe) static var executableOverride: String?
    static var stopRunnerOverride: ((String, @escaping (Int32) -> Void) -> Bool)?
    static var typedOverride: ((String) -> Void)?
    #endif

    private init() {}

    nonisolated static func executable() -> String? {
        #if TELLURION_TEST_HOOKS
        if let executableOverride { return executableOverride }
        #endif
        if let found = ToolPath.find("decepticon") { return found }
        let inHome = URL(fileURLWithPath: HookInstaller.home).appendingPathComponent(".local/bin/decepticon").path
        return FileManager.default.isExecutableFile(atPath: inHome) ? inHome : nil
    }

    nonisolated static var installed: Bool { executable() != nil }

    nonisolated static var generatedEnvironmentFile: URL {
        AgentTools.supportFolder.appendingPathComponent("decepticon", isDirectory: true)
            .appendingPathComponent("decepticon.environment")
    }

    nonisolated static var generatedConfigDirectory: URL {
        AgentTools.supportFolder.appendingPathComponent("decepticon", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
    }

    func attach(host: Ghostty.App) {
        self.host = host
        guard cli == nil else {
            refresh()
            startTimer()
            return
        }
        makeTerminal(host)
        refresh()
        startTimer()
    }

    /// The view went away. Docker and the CLI remain running, as Decepticon intends; only
    /// the status sampling stops.
    func detach() {
        timer?.invalidate()
        timer = nil
    }

    func resumeAtLaunch() {
        guard TellurionSettings.isOn(.decepticon), Self.installed else { return }
        if case .notStarted = sessionState { sessionState = .ready }
        refresh()
    }

    func turnedOff() {
        detach()
        if cli != nil {
            cli = nil
            surfaceCancellables.removeAll()
        }
        busy = false
        alert = nil
    }

    func trigger(page pageValue: Page) {
        page = pageValue
        shownPage = pageValue
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func makeTerminal(_ host: Ghostty.App) {
        guard let app = host.app else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = Self.home.path
        config.environmentVariables = Self.terminalEnvironment()
        let surface = Ghostty.SurfaceView(app, baseConfig: config)
        cli = surface
        VerticalTabsAgents.shared.setStaticAgent(.decepticon, task: "Red team workspace", on: surface)
        surface.$title
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak surface] title in
                guard let self, let surface, surface.pwd == Self.home.path, self.busy else { return }
                if title.hasSuffix("decepticon") {
                    // The shell prompt is back after a typed Decepticon command. This does not
                    // count while the long-lived CLI itself is still in front.
                    self.busy = false
                    if case .attaching = self.sessionState { self.sessionState = .attached }
                    self.refresh()
                }
            }
            .store(in: &surfaceCancellables)
    }

    /// Decepticon reads its environment when the CLI starts. Tellurion's generated files
    /// make Decepticon look in this app's private support folder rather than sharing state
    /// with a separately installed launcher.
    private func prepareEnvironment() -> String? {
        do {
            try Self.prepareFiles(home: Self.home, environmentFile: Self.generatedEnvironmentFile,
                                  configDirectory: Self.generatedConfigDirectory)
            return Self.generatedEnvironmentFile.path
        } catch {
            alert = "Couldn't prepare Decepticon's files: \(error.localizedDescription)"
            return nil
        }
    }

    /// Makes the folders and the environment file the launcher is pointed at. The first time
    /// there is no `.env` yet (onboarding writes it), so the file starts as a copy of `.env`,
    /// of the installer's `.env.example`, or empty. Once it exists it is left as it is: the
    /// variables in `terminalEnvironment()` reach the launcher through its environment, and
    /// are not written into the file.
    nonisolated static func prepareFiles(home: URL, environmentFile: URL, configDirectory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        try fm.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: environmentFile.deletingLastPathComponent(), withIntermediateDirectories: true)

        if !fm.fileExists(atPath: environmentFile.path) {
            let env = home.appendingPathComponent(".env")
            let template = home.appendingPathComponent(".env.example")
            if let source = [env, template].first(where: { fm.fileExists(atPath: $0.path) }) {
                try fm.copyItem(at: source, to: environmentFile)
            } else {
                try Data().write(to: environmentFile)
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: environmentFile.path)
        }

        let legacy = home.appendingPathComponent("config", isDirectory: true)
        for item in (try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)) ?? [] {
            let target = configDirectory.appendingPathComponent(item.lastPathComponent)
            if !fm.fileExists(atPath: target.path) {
                try? fm.createSymbolicLink(at: target, withDestinationURL: item)
            }
        }
    }

    nonisolated static func terminalEnvironment() -> [String: String] {
        [
            "DECEPTICON_HOME": home.path,
            "DECEPTICON_ENV_FILE": generatedEnvironmentFile.path,
            "DECEPTICON_CONFIG_DIR": generatedConfigDirectory.path,
            "AUTO_UPDATE": "false",
            "TERM": "xterm-256color",
            "COLORTERM": "truecolor",
        ]
    }

    /// Types a line into the console's shell. Only the actions that start something there use
    /// it, and each sets `busy` first, so nothing is typed while the CLI is in front: text
    /// typed then would reach the agent as a prompt. Stop never comes through here.
    private func type(_ line: String, tries: Int = 10) {
        #if TELLURION_TEST_HOOKS
        if let typedOverride = Self.typedOverride { return typedOverride(line) }
        #endif
        guard let model = cli?.surfaceModel else {
            // The terminal is still coming up. Without one there is nothing to wait for.
            guard cli != nil, tries > 0 else {
                busy = false
                alert = "Decepticon's console isn't open yet. Open the Decepticon window and try again."
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.type(line, tries: tries - 1) }
            return
        }
        model.sendText(line)
        model.sendKeyEvent(.init(key: .enter, action: .press, text: "\r"))
        model.sendKeyEvent(.init(key: .enter, action: .release))
    }

    private func focusConsole() {
        guard let cli else { return }
        Ghostty.moveFocus(to: cli)
        trigger(page: .console)
    }

    func onboard() {
        guard !busy else { return }
        guard let binary = installedNow() else {
            alert = "The Decepticon launcher isn't installed. Run Install first."
            return
        }
        guard prepareEnvironment() != nil else { return }

        sessionState = .ready
        busy = true
        type("clear; printf '\\nDecepticon setup\\n\\n'; HISTFILE=/dev/null \(AgentTools.shellQuote(binary)) onboard; printf '\\nSetup finished. Start Decepticon when ready.\\n'; exec ${SHELL:-/bin/zsh} -l\n")
        focusConsole()
    }

    func launch() {
        guard !busy else { return }
        guard let binary = installedNow() else {
            alert = "The Decepticon launcher isn't installed. Run Install first."
            return
        }
        guard prepareEnvironment() != nil else { return }

        sessionState = .attaching
        busy = true
        type("clear; HISTFILE=/dev/null \(AgentTools.shellQuote(binary)) start --no-update; printf '\\nDecepticon console closed.\\n'; exec ${SHELL:-/bin/zsh} -l\n")
        focusConsole()
    }

    func attach(_ engagement: Engagement, continuing: Bool = false) {
        guard !busy else { return }
        guard let binary = installedNow() else {
            alert = "The Decepticon launcher isn't installed. Run Install first."
            return
        }
        guard prepareEnvironment() != nil else { return }

        selectedEngagement = engagement.name
        sessionState = .attaching
        busy = true
        let suffix = continuing ? " --continue" : ""
        type("clear; HISTFILE=/dev/null \(AgentTools.shellQuote(binary)) attach \(AgentTools.shellQuote(engagement.name))\(suffix) --no-update; printf '\\nDecepticon console closed.\\n'; exec ${SHELL:-/bin/zsh} -l\n")
        focusConsole()
    }

    func resumeLatest() {
        guard !busy else { return }
        guard let binary = installedNow() else {
            alert = "The Decepticon launcher isn't installed. Run Install first."
            return
        }
        guard prepareEnvironment() != nil else { return }

        sessionState = .attaching
        busy = true
        type("clear; HISTFILE=/dev/null \(AgentTools.shellQuote(binary)) start --resume --no-update; printf '\\nDecepticon console closed.\\n'; exec ${SHELL:-/bin/zsh} -l\n")
        focusConsole()
    }

    func openConsole() {
        focusConsole()
    }

    func consoleReturned() {
        guard busy else { return }
        busy = false
        if case .attaching = sessionState { sessionState = .attached }
    }

    func dismissAlert() {
        alert = nil
    }

    func revealHome() {
        NSWorkspace.shared.activateFileViewerSelecting([Self.home])
    }

    func showLogs() {
        guard let binary = installedNow() else { return }
        let values = Self.terminalEnvironment()
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\(AgentTools.shellQuote($0.value))" }
            .joined(separator: " ")
        SetupChecks.openTab(running: "env \(values) \(AgentTools.shellQuote(binary)) logs")
    }

    /// Decepticon may have been installed after this window opened: look for it again before
    /// trying the launcher. Do not use a "not installed yet" glance for the transition to a
    /// different page, since slowed background checks may still say so.
    private func installedNow() -> String? {
        if let binary = Self.executable() {
            state = .installed
            return binary
        }
        return nil
    }

    /// The official installer runs in the console so its progress and any PATH instructions
    /// remain visible.
    func install() {
        guard !busy else { return }
        if Self.installed { return openConsole() }
        busy = true
        trigger(page: .console)
        type("clear; printf '\\nInstalling Decepticon\\n\\n'; curl -fsSL https://decepticon.red/install | bash; printf '\\nLauncher installed. Open Tellurion again if this was its first use.\\n'; exec ${SHELL:-/bin/zsh} -l\n")
        focusConsole()
    }

    /// Stops Decepticon's services with `decepticon stop`, run as a process of its own. It is
    /// never typed into the console: the CLI may be in front there, and it does not wait for
    /// `busy`, so it works while a launch is in progress.
    func stopServices() {
        guard !stopping else { return }
        guard let binary = installedNow() else {
            alert = "The Decepticon launcher isn't installed. Run Install first."
            return
        }
        let done: (Int32) -> Void = { [weak self] status in self?.finishStop(status: status) }
        stopping = true
        #if TELLURION_TEST_HOOKS
        let started = Self.stopRunnerOverride?(binary, done) ?? Self.runStop(binary, done: done)
        #else
        let started = Self.runStop(binary, done: done)
        #endif
        if !started { finishStop(status: -1) }
    }

    /// Starts `decepticon stop`. `done` gets its exit status on the main queue. False when the
    /// process couldn't be started.
    private static func runStop(_ binary: String, done: @escaping (Int32) -> Void) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["stop"]
        process.environment = EventToken.scrubbed(ProcessInfo.processInfo.environment)
            .merging(Self.terminalEnvironment()) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.main.async { done(status) }
        }
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }

    func finishStop(status: Int32) {
        guard stopping else { return }
        stopping = false
        if status == 0 {
            sessionState = .stopped
        } else {
            alert = "Decepticon's services couldn't be stopped."
        }
        refresh()
    }

    private func refresh() {
        guard !checking else { return }
        checking = true
        guard let binary = Self.executable() else {
            state = .notInstalled
            version = ""
            services = []
            engagements = []
            checking = false
            return
        }
        if state == .unknown { state = .installed }
        DispatchQueue.global(qos: .utility).async { [weak self, binary] in
            let status = Self.run(binary, ["status", "--json"], timeout: 20)
            let engagements = Self.run(binary, ["engagements"], timeout: 20)
            let version = Self.run(binary, ["--version"], timeout: 10)
            let doctor = Self.run(binary, ["doctor", "--json"], timeout: 30)

            DispatchQueue.main.async {
                guard let self else { return }
                self.checking = false
                if version.ok {
                    self.version = version.output.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if status.ok {
                    self.services = Self.parseServices(status.output)
                    self.state = self.services.contains { $0.running } ? .running : .installed
                } else {
                    self.services = []
                    if self.state == .unknown { self.state = .installed }
                }
                if engagements.ok {
                    self.engagements = Self.parseEngagements(engagements.output)
                } else {
                    self.engagements = []
                }
                if doctor.ok {
                    self.doctorSummary = Self.summary(of: doctor.output)
                }
                if let problem = Self.problem(status: status, doctor: doctor) {
                    self.alert = problem
                } else if self.alert?.hasPrefix("Decepticon's services don't") == true
                            || self.alert?.hasPrefix("Diagnostics") == true {
                    self.alert = nil
                }
            }
        }
    }

    private struct Run {
        let status: Int32
        let output: String
        var timedOut = false
        var ok: Bool { status == 0 && !timedOut }
    }

    private nonisolated static func run(_ binary: String, _ arguments: [String], timeout: TimeInterval) -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = EventToken.scrubbed(ProcessInfo.processInfo.environment)
            .merging(Self.terminalEnvironment()) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let reading = DispatchGroup()
        reading.enter()
        var data = Data()
        DispatchQueue.global(qos: .utility).async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            reading.leave()
        }
        do {
            try process.run()
        } catch {
            reading.leave()
            return Run(status: -1, output: error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(timeout)
        var timedOut = false
        while process.isRunning, Date() < deadline {
            usleep(100_000)
        }
        if process.isRunning {
            timedOut = true
            process.terminate()
            usleep(UInt32(ProcessRunner.stopGrace * 1_000_000))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        if reading.wait(timeout: .now() + 2) == .timedOut {
            try? pipe.fileHandleForReading.close()
        }
        process.waitUntilExit()
        return Run(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self), timedOut: timedOut)
    }

    nonisolated static func parseServices(_ output: String) -> [Service] {
        guard let data = output.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            let name = row["Service"] as? String ?? row["Name"] as? String ?? row["service"] as? String
            guard let name, !name.isEmpty else { return nil }
            let state = row["State"] as? String ?? row["Status"] as? String ?? "unknown"
            let health = row["Health"] as? String ?? row["Status"] as? String ?? ""
            return Service(name: name, state: state, health: health)
        }
    }

    /// Whether the doctor JSON says a required check failed. A report without `ok` is not
    /// treated as a failure: the text is still useful on versions that changed their schema.
    nonisolated static func doctorProblem(_ output: String) -> Bool {
        guard let data = output.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = object["ok"] as? Bool else { return false }
        return !ok
    }

    /// The rows of `decepticon engagements`: a name, padded, then `red approved` or
    /// `not approved`. Only a row that ends in exactly `red approved` is ready; `not approved`
    /// and anything this doesn't recognize are not. A long name is followed by one space, so
    /// the state is read from the end of the row.
    nonisolated static func parseEngagements(_ output: String) -> [Engagement] {
        output.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("No engagements") else { return nil }
            for (state, ready) in [(" red approved", true), (" not approved", false)] where line.hasSuffix(state) {
                let name = String(line.dropLast(state.count)).trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, !name.contains(" ") else { return nil }
                return Engagement(name: name, ready: ready)
            }
            // A name alone, as an older launcher might print it. One with spaces in it isn't a
            // name: better no row than one that can't be opened.
            return line.contains(" ") ? nil : Engagement(name: line, ready: false)
        }
    }

    private nonisolated static func summary(of doctor: String) -> String {
        if let data = doctor.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ok = object["ok"] as? Bool {
            return ok ? "Decepticon diagnostics pass." : "Decepticon diagnostics found a problem."
        }
        return doctor.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func problem(status: Run, doctor: Run) -> String? {
        if !status.ok {
            return "Decepticon's services don't answer yet. Is Docker running?"
        }
        if doctor.ok, Self.doctorProblem(doctor.output) {
            return "Diagnostics found something that needs attention."
        }
        return nil
    }
}
#endif
