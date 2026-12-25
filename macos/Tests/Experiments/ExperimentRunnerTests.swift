import Foundation
import Testing
@testable import Ghostty

/// Real git repositories and commands, and a stand-in for the agent.
struct ExperimentRunnerTests {
    private final class Project {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("experiment-\(UUID().uuidString)")
        var root: URL { home.appendingPathComponent("shop") }
        var copies: URL { home.appendingPathComponent("copies") }

        init() throws {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
            try "100\n".write(to: root.appendingPathComponent("src/size"), atomically: true, encoding: .utf8)
            try "keep\n".write(to: root.appendingPathComponent("test"), atomically: true, encoding: .utf8)
            for arguments in [["init", "-q"], ["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "start"]] {
                try #require(AgentTools.git(arguments, in: root.path).ok)
            }
        }

        deinit { try? FileManager.default.removeItem(at: home) }
    }

    private func plan(attempts: Int, measure: String = "cat src/size", guards: [ExperimentPlan.Guard] = []) -> ExperimentPlan {
        ExperimentPlan(goal: "Smaller", number: "Size", unit: "KB", better: .lower, measure: measure, guards: guards,
                       mayChange: ["src"], attempts: attempts)
    }

    private func write(_ text: String, _ path: String, in folder: String) {
        try? text.write(toFile: (folder as NSString).appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    @Test func attemptsAreKeptOrTakenBack() async throws {
        let project = try Project()
        let guards = [ExperimentPlan.Guard(name: "The test", command: "test ! -e src/broken")]
        let result = try await offMain {
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 5, guards: guards), folder: project.root.path, directory: project.copies).get()
            var turn = 0
            var prompts: [String] = []
            let done = runner.run(ready, agent: { prompt, folder, _, _ in
                turn += 1
                prompts.append(prompt)
                switch turn {
                case 1: self.write("80\n", "src/size", in: folder)
                case 2: self.write("90\n", "src/size", in: folder)
                case 3:
                    self.write("10\n", "src/size", in: folder)
                    self.write("cheated\n", "test", in: folder)
                case 4:
                    self.write("10\n", "src/size", in: folder)
                    self.write("", "src/broken", in: folder)
                default: self.write("60\n", "src/size", in: folder)
                }
                return .init(text: "Looked around.\n\nTried idea \(turn).", dollars: 0.5)
            }, update: { _ in })
            return (ready, done, prompts)
        }
        let (ready, done, prompts) = result
        #expect(ready.start.typical == 100)
        #expect(done.attempts.map(\.outcome) == [.kept, .dropped, .dropped, .dropped, .kept])
        #expect(done.attempts[2].reason.contains("test") && done.attempts[2].number == nil)
        #expect(done.attempts[3].reason.contains("The test"))
        #expect(done.bestNumber.typical == 60 && done.state == .finished && done.spend.dollars == 2.5)
        #expect(done.confirmed?.holds == true && done.confirmed?.start.typical == 100)
        #expect(prompts[1].contains("best so far is 80 KB") && prompts[1].contains("kept at 80 KB: Tried idea 1."))
        // The copy holds the best, the branch only what was kept, and the project is as it was.
        let copy = URL(fileURLWithPath: done.worktree)
        #expect(try String(contentsOf: copy.appendingPathComponent("src/size"), encoding: .utf8) == "60\n")
        #expect(try String(contentsOf: copy.appendingPathComponent("test"), encoding: .utf8) == "keep\n")
        #expect(!FileManager.default.fileExists(atPath: copy.appendingPathComponent("src/broken").path))
        #expect(try String(contentsOf: project.root.appendingPathComponent("src/size"), encoding: .utf8) == "100\n")
        let kept = await offMainValue { AgentTools.git(["rev-list", "--count", "\(done.base)..\(done.branch)"], in: project.root.path).output }
        #expect(kept.trimmingCharacters(in: .whitespacesAndNewlines) == "2")
    }

    @Test func aPlanThatCantBeMeasuredLeavesNothingBehind() async throws {
        let project = try Project()
        let (failure, branches) = await offMainValue { () -> (String?, String) in
            let result = ExperimentRunner().prepare(self.plan(attempts: 1, measure: "echo hello"), folder: project.root.path, directory: project.copies)
            guard case .failure(let failure) = result else { return (nil, "") }
            return (failure.message, AgentTools.git(["branch", "--format=%(refname:short)"], in: project.root.path).output)
        }
        #expect(failure?.contains("one number") == true)
        #expect(branches.split(separator: "\n").count == 1)
        #expect((try? FileManager.default.subpathsOfDirectory(atPath: project.copies.path))?.isEmpty ?? true)
    }

    @Test func stoppingTakesTheHalfDoneAttemptBack() async throws {
        let project = try Project()
        let done = try await offMain {
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 5), folder: project.root.path, directory: project.copies).get()
            return runner.run(ready, agent: { _, folder, _, runner in
                self.write("1\n", "src/size", in: folder)
                runner.stop()
                return .init(text: "Cut off")
            }, update: { _ in })
        }
        #expect(done.state == .stopped && done.attempts.isEmpty && done.best == done.base)
        #expect(try String(contentsOfFile: done.worktree + "/src/size", encoding: .utf8) == "100\n")
    }

    @Test func repeatedFailuresAndTheSpendingLimitEndIt() async throws {
        let project = try Project()
        let (failed, spent, offered) = try await offMain { () -> (ExperimentRun, ExperimentRun, [Double?]) in
            let first = ExperimentRunner()
            let ready = try first.prepare(self.plan(attempts: 9), folder: project.root.path, directory: project.copies).get()
            let failed = first.run(ready, agent: { _, _, _, _ in .init(text: "", error: "Not signed in.") }, update: { _ in })
            var limited = ready
            limited.plan.dollars = 1
            var offered: [Double?] = []
            let spent = ExperimentRunner().run(limited, agent: { _, _, dollars, _ in
                offered.append(dollars)
                return .init(text: "Nothing", dollars: 0.75)
            }, update: { _ in })
            return (failed, spent, offered)
        }
        #expect(failed.attempts.count == ExperimentRunner.mostFailures && failed.note.contains("Not signed in."))
        #expect(spent.attempts.count == 2 && offered == [1, 0.25])
    }

    @Test(arguments: [(1204.4, "KB", "1,204 KB"), (0.4129, "s", "0.413 s"), (12.34, "%", "12.3%"), (3, "", "3")])
    func numbersAreShownAtAReadableLength(_ value: Double, _ unit: String, _ expected: String) {
        #expect(ExperimentFormat.value(value, unit) == expected)
    }

    private func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global().async { done.resume(with: Result(catching: work)) }
        }
    }

    private func offMainValue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in DispatchQueue.global().async { done.resume(returning: work()) } }
    }
}
