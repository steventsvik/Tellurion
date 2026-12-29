#if os(macOS)
import AppKit
import Combine
import os
import SwiftUI
import UserNotifications

/// Decepticon in Tellurion: the user's own Decepticon, at one pinned version, behind
/// Tellurion's form.
///
/// Nothing here starts Decepticon, an engagement or a run by itself. The launcher is
/// installed on a click, checked against the pin before every run, and an engagement starts
/// only from the New Engagement form with its authorization box ticked. Decepticon's data is
/// its own, in `~/.decepticon`; none of it is kept in Tellurion's folders.
@MainActor
final class DecepticonWorkspace: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case overview
        case new
        case engagements
        case console
        case diagnostics

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "Overview"
            case .new: return "New Engagement"
            case .engagements: return "Engagements"
            case .console: return "Console"
            case .diagnostics: return "Diagnostics"
            }
        }

        var detail: String {
            switch self {
            case .overview: return "The run, approvals and services"
            case .new: return "Target, scope and limits"
            case .engagements: return "Saved workspaces and scope"
            case .console: return "Decepticon's own CLI"
            case .diagnostics: return "Version, data and checks"
            }
        }

        var symbol: String {
            switch self {
            case .overview: return "shield.lefthalf.filled"
            case .new: return "plus.circle"
            case .engagements: return "scope"
            case .console: return "apple.terminal"
            case .diagnostics: return "stethoscope"
            }
        }
    }

    enum State: Equatable {
        case unknown
        /// No launcher on this Mac.
        case notInstalled
        /// A launcher that isn't the pinned release's. It is never run.
        case otherLauncher
        /// The pinned launcher, and no `.env` yet: Decepticon hasn't been set up.
        case needsSetup
        case installed
        case running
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

    /// The run Tellurion started and is watching: for its approvals and its time limit.
    struct Run: Codable, Equatable {
        let name: String
        let thread: String
        let started: Date
        let deadline: Date
    }

    /// A saved engagement the user asked to open, shown with its scope before anything runs.
    struct Opening: Identifiable, Equatable {
        let name: String
        let continuing: Bool
        /// Nil: it has no readable scope file, and can't be opened from Tellurion.
        let scope: DecepticonScope?
        /// What `.env` lacks for it (a cap, approval), as the sheet says it. Tellurion sets
        /// these before it opens.
        var lacking: [String] = []
        var id: String { name }
    }

    static let shared = DecepticonWorkspace()

    nonisolated static let repository = "https://github.com/BitterSecurity/Decepticon"
    nonisolated static var home: URL { DecepticonEnvironment.home }

    @Published var page: Page = .overview
    @Published var form = DecepticonLaunch()
    @Published var opening: Opening?
    @Published private(set) var state: State = .unknown
    @Published private(set) var console: Ghostty.SurfaceView?
    @Published private(set) var engagements: [Engagement] = []
    @Published private(set) var services: [Service] = []
    @Published private(set) var doctorSummary: String?
    @Published private(set) var checking = false
    @Published private(set) var stopping = false
    @Published private(set) var installing = false
    /// What a launch is doing now. Nil when none is under way.
    @Published private(set) var launchStep: String?
    @Published private(set) var run: Run?
    @Published private(set) var approvals: [DecepticonApprovals.Request] = [] {
        didSet { DecepticonNeeds.shared.set(approvals.count) }
    }
    @Published private(set) var alert: String?

    private var pollTimer: Timer?
    private var watchTimer: Timer?
    private var pollInFlight = false
    private var misses = 0
    private var notified = Set<String>()
    private var cancelling = false
    /// After a cancel that failed: how long until the next try, and when that is.
    private var cancelWait = DecepticonWorkspace.watchEvery
    private var cancelNotBefore: Date?
    private var limitTold = false
    private var stopWaiters: [(Bool) -> Void] = []

    /// Everything that runs the launcher or reads Decepticon's files, off the main thread.
    /// Not one after another: Stop must not wait behind a launch that takes minutes.
    private nonisolated static let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.decepticon", qos: .utility,
                                                         attributes: .concurrent)

    /// How often services are asked about while the window is open, and approvals looked for
    /// while a run is being watched. The second reads two small files and runs nothing.
    nonisolated static let pollEvery: TimeInterval = 30
    nonisolated static let watchEvery: TimeInterval = 10
    /// The longest wait between two tries to stop a run whose time is up.
    nonisolated static let longestCancelWait: TimeInterval = 600

    #if TELLURION_TEST_HOOKS
    /// Tests stand in for the launcher, the download, the run's start, the console and the
    /// notification, so nothing of Decepticon's runs and nothing is fetched.
    nonisolated(unsafe) static var runnerOverride: (@Sendable ([String]) -> ProcessRunner.Output?)?
    nonisolated(unsafe) static var sessionOverride: (@Sendable (DecepticonLaunch) -> Result<String, DecepticonSession.Failure>)?
    nonisolated(unsafe) static var downloadOverride: (@Sendable (URL) -> Result<URL, HookInstaller.Failure>)?
    static var consoleOverride: ((String?) -> Void)?
    static var notifyOverride: ((String, String) -> Void)?
    #endif

    private init() {}

    var polling: Bool { pollTimer != nil }
    var watching: Bool { watchTimer != nil }

    // MARK: The window

    /// The window opened. The first look, and the regular ones after it, start here.
    func attach() {
        Self.queue.async { DecepticonEnvironment.removeOldCopy() }
        loadRun()
        poll()
        loadEngagements()
        startPolling()
    }

    /// The window closed. Decepticon keeps running, as it is meant to; only the looks stop.
    /// A run is still watched for approvals and its time limit.
    func detach() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// At launch, with the feature on. It starts nothing and runs nothing: it deletes the old
    /// copy of the configuration if there is one, and takes up watching a run that was left
    /// under way, which only reads that run's approval files.
    func resumeAtLaunch() {
        guard TellurionSettings.isOn(.decepticon) else { return }
        Self.queue.async { DecepticonEnvironment.removeOldCopy() }
        loadRun()
    }

    func turnedOff() {
        detach()
        watchTimer?.invalidate()
        watchTimer = nil
        console = nil
        opening = nil
        approvals = []
        alert = nil
    }

    func trigger(page pageValue: Page) {
        page = pageValue
        if pageValue == .engagements { loadEngagements() }
    }

    func dismissAlert() { alert = nil }

    func revealHome() {
        let home = Self.home
        NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: home.path) ? home : home.deletingLastPathComponent()])
    }

    func revealLauncher() {
        NSWorkspace.shared.activateFileViewerSelecting([DecepticonPin.launcher])
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: Self.pollEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    // MARK: Running the launcher

    /// Runs the pinned launcher with an argument list and waits. Nil when the launcher on this
    /// Mac isn't the pinned one: then nothing is run. The pin is checked on every call.
    /// Every call carries `--no-update`, a flag of the launcher's root command: no call may
    /// replace the launcher or the stack with a newer one.
    nonisolated static func launcher(_ given: [String], timeout: TimeInterval) -> ProcessRunner.Output? {
        let arguments = withoutUpdate(given)
        #if TELLURION_TEST_HOOKS
        if let runnerOverride { return runnerOverride(arguments) }
        #endif
        // A look may rely on the hash read at the last look while the file is unchanged;
        // anything else reads the file again.
        let onlyLooks = ["status", "engagements"].contains(given.first ?? "")
        guard let binary = DecepticonPin.verified(fresh: !onlyLooks) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = DecepticonEnvironment.process()
        return ProcessRunner.run(process, timeout: timeout, maxOutput: 1 << 20)
    }

    nonisolated static func withoutUpdate(_ arguments: [String]) -> [String] {
        arguments.contains("--no-update") ? arguments : arguments + ["--no-update"]
    }

    /// What a failed run said, plain and short enough to show.
    nonisolated static func complaint(_ output: ProcessRunner.Output?, otherwise: String) -> String {
        guard let output else { return DecepticonPin.notPinnedText }
        if output.timedOut { return otherwise + " It took too long and was stopped." }
        let said = DecepticonText.plain(String((output.errorText + " " + output.text).suffix(600)), limit: 300)
        return said.isEmpty ? otherwise : otherwise + " " + said
    }

    // MARK: Status

    /// What one look found.
    struct Look {
        var standing: DecepticonPin.Standing
        var setUp: Bool
        /// `status --json`'s answer; nil when it wasn't asked or didn't answer.
        var services: [Service]?
    }

    /// What the page shows after a look. An answer replaces what was shown; a look that got no
    /// answer changes nothing until the second in a row, so one slow answer doesn't make the
    /// page say "stopped" and "running" by turns.
    nonisolated static func after(_ look: Look, state: State, services: [Service], misses: Int)
        -> (state: State, services: [Service], misses: Int) {
        switch look.standing {
        case .missing: return (.notInstalled, [], 0)
        case .other: return (.otherLauncher, [], 0)
        case .pinned: break
        }
        guard look.setUp else { return (.needsSetup, [], 0) }
        if let answered = look.services {
            return (answered.contains(where: \.running) ? .running : .installed, answered, 0)
        }
        if misses + 1 < 2, state == .installed || state == .running { return (state, services, misses + 1) }
        return (.installed, [], misses + 1)
    }

    /// One look: the launcher's standing, whether Decepticon is set up, and, when both hold,
    /// one `status --json`. Nothing else is run on a timer.
    func poll() {
        guard !pollInFlight else { return }
        pollInFlight = true
        Self.queue.async { [weak self] in
            let look = Self.look()
            DispatchQueue.main.async {
                guard let self else { return }
                self.pollInFlight = false
                self.apply(look)
            }
        }
    }

    nonisolated static func look() -> Look {
        var look = Look(standing: DecepticonPin.standing(), setUp: DecepticonEnvironment.isSetUp(), services: nil)
        #if TELLURION_TEST_HOOKS
        if runnerOverride != nil { look.standing = .pinned }
        #endif
        guard look.standing == .pinned, look.setUp,
              let status = launcher(["status", "--json"], timeout: 20), status.ok else { return look }
        look.services = parseServices(status.text)
        return look
    }

    static let unanswered = "Decepticon's services don't answer. Is Docker running?"

    func apply(_ look: Look) {
        let next = Self.after(look, state: state, services: services, misses: misses)
        if state != next.state { state = next.state }
        if services != next.services { services = next.services }
        misses = next.misses
        // Services that answered and aren't running: a run can't be under way. One that was
        // just started is left alone, since this look may have been taken before it.
        if let answered = look.services, !answered.contains(where: \.running), let run, launchStep == nil, !cancelling,
           Date().timeIntervalSince(run.started) > 60 {
            setRun(nil)
        }
        if misses >= 2, state == .installed {
            if alert == nil { alert = Self.unanswered }
        } else if alert == Self.unanswered {
            alert = nil
        }
    }

    /// The saved engagements: asked for when the window opens, when their page is shown and
    /// after something changed them, not on a timer.
    func loadEngagements() {
        Self.queue.async { [weak self] in
            guard let output = Self.launcher(["engagements"], timeout: 20), output.ok else { return }
            let found = Self.parseEngagements(output.text)
            DispatchQueue.main.async {
                guard let self, self.engagements != found else { return }
                self.engagements = found
            }
        }
    }

    /// Decepticon's own diagnostics, only when asked for: they take a while.
    func runDoctor() {
        guard !checking else { return }
        checking = true
        Self.queue.async { [weak self] in
            let output = Self.launcher(["doctor", "--json"], timeout: 60)
            DispatchQueue.main.async {
                guard let self else { return }
                self.checking = false
                // It exits nonzero when a required check fails, and still says which.
                self.doctorSummary = output.map { Self.summary(of: $0.text) } ?? DecepticonPin.notPinnedText
            }
        }
    }

    // MARK: Install

    /// Downloads the pinned release's launcher and puts it in place if its checksum is the
    /// one built into Tellurion. Called from the Install and Replace buttons only. No shell
    /// and no install script is involved, and "latest" is never asked for.
    func install() {
        guard !installing, let url = DecepticonPin.url() else { return }
        installing = true
        alert = nil
        Self.queue.async { [weak self] in
            let result = Self.download(url).flatMap { file -> Result<Void, HookInstaller.Failure> in
                do {
                    try DecepticonPin.place(file)
                    return .success(())
                } catch {
                    return .failure(HookInstaller.Failure(message: error.localizedDescription))
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.installing = false
                if case .failure(let failure) = result { self.alert = failure.message }
                self.poll()
            }
        }
    }

    /// Fetches `url` to a temporary file. Blocks: off the main thread.
    private nonisolated static func download(_ url: URL) -> Result<URL, HookInstaller.Failure> {
        #if TELLURION_TEST_HOOKS
        if let downloadOverride { return downloadOverride(url) }
        #endif
        let done = DispatchSemaphore(value: 0)
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("decepticon-\(UUID().uuidString)")
        let outcome = OSAllocatedUnfairLock<Result<URL, HookInstaller.Failure>>(
            initialState: .failure(HookInstaller.Failure(message: "The download didn't finish.")))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 600
        let task = URLSession(configuration: configuration).downloadTask(with: url) { file, response, error in
            defer { done.signal() }
            guard let file, (response as? HTTPURLResponse)?.statusCode == 200,
                  (try? FileManager.default.moveItem(at: file, to: kept)) != nil else {
                let why = error?.localizedDescription ?? "GitHub didn't have the file."
                outcome.withLock { $0 = .failure(HookInstaller.Failure(message: "Couldn't download Decepticon \(DecepticonPin.version). \(why)")) }
                return
            }
            outcome.withLock { $0 = .success(kept) }
        }
        task.resume()
        done.wait()
        return outcome.withLock { $0 }
    }

    // MARK: A new engagement

    nonisolated static let servicesRunning = "Decepticon's services are running, perhaps for another engagement. They have to be stopped to start this one."

    /// Services that run and no run of Tellurion's: something else may be using them, and a
    /// launch stops them only when the user said so.
    var servicesInUse: Bool { state == .running && run == nil }

    /// What stands in the way of launching the form as it is, the state of things included.
    func launchProblems(stoppingServices: Bool = false) -> [String] {
        var result: [String] = []
        if servicesInUse, !stoppingServices { result.append(Self.servicesRunning) }
        switch state {
        case .notInstalled: result.append("Install Decepticon \(DecepticonPin.version) first.")
        case .otherLauncher: result.append(DecepticonPin.notPinnedText)
        case .needsSetup: result.append("Set Decepticon up first: it has no model yet.")
        case .unknown, .installed, .running: break
        }
        if let run { result.append("Stop the run of “\(run.name)” first: one run at a time.") }
        let name = form.cleanName
        if DecepticonLaunch.isName(name), DecepticonScope.exists(name: name) {
            result.append("An engagement named “\(name)” already has a scope. A new scope is a new engagement: choose another name.")
        }
        return result + form.launchProblems
    }

    /// Starts the engagement the form describes. The check is here and not only on the
    /// button: nothing starts while anything stands in the way, whoever calls. The
    /// authorization is for this one launch and is cleared as it begins.
    func launch(stoppingServices: Bool = false) {
        guard launchStep == nil else { return }
        let problems = launchProblems(stoppingServices: stoppingServices)
        guard problems.isEmpty else {
            alert = problems.first
            return
        }
        let form = self.form
        self.form = form.afterLaunch()
        alert = nil
        launchStep = "Writing the limits…"
        Self.queue.async { [weak self] in
            let result = Self.bringUp(form, stoppingServices: stoppingServices) { step in
                DispatchQueue.main.async { self?.launchStep = step }
            }
            DispatchQueue.main.async { self?.finishLaunch(form, result) }
        }
    }

    /// The launch, in order: the launcher's pin, the services' state, Tellurion's keys in
    /// `.env`, the engagement's folder, services stopped if they run and the user said so (so
    /// the containers read the new limits), `serve` for this engagement, then the run itself
    /// with the form's targets. Nothing is written or made before the launcher is known to be
    /// the pinned one and the services are known to be free. Blocks; off the main thread.
    nonisolated static func bringUp(_ form: DecepticonLaunch, home: URL = DecepticonEnvironment.home,
                                    stoppingServices: Bool = false,
                                    step: (String) -> Void = { _ in }) -> Result<String, DecepticonSession.Failure> {
        // Asked again here: this is what a caller that skipped `launch()` would reach.
        guard form.launchProblems.isEmpty else {
            return .failure(.init(message: form.launchProblems.first ?? DecepticonLaunch.authorizationProblem))
        }
        let name = form.cleanName
        guard !DecepticonScope.exists(name: name, home: home) else {
            return .failure(.init(message: "An engagement named “\(name)” already has a scope."))
        }
        guard verifiedForConsole() != nil, let status = launcher(["status", "--json"], timeout: 20) else {
            return .failure(.init(message: DecepticonPin.notPinnedText))
        }
        let running = status.ok && parseServices(status.text).contains(where: \.running)
        guard !running || stoppingServices else { return .failure(.init(message: servicesRunning)) }
        do {
            try DecepticonEnvironment.write(form.environmentValues, home: home)
            try FileManager.default.createDirectory(at: home.appendingPathComponent("workspace/\(name)", isDirectory: true),
                                                    withIntermediateDirectories: true)
        } catch {
            return .failure(.init(message: error.localizedDescription))
        }
        if running {
            step("Stopping the services, so they start with the new limits…")
            let stop = launcher(["stop"], timeout: 300)
            guard stop?.ok == true else {
                return .failure(.init(message: complaint(stop, otherwise: "Decepticon's services couldn't be stopped.")))
            }
        }
        step("Starting Decepticon's services. The first time, this downloads several gigabytes…")
        let serve = launcher(["serve", "--engagement", name], timeout: 3600)
        guard serve?.ok == true else {
            return .failure(.init(message: complaint(serve, otherwise: "Decepticon's services didn't start.")))
        }
        step("Starting the run…")
        #if TELLURION_TEST_HOOKS
        if let sessionOverride { return sessionOverride(form) }
        #endif
        return DecepticonSession.start(name: name, targets: form.targets, exclusions: form.exclusions, goal: form.cleanGoal)
    }

    private func finishLaunch(_ form: DecepticonLaunch, _ result: Result<String, DecepticonSession.Failure>) {
        launchStep = nil
        poll()
        loadEngagements()
        switch result {
        case .failure(let failure):
            alert = failure.message
        case .success(let thread):
            let now = Date()
            setRun(Run(name: form.cleanName, thread: thread, started: now,
                       deadline: now.addingTimeInterval(TimeInterval(form.hours) * 3600)))
            showConsole(attaching: form.cleanName, continuing: false)
        }
    }

    // MARK: Saved engagements

    /// Open or Continue on a saved engagement: shows its scope, and what `.env` lacks for
    /// it, and asks again. Nothing runs.
    func ask(toOpen engagement: Engagement, continuing: Bool) {
        opening = Opening(name: engagement.name, continuing: continuing, scope: DecepticonScope.read(name: engagement.name),
                          lacking: DecepticonEnvironment.limits().lacking)
    }

    /// What stands in the way of opening a saved engagement, the authorization last, as for
    /// a new one.
    func openProblems(_ opening: Opening, authorized: Bool) -> [String] {
        var result: [String] = []
        switch state {
        case .notInstalled: result.append("Install Decepticon \(DecepticonPin.version) first.")
        case .otherLauncher: result.append(DecepticonPin.notPinnedText)
        case .needsSetup: result.append("Set Decepticon up first: it has no model yet.")
        case .unknown: result.append("Decepticon isn't ready.")
        case .installed, .running: break
        }
        if launchStep != nil { result.append("Wait for what is starting now.") }
        if let run, run.name != opening.name { result.append("Stop the run of “\(run.name)” first: one run at a time.") }
        if !DecepticonLaunch.isName(opening.name) || DecepticonScope.read(name: opening.name) == nil {
            result.append("“\(opening.name)” has no scope file Tellurion can read, so it can't be opened from here. Make a new engagement.")
        }
        if !authorized { result.append(DecepticonLaunch.authorizationProblem) }
        return result
    }

    /// The user's answer to that question. Nothing is opened while anything stands in the
    /// way, whoever calls. Before the console attaches, `.env` is read: an engagement never
    /// opens without a cap or with approval off, whatever was left there.
    func open(_ opening: Opening, authorized: Bool) {
        self.opening = nil
        let problems = openProblems(opening, authorized: authorized)
        guard problems.isEmpty else {
            alert = problems.first
            return
        }
        let name = opening.name, continuing = opening.continuing
        alert = nil
        launchStep = "Checking its limits…"
        Self.queue.async { [weak self] in
            let result = Self.prepare(name: name) { step in
                DispatchQueue.main.async { self?.launchStep = step }
            }
            DispatchQueue.main.async { self?.finishOpen(name: name, continuing: continuing, result) }
        }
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

    /// The engagement is watched from here on like one Tellurion started: its approval
    /// requests show, and its run is stopped after the default time limit.
    private func finishOpen(name: String, continuing: Bool, _ result: Result<Bool, DecepticonSession.Failure>) {
        launchStep = nil
        poll()
        switch result {
        case .failure(let failure):
            alert = failure.message
        case .success:
            if run?.name != name {
                let now = Date()
                setRun(Run(name: name, thread: "", started: now,
                           deadline: now.addingTimeInterval(TimeInterval(DecepticonLaunch.defaultHours) * 3600)))
            }
            showConsole(attaching: name, continuing: continuing)
        }
    }

    // MARK: The console

    /// The command the console runs for an engagement, with the app's tokens taken out of its
    /// environment. Nil when the launcher isn't the pinned one or the name isn't a name.
    nonisolated static func attachCommand(name: String, continuing: Bool) -> String? {
        guard DecepticonLaunch.isName(name), let binary = verifiedForConsole() else { return nil }
        let line = "clear; \(DecepticonEnvironment.consolePrefix()) \(AgentTools.shellQuote(binary)) attach "
            + "\(AgentTools.shellQuote(name))\(continuing ? " --continue" : "") --no-update"
        return AgentTools.typedLine(line + "\n")
    }

    private nonisolated static func verifiedForConsole() -> String? {
        #if TELLURION_TEST_HOOKS
        if runnerOverride != nil { return DecepticonPin.launcher.path }
        #endif
        return DecepticonPin.verified(fresh: true)
    }

    /// Opens Decepticon's CLI on an engagement in a terminal of its own. Each one is a new
    /// terminal: nothing is ever typed into one where the CLI is already running, where it
    /// would reach the agent as a prompt.
    private func showConsole(attaching name: String, continuing: Bool) {
        guard let command = Self.attachCommand(name: name, continuing: continuing) else {
            alert = DecepticonPin.notPinnedText
            return
        }
        makeConsole(command)
    }

    /// The Console button: the terminal there is, or a plain shell in Decepticon's folder.
    func openConsole() {
        if console == nil { makeConsole(nil) }
        page = .console
    }

    private func makeConsole(_ command: String?) {
        page = .console
        #if TELLURION_TEST_HOOKS
        if let consoleOverride = Self.consoleOverride { return consoleOverride(command) }
        #endif
        guard let app = (NSApp.delegate as? AppDelegate)?.ghostty.app else { return }
        var config = Ghostty.SurfaceConfiguration()
        let home = Self.home
        config.workingDirectory = FileManager.default.fileExists(atPath: home.path) ? home.path : HookInstaller.home
        config.environmentVariables = DecepticonEnvironment.console()
        config.initialInput = command
        let surface = Ghostty.SurfaceView(app, baseConfig: config)
        VerticalTabsAgents.shared.setStaticAgent(.decepticon, task: "Red team console", on: surface)
        console = surface
    }

    // MARK: Approvals and the run

    private static var runFile: URL { AgentTools.root.appendingPathComponent("decepticon-run.json") }

    private func loadRun() {
        if run == nil, let data = try? Data(contentsOf: Self.runFile),
           let saved = try? JSONDecoder().decode(Run.self, from: data), DecepticonLaunch.isName(saved.name) {
            run = saved
        }
        if run != nil { startWatching() }
    }

    func setRun(_ next: Run?) {
        run = next
        if let next, let data = try? JSONEncoder().encode(next) {
            try? data.write(to: Self.runFile, options: .atomic)
            startWatching()
        } else {
            try? FileManager.default.removeItem(at: Self.runFile)
            watchTimer?.invalidate()
            watchTimer = nil
            approvals = []
            notified = []
            cancelWait = Self.watchEvery
            cancelNotBefore = nil
            limitTold = false
        }
    }

    private func startWatching() {
        watch()
        guard watchTimer == nil else { return }
        let timer = Timer(timeInterval: Self.watchEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watch() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    /// Reads the run's open approval requests, and ends the run when its time is up.
    func watch(now: Date = Date()) {
        guard let run, TellurionSettings.isOn(.decepticon) else { return }
        // Its time is up: stop it. After a try that failed, the next waits, longer each time.
        if now >= run.deadline, cancelNotBefore.map({ now >= $0 }) ?? true {
            cancelRun(because: "The time limit of “\(run.name)” is up. Its run was stopped.", now: now)
            return
        }
        Self.queue.async { [weak self] in
            let open = DecepticonApprovals.open(name: run.name, now: now)
            DispatchQueue.main.async { self?.show(open) }
        }
    }

    func show(_ open: [DecepticonApprovals.Request]) {
        guard run != nil else { return }
        if approvals != open { approvals = open }
        let fresh = open.filter { notified.insert($0.id).inserted }
        if let first = fresh.first {
            Self.notify("Decepticon asks before an action",
                        "\(first.agent.isEmpty ? "An agent" : first.agent) wants to use \(first.tool). Allow or deny it in Tellurion.")
        }
    }

    private static func notify(_ title: String, _ body: String) {
        #if TELLURION_TEST_HOOKS
        if let notifyOverride { return notifyOverride(title, body) }
        #endif
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "tellurion-decepticon-approval", content: content, trigger: nil))
    }

    /// Allow or Deny, from the buttons beside a request and from nowhere else.
    func decide(_ request: DecepticonApprovals.Request, allow: Bool) {
        guard let run else { return }
        if !DecepticonApprovals.decide(id: request.id, allow: allow, name: run.name) {
            alert = "That request is no longer waiting for an answer."
        }
        approvals.removeAll { $0.id == request.id }
    }

    /// Stop Run: `cancel` for the engagement. The services stay up.
    func stopRun() {
        cancelRun(because: nil)
    }

    #if TELLURION_TEST_HOOKS
    var nextCancel: Date? { cancelNotBefore }
    #endif

    /// What to do after a cancel that failed, from what `status` then said (nil: no answer).
    /// With no service running there is no run left to stop, and it is cleared. Otherwise the
    /// next try waits twice as long, up to ten minutes.
    nonisolated static func afterFailedCancel(services: [Service]?, wait: TimeInterval) -> (clear: Bool, wait: TimeInterval) {
        if let services, !services.contains(where: \.running) { return (true, watchEvery) }
        return (false, min(max(wait, watchEvery) * 2, longestCancelWait))
    }

    /// `note` is set when the time limit asks, nil when the user pressed Stop Run.
    private func cancelRun(because note: String?, now: Date = Date()) {
        guard let name = run?.name, !cancelling else { return }
        cancelling = true
        Self.queue.async { [weak self] in
            let output = Self.launcher(["cancel", name], timeout: 60)
            var services: [Service]?
            if output?.ok != true, let status = Self.launcher(["status", "--json"], timeout: 20), status.ok {
                services = Self.parseServices(status.text)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.cancelling = false
                if output?.ok == true {
                    self.setRun(nil)
                    if let note { self.alert = note }
                    return
                }
                let next = Self.afterFailedCancel(services: services, wait: self.cancelWait)
                if next.clear {
                    self.setRun(nil)
                    self.alert = "The run of “\(name)” has ended: Decepticon's services aren't running."
                    return
                }
                self.cancelWait = next.wait
                self.cancelNotBefore = now.addingTimeInterval(next.wait)
                // Said once for a time limit, however often it is tried; every time for a click.
                if note == nil || !self.limitTold {
                    self.alert = Self.complaint(output, otherwise: "The run of “\(name)” couldn't be stopped.")
                }
                if note != nil { self.limitTold = true }
            }
        }
    }

    /// Stops Decepticon's services with `decepticon stop`, run as a process of its own. It is
    /// never typed into the console and waits for nothing there, so it works while a launch
    /// or the CLI is in progress.
    func stopServices(then done: ((Bool) -> Void)? = nil) {
        // A second press while one stop is under way starts nothing more, and hears how the
        // first one ended.
        if let done { stopWaiters.append(done) }
        guard !stopping else { return }
        stopping = true
        let name = run?.name
        Self.queue.async { [weak self] in
            // A run under way is cancelled first, so it doesn't pick up where it was.
            if let name { _ = Self.launcher(["cancel", name], timeout: 60) }
            let output = Self.launcher(["stop"], timeout: 300)
            DispatchQueue.main.async {
                guard let self else { return }
                self.stopping = false
                if output?.ok == true {
                    self.setRun(nil)
                } else {
                    self.alert = Self.complaint(output, otherwise: "Decepticon's services couldn't be stopped.")
                }
                self.poll()
                let waiters = self.stopWaiters
                self.stopWaiters = []
                for waiter in waiters { waiter(output?.ok == true) }
            }
        }
    }

    /// Decepticon's logs, in a tab of their own, on a click.
    func showLogs() {
        guard let binary = DecepticonPin.verified(fresh: true) else {
            alert = DecepticonPin.notPinnedText
            return
        }
        SetupChecks.openTab(running: "\(DecepticonEnvironment.consolePrefix()) \(AgentTools.shellQuote(binary)) logs --no-update")
    }

    // MARK: Reading what the launcher prints

    nonisolated static func parseServices(_ output: String) -> [Service] {
        guard let data = output.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.prefix(64).compactMap { row in
            let name = row["Service"] as? String ?? row["Name"] as? String ?? row["service"] as? String
            guard let name, !name.isEmpty else { return nil }
            let state = row["State"] as? String ?? row["Status"] as? String ?? "unknown"
            let health = row["Health"] as? String ?? row["Status"] as? String ?? ""
            return Service(name: DecepticonText.plain(name, limit: 60), state: DecepticonText.plain(state, limit: 40),
                           health: DecepticonText.plain(health, limit: 60))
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
        output.split(separator: "\n").prefix(500).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("No engagements") else { return nil }
            for (state, ready) in [(" red approved", true), (" not approved", false)] where line.hasSuffix(state) {
                let name = String(line.dropLast(state.count)).trimmingCharacters(in: .whitespaces)
                guard DecepticonLaunch.isName(name) else { return nil }
                return Engagement(name: name, ready: ready)
            }
            // A name alone, as an older launcher might print it. Anything that isn't a name
            // isn't shown: better no row than one that can't be opened.
            return DecepticonLaunch.isName(line) ? Engagement(name: line, ready: false) : nil
        }
    }

    private nonisolated static func summary(of doctor: String) -> String {
        if doctorProblem(doctor) {
            return "Decepticon's diagnostics found a problem. Run `decepticon doctor` in the console to see which."
        }
        if let data = doctor.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["ok"] as? Bool == true {
            return "Decepticon's diagnostics pass."
        }
        let text = DecepticonText.plain(doctor, limit: 400)
        return text.isEmpty ? "Decepticon's diagnostics gave no answer." : text
    }
}

extension DecepticonScope {
    /// Whether the engagement already has the file its scope is enforced from.
    static func exists(name: String, home: URL = DecepticonEnvironment.home) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent("workspace/\(name)/plan/roe.json").path)
    }
}
/// How many of Decepticon's requests wait for the user, and nothing else. The sidebar is in
/// every window and watches this, not the workspace, so nothing else that changes there makes
/// it draw again.
@MainActor
final class DecepticonNeeds: ObservableObject {
    static let shared = DecepticonNeeds()
    @Published private(set) var count = 0

    func set(_ next: Int) {
        if count != next { count = next }
    }
}
#endif
