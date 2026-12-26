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
}
