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
    /// Under Needs you: the requests that are refused when nobody answers. One that runs
    /// anyway after its wait (release 2.2.2 asks so about every shell command) is listed in
    /// the window with its buttons and doesn't call for the user.
    @Published private(set) var approvals: [DecepticonApprovals.Request] = [] {
        didSet { if !still { DecepticonNeeds.shared.set(approvals.filter { $0.silence != .runs }.count) } }
    }
    /// What a look said about Docker.
    @Published private(set) var docker: DecepticonDocker.Standing = .unknown
    @Published private(set) var alert: String?
    /// What of the release's files is missing or isn't the release's; nil when none is.
    @Published private(set) var stackProblem: String?

    private var pollTimer: Timer?
    private var watchTimer: Timer?
    private var pollInFlight = false
    private var misses = 0
    /// The alert the last looks put up, so that only that one is taken down again.
    private var statusAlert: String?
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
    /// What the time is, for a launch.
    nonisolated(unsafe) static var clockOverride: (@Sendable () -> Date)?
    nonisolated(unsafe) static var downloadOverride: (@Sendable (URL) -> Result<URL, HookInstaller.Failure>)?
    static var consoleOverride: ((String?) -> Void)?
    static var notifyOverride: ((String, String) -> Void)?

    /// What a component picture shows. Whatever isn't given is as it is before the first look.
    struct Picture {
        var state: State
        var page: Page = .overview
        var services: [Service] = []
        var run: Run?
        var approvals: [DecepticonApprovals.Request] = []
        var engagements: [Engagement] = []
        var docker: DecepticonDocker.Standing = .unknown
        var form = DecepticonLaunch()
        var stackProblem: String?
        var doctorSummary: String?
        var alert: String?
    }

    /// A model of its own that holds a picture and nothing else. It is never the app's: it
    /// looks for nothing, runs nothing, and the count under Needs you stays as it was.
    init(picture: Picture) {
        still = true
        state = picture.state
        page = picture.page
        services = picture.services
        run = picture.run
        approvals = picture.approvals
        engagements = picture.engagements
        docker = picture.docker
        form = picture.form
        stackProblem = picture.stackProblem
        doctorSummary = picture.doctorSummary
        alert = picture.alert
    }
    #endif

    /// True only for a component picture's model, which a window never starts looking.
    private let still: Bool

    private init() { still = false }

    #if TELLURION_TEST_HOOKS
    /// For tests, which share this one model: waits until nothing an earlier test began is
    /// still at work, here or on its way back to the main thread, then forgets what the
    /// looks so far found. Without it, a look begun in one test asks the next test's stand-in
    /// launcher, and the state one test reached is where the next begins.
    func startOver() async {
        // Work that ends may begin more (a launch that ends takes a look): a few rounds.
        for _ in 0..<3 {
            Self.queue.sync(flags: .barrier) {}
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
        state = .unknown
        services = []
        engagements = []
        misses = 0
        statusAlert = nil
        docker = .unknown
        stackProblem = nil
        doctorSummary = nil
    }
    #endif

    var polling: Bool { pollTimer != nil }
    var watching: Bool { watchTimer != nil }

    // MARK: The window

    /// The window opened. The first look, and the regular ones after it, start here.
    func attach() {
        guard !still else { return }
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

    /// Shows a page, or the overview when that page has nothing to offer yet: there is no
    /// form to fill in and no console to open before Decepticon is installed.
    func trigger(page pageValue: Page) {
        let shown = pageValue.offered(in: state) ? pageValue : .overview
        page = shown
        if shown == .engagements { loadEngagements() }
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
        // Nothing brings containers up from files that aren't the release's.
        if given.first == "serve", DecepticonStack.problem(fresh: true) != nil { return nil }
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
        /// What `DecepticonStack.problem` said.
        var stackProblem: String?
        var docker: DecepticonDocker.Standing = .unknown
        /// What the launcher said when `status` failed; nil when it answered or wasn't asked.
        var said: String?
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
        guard look.stackProblem == nil else { return (.needsFiles, [], 0) }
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
        if runnerOverride != nil {
            look.standing = .pinned
        } else {
            look.docker = DecepticonDocker.standing()
        }
        #else
        look.docker = DecepticonDocker.standing()
        #endif
        look.stackProblem = look.standing == .pinned ? DecepticonStack.problem() : nil
        guard look.standing == .pinned, look.stackProblem == nil, look.setUp,
              let status = launcher(["status", "--json"], timeout: 20) else { return look }
        guard status.ok else {
            look.said = statusProblem(status)
            return look
        }
        look.services = parseServices(status.text)
        return look
    }

    nonisolated static let unanswered = "Decepticon's services don't answer. Is Docker running?"
    nonisolated static let statusFailed = "Decepticon couldn't say how its services are."

    /// A failed `status`, in the launcher's own words where it had any.
    nonisolated static func statusProblem(_ output: ProcessRunner.Output) -> String {
        complaint(output, otherwise: statusFailed)
    }

    /// What to say when looks go unanswered; nil when there is nothing to say. Not on the
    /// first miss, and not when the Docker line on the page already gives the reason. The
    /// launcher's own words come before the guess about Docker.
    nonisolated static func unansweredText(misses: Int, state: State, docker: DecepticonDocker.Standing, said: String?) -> String? {
        guard misses >= 2, state == .installed, DecepticonDocker.text(docker) == nil else { return nil }
        return said ?? unanswered
    }

    func apply(_ look: Look) {
        let next = Self.after(look, state: state, services: services, misses: misses)
        if state != next.state { state = next.state }
        if stackProblem != look.stackProblem { stackProblem = look.stackProblem }
        if docker != look.docker { docker = look.docker }
        // A page that was shown and has nothing to offer in this state gives way.
        if !page.offered(in: next.state), next.state != .unknown { page = .overview }
        if services != next.services { services = next.services }
        misses = next.misses
        // Services that answered and aren't running: a run can't be under way. One that was
        // just started is left alone, since this look may have been taken before it.
        if let answered = look.services, !answered.contains(where: \.running), let run, launchStep == nil, !cancelling,
           Date().timeIntervalSince(run.started) > 60 {
            setRun(nil)
        }
        // Said by the Docker line on the page when Docker is known to be the reason.
        if let text = Self.unansweredText(misses: misses, state: state, docker: docker, said: look.said) {
            if alert == nil || alert == statusAlert { alert = text }
            statusAlert = text
        } else {
            if let shown = statusAlert, alert == shown { alert = nil }
            statusAlert = nil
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
                self.doctorSummary = output.map { Self.summary(of: $0.text, running: self.state == .running) } ?? DecepticonPin.notPinnedText
            }
        }
    }

    // MARK: Install

    /// Downloads the pinned release's launcher and its two configuration files, puts each in
    /// place if its checksum is the one built into Tellurion, and writes the version marker.
    /// Called from the Install, Replace and Finish Installing buttons only. No shell and no
    /// install script is involved, and "latest" is never asked for.
    func install() {
        guard !installing else { return }
        installing = true
        alert = nil
        Self.queue.async { [weak self] in
            let result = Self.installAll()
            DispatchQueue.main.async {
                guard let self else { return }
                self.installing = false
                if case .failure(let failure) = result { self.alert = failure.message }
                self.poll()
            }
        }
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
        case .needsFiles: result.append(DecepticonStack.cardTitle + ".")
        case .needsSetup: result.append("Set Decepticon up first: it has no model yet.")
        case .unknown, .installed, .running: break
        }
        if let run { result.append("Stop the run of “\(run.name)” first: one run at a time.") }
        let name = form.cleanName
        if DecepticonLaunch.isName(name), DecepticonScope.exists(name: name) {
            result.append("An engagement named “\(name)” already has a scope. A new scope is a new engagement: choose another name.")
        } else if DecepticonLaunch.isName(name), DecepticonScope.taken(name: name) {
            result.append("Decepticon's workspace already has something named “\(name)”. Choose another name.")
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

    private func finishLaunch(_ form: DecepticonLaunch, _ result: Result<Started, DecepticonSession.Failure>) {
        launchStep = nil
        poll()
        loadEngagements()
        switch result {
        case .failure(let failure):
            alert = failure.message
        case .success(let started):
            // The time limit is the end of the authorized time in the scope file: Tellurion
            // stops the run then, and Decepticon refuses whatever is asked of it after.
            setRun(Run(name: form.cleanName, thread: started.thread, started: Date(), deadline: started.until))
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
        case .needsFiles: result.append(DecepticonStack.cardTitle + ".")
        case .needsSetup: result.append("Set Decepticon up first: it has no model yet.")
        case .unknown: result.append("Decepticon isn't ready.")
        case .installed, .running: break
        }
        if launchStep != nil { result.append("Wait for what is starting now.") }
        if let run, run.name != opening.name { result.append("Stop the run of “\(run.name)” first: one run at a time.") }
        let scope = DecepticonLaunch.isName(opening.name) ? DecepticonScope.read(name: opening.name) : nil
        if let scope {
            // What is opened is what was shown: a scope that changed since the question is asked about again.
            if scope != opening.scope { result.append("The scope of “\(opening.name)” changed since it was shown. Open it again to see it.") }
            if !scope.authorized() { result.append(Self.timeOver(opening.name)) }
        } else {
            result.append("“\(opening.name)” has no scope file Tellurion can read, so it can't be opened from here. Make a new engagement.")
        }
        if !authorized { result.append(DecepticonLaunch.authorizationProblem) }
        return result
    }

    nonisolated static func timeOver(_ name: String) -> String {
        "The authorized time in the scope of “\(name)” is over (or hasn't begun), so Decepticon refuses every action for it. A scope can't be changed: make a new engagement."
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
                // The default time limit, or the end of the scope's own authorized time if that is sooner.
                let limit = now.addingTimeInterval(TimeInterval(DecepticonLaunch.defaultHours) * 3600)
                let until = DecepticonScope.read(name: name)?.until(at: now) ?? limit
                setRun(Run(name: name, thread: "", started: now, deadline: min(limit, until)))
            }
            showConsole(attaching: name, continuing: continuing)
        }
    }

    // MARK: The console

    /// The command the console runs for an engagement, with the app's tokens taken out of its
    /// environment. Nil when the launcher isn't the pinned one, the files beside it aren't the
    /// release's, or the name isn't a name.
    nonisolated static func attachCommand(name: String, continuing: Bool) -> String? {
        guard DecepticonLaunch.isName(name), let binary = verifiedForConsole(),
              DecepticonStack.problem(fresh: true) == nil else { return nil }
        let line = "clear; \(DecepticonEnvironment.consolePrefix()) \(AgentTools.shellQuote(binary)) attach "
            + "\(AgentTools.shellQuote(name))\(continuing ? " --continue" : "") --no-update"
        return AgentTools.typedLine(line + "\n")
    }

    nonisolated static func verifiedForConsole() -> String? {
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
            alert = DecepticonStack.problem(fresh: true) ?? DecepticonPin.notPinnedText
            return
        }
        makeConsole(command)
    }

    /// The Console button: the terminal there is, or a plain shell in Decepticon's folder.
    /// Not before there is a launcher to use in it.
    func openConsole() {
        guard Page.console.offered(in: state) else { return }
        if console == nil { makeConsole(nil) }
        page = .console
    }

    /// Decepticon's own first setup, as a line for a shell: the pinned launcher by its full
    /// path, since nothing puts `~/.local/bin` on the PATH (Tellurion edits no shell file),
    /// with the app's tokens taken out as for `attach`. Nil when the launcher isn't the
    /// pinned one. This is the line the setup card shows and the one its button types.
    nonisolated static func setupCommand() -> String? {
        guard let binary = verifiedForConsole() else { return nil }
        return "\(DecepticonEnvironment.consolePrefix()) \(AgentTools.shellQuote(binary)) onboard --no-update"
    }

    /// The launcher as it can be typed in the console or any shell, for the lines that tell
    /// the user to run something themselves.
    nonisolated static let typedLauncher = "~/.local/bin/decepticon"

    /// Run Setup in Console: a new terminal with Decepticon's own setup in it. The setup asks
    /// its questions there; Tellurion sees none of the answers.
    func runSetup() {
        guard state == .needsSetup else { return }
        guard let line = Self.setupCommand(), let typed = AgentTools.typedLine(line + "\n") else {
            alert = DecepticonPin.notPinnedText
            return
        }
        makeConsole(typed)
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
        // A notification is for a request that is refused unless answered. One that runs after
        // its wait whatever happens would be a notification for every shell command.
        let fresh = open.filter { notified.insert($0.id).inserted }.filter { $0.silence != .runs }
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
}
#endif
