import AppKit
import Testing
@testable import Ghostty

/// What the scheduler starts, counts and saves. Sessions and GitHub's answers are stood in for:
/// a test hands each one over when it likes, and nothing is started or asked.
@MainActor @Suite(.ownThreads) final class ScheduledRunsTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scheduled-\(UUID().uuidString)")
    private var url: URL { folder.appendingPathComponent("tasks.json") }
    private let day = Date(timeIntervalSince1970: 1_798_027_200)
    private var isOn = true
    /// The launches not answered yet, and the looks at GitHub, oldest first.
    private var launches: [(Result<AgentLauncher.Started, AgentLauncher.Refusal>) -> Void] = []
    private var looks: [([ScheduledGitHub.Item]?) -> Void] = []
    private var window: NSWindow?

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The scheduler as a launch of the app would make it from what's on disk.
    private func scheduler() -> ScheduledTasks {
        ScheduledTasks(store: ScheduledStore(url: url), launch: { [weak self] _, _, done in self?.launches.append(done) },
                       ask: { [weak self] _, done in self?.looks.append(done) }, isOn: { [weak self] in self?.isOn ?? false })
    }

    private func task(_ name: String = "Dependencies", _ edit: (inout ScheduledTask) -> Void = { _ in }) -> ScheduledTask {
        var task = ScheduledTask(name: name, folder: "/work/shop", prompt: "Check the dependencies.")
        task.anchor = day
        edit(&task)
        return task
    }

    private func write(_ tasks: [ScheduledTask], runs: [ScheduledRun] = []) {
        var store = ScheduledStore(url: url)
        store.tasks = tasks
        store.runs = runs
        #expect(store.save())
    }

    /// A session in a tab of a window that's never shown. Its program is `cat`.
    private func session() async throws -> AgentLauncher.Started {
        let ghostty = try #require((NSApp.delegate as? AppDelegate)?.ghostty)
        var config = Ghostty.SurfaceConfiguration()
        config.command = "/bin/cat"
        let controller = TerminalController(ghostty, withBaseConfig: config)
        window = try #require(controller.window)
        let surface = try #require(controller.surfaceTree.root?.leftmostLeaf())
        // Its program is there before anything closes it.
        let end = Date().addingTimeInterval(60)
        while surface.surfaceModel?.foregroundPID == nil, Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        return AgentLauncher.Started(surface: surface, folder: "/work/shop", branch: nil)
    }

    private func closeTab() {
        window?.close()
        // AppKit keeps a closed window for a while. The app sees that it's gone at a later look.
        window?.windowController = nil
    }

    /// Runs `task` as often as a day allows. Each run's tab is closed.
    private func runAllDay(_ model: ScheduledTasks, _ task: ScheduledTask) async throws {
        let closed = try await session()
        closeTab()
        for count in 1...ScheduledTask.runsADay {
            model.runNow(task.id, now: day)
            try #require(launches.count == count)
            launches[count - 1](.success(closed))
        }
        model.runNow(task.id, now: day)
        #expect(launches.count == ScheduledTask.runsADay)
    }

    private func item(_ number: Int) -> ScheduledGitHub.Item { .init(id: "issue-\(number)", title: "Issue #\(number)", context: "") }

    // MARK: Limits

    @Test func sessionsStillBeingOpenedCountAsOpen() async throws {
        let tasks = (1...6).map { task("Task \($0)") }
        write(tasks)
        let model = scheduler(), open = try await session()
        defer { closeTab() }
        for task in tasks.prefix(3) { model.runNow(task.id, now: day) }
        launches.forEach { $0(.success(open)) }
        #expect(model.runs.filter { $0.state == .started }.count == 3)
        // Two more in the same tick, whose worktrees take a while: there's room for one.
        model.runNow(tasks[3].id, now: day)
        model.runNow(tasks[4].id, now: day)
        #expect(launches.count == 4)
        #expect(model.runs.first?.state == .notStarted)
        launches[3](.success(open))
        #expect(model.runs.filter { $0.state == .started }.count == ScheduledTasks.openLimit)
        model.runNow(tasks[5].id, now: day)
        #expect(launches.count == 4)
    }

    @Test func answersInAnyOrderKeepTheirPlaces() async throws {
        let tasks = (1...6).map { task("Task \($0)") }
        write(tasks)
        let model = scheduler(), open = try await session()
        defer { closeTab() }
        for task in tasks.prefix(4) { model.runNow(task.id, now: day) }
        #expect(launches.count == 4)
        // The last one asked for is there first, and the one before it couldn't be started.
        launches[3](.success(open))
        launches[2](.failure(AgentLauncher.Refusal(message: "No worktree was made.")))
        // One place is free again, and only one.
        model.runNow(tasks[4].id, now: day)
        model.runNow(tasks[5].id, now: day)
        #expect(launches.count == 5)
        launches[4](.success(open))
        launches[1](.success(open))
        launches[0](.success(open))
        #expect(model.runs.filter { $0.state == .started }.count == ScheduledTasks.openLimit)
    }

    @Test func aDaysLastRunIsStartedOnce() async throws {
        let task = task()
        write([task])
        let model = scheduler(), closed = try await session()
        closeTab()
        for count in 1..<ScheduledTask.runsADay {
            model.runNow(task.id, now: day)
            try #require(launches.count == count)
            launches[count - 1](.success(closed))
        }
        // The day's last one is being opened when it's asked for again.
        model.runNow(task.id, now: day)
        model.runNow(task.id, now: day)
        #expect(launches.count == ScheduledTask.runsADay)
        // It couldn't be, so it wasn't one of the day's.
        launches.last?(.failure(AgentLauncher.Refusal(message: "No worktree was made.")))
        model.runNow(task.id, now: day)
        #expect(launches.count == ScheduledTask.runsADay + 1)
    }

    // MARK: What the limits are counted from

    @Test func clearingTheListDoesNotStartTheDayOver() async throws {
        let task = task()
        write([task])
        let model = scheduler()
        try await runAllDay(model, task)
        model.clearRuns()
        model.runNow(task.id, now: day)
        #expect(launches.count == ScheduledTask.runsADay)
        // Nor does opening Tellurion again.
        model.clearRuns()
        let again = scheduler()
        again.runNow(task.id, now: day)
        #expect(launches.count == ScheduledTask.runsADay)
        // The next day does.
        again.runNow(task.id, now: day.addingTimeInterval(24 * 3600))
        #expect(launches.count == ScheduledTask.runsADay + 1)
    }

    @Test func aLongListOfRunsHidesNoneOfTheDays() async throws {
        let task = task(), other = self.task("Other") { $0.folder = "gone" }
        write([task, other])
        let model = scheduler()
        try await runAllDay(model, task)
        for _ in 0..<ScheduledStore.kept { model.runNow(other.id, now: day) }
        #expect(model.runs.count == ScheduledStore.kept && !model.runs.contains { $0.state != .notStarted })
        model.runNow(task.id, now: day)
        #expect(launches.count == ScheduledTask.runsADay)
    }

    @Test func anOpenRunIsNeverPushedOffTheList() async throws {
        let tasks = (1...5).map { task("Task \($0)") }
        write(tasks)
        let model = scheduler(), open = try await session()
        for task in tasks.prefix(4) { model.runNow(task.id, now: day) }
        launches.forEach { $0(.success(open)) }
        for _ in 0...ScheduledStore.kept { model.runNow(tasks[4].id, now: day) }
        #expect(launches.count == ScheduledTasks.openLimit)
        #expect(model.runs.filter { $0.state == .started }.count == ScheduledTasks.openLimit)
        #expect(model.runs.count == ScheduledStore.kept)
        // Their tab closes: there's room again.
        closeTab()
        model.runNow(tasks[4].id, now: day)
        #expect(launches.count == ScheduledTasks.openLimit + 1)
    }

    /// 2.7.0 kept no count of its own: today's is made from the runs it listed.
    @Test func aFileFrom270KeepsItsRunsAndItsCount() throws {
        let task = task()
        let runs = (0..<ScheduledTask.runsADay).map { _ in
            ScheduledRun(task: task.id, name: task.name, date: day, why: "Run now", state: .finished, folder: task.folder)
        }
        // Another task's runs, and one that never started, aren't counted as this one's.
        let other = self.task("Other")
        let more = [ScheduledRun(task: other.id, name: other.name, date: day, why: "Run now", state: .finished, folder: other.folder),
                    ScheduledRun(task: other.id, name: other.name, date: day, why: "Run now", state: .notStarted, folder: other.folder)]
        write([task, other], runs: runs + more)
        var file = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        file = file.filter { ["tasks", "runs"].contains($0.key) }
        try JSONSerialization.data(withJSONObject: file).write(to: url)
        #expect(ScheduledStore(url: url).starts[other.id.uuidString] == [day])
        let model = scheduler()
        #expect(model.tasks == [task, other] && model.runs == runs + more)
        model.clearRuns()
        scheduler().runNow(task.id, now: day)
        #expect(launches.isEmpty)
    }

    // MARK: GitHub's answers

    private func watching() -> (ScheduledTasks, ScheduledTask) {
        let task = task { $0.trigger.kind = .issue; $0.primed = true; $0.seen = ["issue-1"] }
        write([task])
        let model = scheduler()
        model.step(now: day)
        #expect(looks.count == 1)
        return (model, task)
    }

    @Test func anAnswerStartsWhatIsNew() {
        let (model, _) = watching()
        looks[0]([item(1), item(2)])
        #expect(launches.count == 1 && model.tasks[0].seen == ["issue-1", "issue-2"])
    }

    @Test func anAnswerAfterTheSwitchIsOffStartsNothing() {
        let (model, _) = watching()
        isOn = false
        model.start()
        looks[0]([item(2)])
        #expect(launches.isEmpty)
        #expect(model.tasks[0].seen == ["issue-1"])
    }

    @Test func anAnswerFromBeforeTheSwitchWasOffStartsNothing() {
        let (model, _) = watching()
        isOn = false
        model.start()
        isOn = true
        model.start()
        looks[0]([item(2)])
        #expect(launches.isEmpty)
        // It's asked again, and that answer counts.
        model.step(now: day.addingTimeInterval(60))
        #expect(looks.count == 2)
        looks.last?([item(2)])
        #expect(launches.count == 1)
    }

    @Test func aTaskSwitchedOffAndOnAsksAgain() {
        let (model, task) = watching()
        model.setEnabled(false, for: task.id)
        model.setEnabled(true, for: task.id)
        looks[0]([item(2)])
        #expect(launches.isEmpty)
        model.step(now: day.addingTimeInterval(60))
        #expect(looks.count == 2)
    }

    @Test func anEditedTaskIsNotAnsweredWithTheOldQuestion() {
        let (model, task) = watching()
        var edited = task
        edited.folder = "/work/other"
        model.save(edited)
        looks[0]([item(1), item(2)])
        #expect(!model.tasks[0].primed && model.tasks[0].seen.isEmpty)
        // The new project's own first answer is the one that says what was there before.
        model.step(now: day.addingTimeInterval(60))
        #expect(looks.count == 2)
        looks.last?([item(7)])
        #expect(launches.isEmpty && model.tasks[0].primed && model.tasks[0].seen == ["issue-7"])
        // Nor is one that goes by the clock now.
        model.step(now: day.addingTimeInterval(600))
        edited = model.tasks[0]
        edited.trigger.kind = .daily
        model.save(edited)
        looks.last?([item(8)])
        #expect(launches.isEmpty)
    }

    @Test func savingFromTheEditorKeepsWhatWasAnswered() {
        let (model, task) = watching()
        looks[0]([item(1), item(2)])
        #expect(launches.count == 1)
        // The editor's copy is from before the answer.
        var edited = task
        edited.name = "Renamed"
        model.save(edited)
        #expect(model.tasks[0].name == "Renamed" && model.tasks[0].primed && model.tasks[0].seen == ["issue-1", "issue-2"])
        model.step(now: day.addingTimeInterval(600))
        looks.last?([item(1), item(2)])
        #expect(launches.count == 1)
    }

    @Test func anItemThereIsNoRoomForWaitsForTheNextLook() async throws {
        let others = (1...4).map { task("Task \($0)") }
        let watcher = task("Issues") { $0.trigger.kind = .issue; $0.primed = true; $0.seen = ["issue-1"] }
        write(others + [watcher])
        let model = scheduler(), open = try await session()
        for task in others { model.runNow(task.id, now: day) }
        launches.forEach { $0(.success(open)) }
        model.step(now: day)
        looks.last?([item(2)])
        #expect(launches.count == 4 && model.tasks[4].seen == ["issue-1"])
        #expect(scheduler().tasks[4].seen == ["issue-1"])
        let listed = model.runs.count
        #expect(model.runs.first?.state == .notStarted)
        // Still no room at the next look: nothing more is said about it.
        model.step(now: day.addingTimeInterval(600))
        looks.last?([item(2)])
        #expect(launches.count == 4 && model.runs.count == listed)
        // The tabs close, and it starts.
        closeTab()
        model.step(now: day.addingTimeInterval(1200))
        looks.last?([item(2)])
        #expect(launches.count == 5 && model.tasks[4].seen == ["issue-1", "issue-2"])
    }

    /// Whether the session's window was closed during `action`.
    private func closes(_ action: () -> Void) -> Bool {
        var closed = false
        let watch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in closed = true }
        defer { NotificationCenter.default.removeObserver(watch); closeTab() }
        action()
        return closed
    }

    @Test func aSessionThatOpensAfterTheSwitchIsOffIsClosed() async throws {
        let (model, _) = watching()
        let open = try await session()
        looks[0]([item(2)])
        #expect(launches.count == 1)
        isOn = false
        model.start()
        let closed = closes { launches[0](.success(open)) }
        #expect(!model.runs.contains { $0.state == .started })
        #expect(model.runs.first?.state == .notStarted)
        #expect(closed)
    }

    @Test func aSessionThatOpensAfterItsTaskIsDeletedIsClosed() async throws {
        let (model, task) = watching()
        let open = try await session()
        looks[0]([item(2)])
        model.remove(task.id)
        let closed = closes { launches[0](.success(open)) }
        #expect(!model.runs.contains { $0.state == .started })
        #expect(closed)
    }

    @Test func aRunStartedByHandOpensWhileItsTaskIsOff() async throws {
        let task = task { $0.enabled = false }
        write([task])
        let model = scheduler(), open = try await session()
        defer { closeTab() }
        model.runNow(task.id, now: day)
        launches[0](.success(open))
        #expect(model.runs.first?.state == .started)
    }

    @Test func clearingKeepsARunWhoseTabIsStillOpen() {
        let task = task()
        let runs = [ScheduledRun.State.finished, .started, .failed, .notStarted].map {
            ScheduledRun(task: task.id, name: task.name, date: day, why: "Run now", state: $0, branch: nil, folder: task.folder, note: "")
        }
        let kept = ScheduledTasks.cleared(runs) { $0.id == runs[0].id }
        #expect(kept.map(\.id) == [runs[0].id, runs[1].id])
    }

    // MARK: Saving

    @Test func aChangeThatCouldNotBeSavedIsSaid() throws {
        let task = task()
        write([task])
        let model = scheduler()
        #expect(!model.unsaved)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        model.setEnabled(false, for: task.id)
        // The next launch would have it switched on again, so that's said, and stays said.
        #expect(!model.tasks[0].enabled && scheduler().tasks[0].enabled)
        #expect(model.unsaved)
        model.clearRuns()
        #expect(model.unsaved)
        // The next change that can be saved brings the ones before it along.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        model.setCare(true, for: task.id)
        #expect(!model.unsaved)
        #expect(scheduler().tasks == model.tasks && !model.tasks[0].enabled)
    }
}
