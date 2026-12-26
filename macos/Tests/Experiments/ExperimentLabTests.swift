import Foundation
import Testing
@testable import Ghostty

/// The whole way through the Lab, with a script in Claude Code's place. It writes to the test
/// home, so it only runs where one is set.
@MainActor
@Suite(.serialized)
struct ExperimentLabTests {
    private static let script = #"""
    #!/bin/bash
    cat > /dev/null
    say() { printf '{"type":"result","subtype":"success","is_error":false,"result":"%s","session_id":"talk-1","total_cost_usd":0.25}\n' "$1"; }
    case " $* " in
      *" --max-budget-usd "*)
        n=$(cat src/size); echo $((n - 10)) > src/size; say "Made it smaller." ;;
      *) say 'Then this is the plan.\n```experiment\n{\"goal\":\"Smaller\",\"number\":\"Size\",\"better\":\"lower\",\"measure\":\"cat src/size\",\"mayChange\":[\"src\"],\"attempts\":2,\"dollars\":3}\n```' ;;
    esac
    """#

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<600 where !done() { try await Task.sleep(nanoseconds: 50_000_000) }
        try #require(done(), "\(what)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil))
    func aTalkBecomesAPlanAndThenResults() async throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("lab-\(UUID().uuidString)")
        let root = home.appendingPathComponent("shop"), tool = home.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Self.script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        try "100\n".write(to: root.appendingPathComponent("src/size"), atomically: true, encoding: .utf8)
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                for arguments in [["init", "-q"], ["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "start"]] {
                    AgentTools.git(arguments, in: root.path)
                }
                done.resume()
            }
        }
        // Not through the environment: changing it while other tests run has crashed the host.
        TestHooks.chatStandIn = tool.path
        defer { TestHooks.chatStandIn = nil }

        let lab = ExperimentLab()
        lab.send("Make it smaller", folder: root.path)
        try await until("the advisor answers") { !lab.isBusy }
        let talk = try #require(lab.record)
        #expect(talk.messages.last?.text == "Then this is the plan." && talk.session == "talk-1")
        #expect(talk.plan?.attempts == 2 && talk.run == nil, "nothing is measured before it's asked for")

        lab.measure()
        try await until("it's measured") { !lab.isBusy }
        #expect(lab.problem == nil && lab.record?.run?.start.typical == 100 && lab.record?.run?.attempts.isEmpty == true)

        lab.start()
        try await until("it finishes") { !lab.isBusy }
        let run = try #require(lab.record?.run)
        #expect(run.state == .finished && run.attempts.map(\.outcome) == [.kept, .kept])
        #expect(run.bestNumber.typical == 80 && run.spend.dollars == 0.5 && run.confirmed?.holds == true)

        let again = ExperimentLab()
        again.open(folder: nil)
        try await until("it's read back") { !again.earlier.isEmpty }
        let kept = try #require(again.earlier.first { $0.id == talk.id })
        #expect(kept.run == run)

        lab.delete()
        #expect(lab.record == nil)
        try await until("its copy is taken away") { !FileManager.default.fileExists(atPath: run.worktree) }
    }

    @Test func aRunThatWasCutOffCanGoOn() throws {
        let plan = ExperimentPlan(goal: "g", number: "n", better: .lower, measure: "x", mayChange: ["src"])
        let number = try #require(ExperimentNumber([1]))
        var record = ExperimentRecord(folder: "/tmp")
        record.run = ExperimentRun(id: UUID(), plan: plan, root: "/r", worktree: "/w", folder: "/w", branch: "b", base: "a", best: "a",
                                   start: number, bestNumber: number, state: .running)
        #expect(record.restored.run?.state == .stopped && record.restored.run?.cutOff == true)
        record.run?.state = .finished
        #expect(record.restored == record)
    }

    /// A program in Claude Code's place, in a folder of its own with a project beside it.
    private final class Stage {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("lab-\(UUID().uuidString)")
        var root: URL { home.appendingPathComponent("shop") }

        init(_ script: String) throws {
            let tool = home.appendingPathComponent("claude")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try script.write(to: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
            // Not through the environment: changing it while other tests run has crashed the host.
            TestHooks.chatStandIn = tool.path
        }

        func text(_ file: String) -> String { (try? String(contentsOf: home.appendingPathComponent(file), encoding: .utf8)) ?? "" }

        deinit {
            TestHooks.chatStandIn = nil
            try? FileManager.default.removeItem(at: home)
        }
    }

    private func attempt(_ stage: Stage, dollars: Double?, limit: TimeInterval = 60) async -> ExperimentRunner.Turn {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let runner = ExperimentRunner()
                runner.attemptLimit = limit
                done.resume(returning: ExperimentAdvisor.attempt(model: "no such model; rm")("Try", stage.root.path, dollars, runner))
            }
        }
    }

    @Test func anAttemptHasNoShellAndABudget() async throws {
        let stage = try Stage(#"""
        #!/bin/bash
        cat > /dev/null
        printf '%s\n' "$@" > ../arguments
        echo '{"type":"result","is_error":false,"result":"Done.","total_cost_usd":0.5}'
        """#)
        let turn = await attempt(stage, dollars: 1.239)
        #expect(turn.text == "Done." && turn.dollars == 0.5 && turn.error == nil)
        let arguments = stage.text("arguments").split(separator: "\n").map(String.init)
        let tools = try #require(arguments.firstIndex(of: "--tools"))
        #expect(Array(arguments[(tools + 1)...]) == ["Read", "Grep", "Glob", "Edit", "Write", "--max-budget-usd", "1.24"])
        #expect(arguments.contains("--strict-mcp-config") && arguments.contains("acceptEdits") && !arguments.contains("--model"))
        #expect(!arguments.contains { $0.localizedCaseInsensitiveContains("bypass") || $0.contains("skip-permissions") })
        #expect(!ExperimentAdvisor.looks.contains { ["Bash", "Edit", "Write"].contains($0) })
    }

    @Test func anAgentThatNeverEndsIsCutOffAndPaidFor() async throws {
        let stage = try Stage("#!/bin/bash\ntrap '' TERM\nwhile true; do sleep 1; done\n")
        let begun = Date()
        let turn = await attempt(stage, dollars: 2, limit: 0.5)
        #expect(turn.error?.contains("out of time") == true && turn.dollars == 2)
        #expect(Date().timeIntervalSince(begun) < 20)
        #expect(await attempt(stage, dollars: nil, limit: 0.5).dollars == nil)
    }

    @Test func anAgentThatDiesHalfwayIsSaidToHaveStopped() async throws {
        let stage = try Stage(#"""
        #!/bin/bash
        cat > /dev/null
        echo '{"type":"assistant","message":{"id":"a","content":[{"type":"text","text":"Let me"}]}}'
        exit 3
        """#)
        let turn = await attempt(stage, dollars: 2)
        #expect(turn.error == "It stopped before it was done." && turn.dollars == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil))
    func anAnswerThatWasStoppedIsntTheNextOnes() async throws {
        let stage = try Stage(#"""
        #!/bin/bash
        said=$(cat)
        say() { printf '{"type":"result","is_error":false,"result":"%s","session_id":"s","total_cost_usd":0.1}\n' "$1"; }
        case "$said" in
          first) trap 'sleep 0.3; say "Old answer."; exit 0' TERM; touch ../asked; while true; do sleep 0.1; done ;;
          *) sleep 1.5; say 'New answer.\n```experiment\n{\"goal\":' ;;
        esac
        """#)
        let lab = ExperimentLab()
        lab.send("first", folder: stage.root.path)
        #expect(lab.isBusy)
        try await until("it's asked") { FileManager.default.fileExists(atPath: stage.home.path + "/asked") }
        lab.stop()
        #expect(!lab.isBusy && lab.record?.messages.last?.problem == "Stopped.")
        lab.send("second", folder: stage.root.path)
        try await until("it's answered") { !lab.isBusy }
        let messages = try #require(lab.record?.messages)
        #expect(messages.filter { $0.role == .agent }.map(\.text) == ["", "New answer."])
        #expect(messages.last?.problem?.contains("cut off") == true && lab.record?.plan == nil)
        lab.delete()
    }

    /// A copy of the project in `root`, as a measurement makes one.
    private func copy(of root: String) async throws -> AgentWorktrees.Record {
        try #require(await withCheckedContinuation { (done: CheckedContinuation<AgentWorktrees.Record?, Never>) in
            DispatchQueue.global().async {
                try? "1\n".write(toFile: root + "/size", atomically: true, encoding: .utf8)
                for arguments in [["init", "-q"], ["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "start"]] {
                    AgentTools.git(arguments, in: root)
                }
                done.resume(returning: try? AgentWorktrees.create(group: "experiment", agents: ["lab"], folder: root).get().first)
            }
        })
    }

    private func git(_ arguments: [String], _ folder: String) async {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                AgentTools.git(arguments, in: folder)
                done.resume()
            }
        }
    }

    /// A copy git won't remove (a locked one) is remembered until it's gone, whichever way
    /// the experiment came by it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil))
    func aCopyThatCouldntBeTakenAwayIsRemembered() async throws {
        let stage = try Stage("#!/bin/bash\n")
        let made = try await copy(of: stage.root.path)
        await git(["worktree", "lock", made.path], made.root)
        var record = ExperimentRecord(folder: stage.root.path)
        record.unfinished = .init(worktree: made.path, branch: made.branch, root: made.root)
        let file = AgentTools.root.appendingPathComponent("experiments/\(record.id.uuidString).json")
        try StoredFile.writePrivately(StoredFile.encoder.encode(record), to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        func names() throws -> Bool {
            try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\\/", with: "/").contains(made.path)
        }

        let lab = ExperimentLab()
        lab.open(folder: nil)
        try await until("it's read") { lab.earlier.contains { $0.id == record.id } }
        #expect(FileManager.default.fileExists(atPath: made.path))
        #expect(try names())

        // Deleting the experiment doesn't lose track of it either, and says so.
        lab.show(record.id)
        lab.delete()
        try await until("it says so") { lab.problem != nil }
        #expect(lab.earlier.contains { $0.id == record.id })
        #expect(try names())

        await git(["worktree", "unlock", made.path], made.root)
        let again = ExperimentLab()
        again.open(folder: nil)
        try await until("it's read again") { again.earlier.contains { $0.id == record.id } }
        #expect(!FileManager.default.fileExists(atPath: made.path))
        #expect(try !names())
        again.show(record.id)
        again.delete()
        try await until("it's deleted") { !FileManager.default.fileExists(atPath: file.path) }
        #expect(again.problem == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil))
    func aCopyLeftByAMeasurementIsTakenAway() async throws {
        let stage = try Stage("#!/bin/bash\n")
        let root = stage.root.path, made = try await copy(of: root)
        var record = ExperimentRecord(folder: root)
        record.unfinished = .init(worktree: made.path, branch: made.branch, root: made.root)
        let store = AgentTools.root.appendingPathComponent("experiments"), file = store.appendingPathComponent("\(record.id.uuidString).json")
        try StoredFile.writePrivately(StoredFile.encoder.encode(record), to: file)
        let broken = store.appendingPathComponent("broken-\(UUID().uuidString).json")
        try Data(#"{"id":"#.utf8).write(to: broken)
        defer { for url in [file, broken] { try? FileManager.default.removeItem(at: url) } }
        #expect(FileManager.default.fileExists(atPath: made.path))

        let lab = ExperimentLab()
        lab.open(folder: nil)
        try await until("it's read") { lab.earlier.contains { $0.id == record.id } }
        #expect(!FileManager.default.fileExists(atPath: made.path))
        #expect(try JSONDecoder().decode(ExperimentRecord.self, from: Data(contentsOf: file)).unfinished == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TELLURION_TEST_HOME"] != nil))
    func aRunOutsideTheWorktreesFolderIsNotStarted() async throws {
        let plan = ExperimentPlan(goal: "g", number: "n", better: .lower, measure: "touch ran; echo 1", mayChange: ["src"])
        let number = try #require(ExperimentNumber([1])), commit = String(repeating: "a", count: 40)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var record = ExperimentRecord(folder: home.path)
        record.created = .distantFuture
        record.run = ExperimentRun(id: UUID(), plan: plan, root: home.path, worktree: home.path, folder: home.path, branch: "tellurion/experiment/lab",
                                   base: commit, best: commit, start: number, bestNumber: number, state: .stopped)
        let file = AgentTools.root.appendingPathComponent("experiments/\(record.id.uuidString).json")
        try StoredFile.writePrivately(StoredFile.encoder.encode(record), to: file)
        defer { for url in [file, home] { try? FileManager.default.removeItem(at: url) } }
        let lab = ExperimentLab()
        lab.open(folder: nil)
        try await until("it's read") { lab.record?.id == record.id }
        lab.start()
        #expect(!lab.isBusy && lab.problem != nil && lab.record?.run?.state == .stopped)
    }

    /// An experiment runs its agents one after another on a single thread, for hours.
    @Test func anAgentsPipesAreClosedWhenItEnds() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let tool = home.appendingPathComponent("claude")
        try Self.script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        TestHooks.chatStandIn = tool.path
        defer { TestHooks.chatStandIn = nil }
        let process = await withCheckedContinuation { (done: CheckedContinuation<Process?, Never>) in
            DispatchQueue.global().async {
                var process: Process?
                _ = AgentChat.run(.claude, arguments: [], input: Data("hello".utf8), folder: home.path, started: { process = $0 }, progress: { _ in })
                done.resume(returning: process)
            }
        }
        for side in [process?.standardOutput, process?.standardError] {
            let pipe = try #require(side as? Pipe)
            #expect(throws: (any Error).self) { try pipe.fileHandleForReading.read(upToCount: 1) }
        }
    }
}
