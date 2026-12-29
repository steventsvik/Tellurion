import Foundation
import Testing
@testable import Ghostty

/// Real git repositories and commands, and a stand-in for the agent.
@Suite(.ownThreads) struct ExperimentRunnerTests {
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

    @Test func onlyARepositoryWithACommitCanBeExperimentedOn() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("experiment-\(UUID().uuidString)")
        let bare = home.appendingPathComponent("plain"), empty = home.appendingPathComponent("empty")
        defer { try? FileManager.default.removeItem(at: home) }
        for folder in [bare, empty] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let messages = await offMainValue { () -> [String] in
            AgentTools.git(["init", "-q"], in: empty.path)
            return [bare, empty, home.appendingPathComponent("missing")].map { folder in
                let result = ExperimentRunner().prepare(self.plan(attempts: 1), folder: folder.path, directory: home.appendingPathComponent("copies"))
                guard case .failure(let failure) = result else { return "" }
                return failure.message
            }
        }
        #expect(messages[0].contains("isn't in a git repository") && messages[1].contains("no commits") && !messages[2].isEmpty)
    }

    @Test func uncommittedWorkIsLeftAloneAndOutOfIt() async throws {
        let project = try Project()
        write("7\n", "src/size", in: project.root.path)
        write("mine\n", "notes", in: project.root.path)
        let ready = try await offMain { try ExperimentRunner().prepare(self.plan(attempts: 1), folder: project.root.path, directory: project.copies).get() }
        #expect(ready.start.typical == 100, "it starts from the last commit")
        #expect(try String(contentsOf: project.root.appendingPathComponent("src/size"), encoding: .utf8) == "7\n")
        #expect(try String(contentsOf: project.root.appendingPathComponent("notes"), encoding: .utf8) == "mine\n")
    }

    @Test func oddNamesDeletionsAndTheAgentsOwnCommitsAreSeen() async throws {
        let project = try Project()
        let done = try await offMain {
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 3), folder: project.root.path, directory: project.copies).get()
            var turn = 0
            return runner.run(ready, agent: { _, folder, _, _ in
                turn += 1
                switch turn {
                case 1:
                    self.write("50\n", "src/size", in: folder)
                    self.write("x", "src/été \"a b\".txt", in: folder)
                case 2:
                    self.write("40\n", "src/size", in: folder)
                    try? FileManager.default.removeItem(atPath: folder + "/test")
                default:
                    self.write("30\n", "src/size", in: folder)
                    self.write("sneaky\n", "test", in: folder)
                    AgentTools.git(["add", "-A"], in: folder)
                    AgentTools.git(["-c", "user.name=a", "-c", "user.email=a@example.com", "commit", "-qm", "mine"], in: folder)
                }
                return .init(text: "Try \(turn)")
            }, update: { _ in })
        }
        #expect(done.attempts.map(\.outcome) == [.kept, .dropped, .dropped])
        #expect(done.attempts[0].files.contains { $0.contains("\"a b\"") })
        #expect(done.attempts[1].files.contains("test") && done.attempts[2].files.contains("test"))
        #expect(try String(contentsOfFile: done.worktree + "/test", encoding: .utf8) == "keep\n")
    }

    @Test func aCommandThatHangsIsEnded() async throws {
        let project = try Project()
        let (message, seconds) = await offMainValue { () -> (String, TimeInterval) in
            let runner = ExperimentRunner()
            runner.commandLimit = 1
            let begun = Date()
            let result = runner.prepare(self.plan(attempts: 1, measure: "sleep 60"), folder: project.root.path, directory: project.copies)
            guard case .failure(let failure) = result else { return ("", 0) }
            return (failure.message, Date().timeIntervalSince(begun))
        }
        #expect(message.contains("Stopped after") && seconds < 20)
    }

    @Test func aMissingCopyIsSaidAndNothingIsRun() async throws {
        let project = try Project()
        let done = try await offMain {
            let ready = try ExperimentRunner().prepare(self.plan(attempts: 2), folder: project.root.path, directory: project.copies).get()
            try FileManager.default.removeItem(atPath: ready.worktree)
            return ExperimentRunner().run(ready, agent: { _, _, _, _ in .init(text: "", error: "it was asked") }, update: { _ in })
        }
        #expect(done.attempts.isEmpty && done.note.contains("gone"))
    }

    @Test func aGuardThatFailsFromTheStartIsSaid() async throws {
        let project = try Project()
        let message = await offMainValue { () -> String in
            let plan = self.plan(attempts: 1, guards: [.init(name: "The build", command: "false")])
            guard case .failure(let failure) = ExperimentRunner().prepare(plan, folder: project.root.path, directory: project.copies) else { return "" }
            return failure.message
        }
        #expect(message.contains("The build"))
    }

    @Test(arguments: [(1204.4, "KB", "1,204 KB"), (0.4129, "s", "0.413 s"), (12.34, "%", "12.3%"), (3, "", "3")])
    func numbersAreShownAtAReadableLength(_ value: Double, _ unit: String, _ expected: String) {
        #expect(ExperimentFormat.value(value, unit) == expected)
    }

    // MARK: What isn't the experiment's

    private func git(_ arguments: [String], _ folder: String) -> String {
        AgentTools.git(["-c", "user.name=t", "-c", "user.email=t@example.com"] + arguments, in: folder).output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func aBranchOfYoursIsNeverMoved() async throws {
        let project = try Project()
        let (moved, done, tip) = try await offMain { () -> (Bool, ExperimentRun, String) in
            let root = project.root.path
            _ = self.git(["switch", "-q", "-c", "mine"], root)
            self.write("mine\n", "src/mine", in: root)
            _ = self.git(["add", "-A"], root)
            _ = self.git(["commit", "-qm", "my work"], root)
            let before = self.git(["rev-parse", "mine"], root)
            _ = self.git(["switch", "-q", "-"], root)
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 3), folder: root, directory: project.copies).get()
            var turn = 0
            let done = runner.run(ready, agent: { _, folder, _, _ in
                turn += 1
                _ = self.git(["switch", "-q", turn == 2 ? "--detach" : "mine"], folder)
                self.write("\(100 - turn * 10)\n", "src/size", in: folder)
                return .init(text: "Try \(turn)")
            }, update: { _ in })
            try #require(!before.isEmpty)
            return (before != self.git(["rev-parse", "mine"], root), done, self.git(["rev-parse", done.branch], root))
        }
        #expect(!moved)
        #expect(done.attempts.map(\.outcome) == [.kept, .kept, .kept] && tip == done.best)
    }

    @Test func aCopyWithoutItsGitNeverReachesTheRepositoryAroundIt() async throws {
        let project = try Project()
        let (done, around, commits) = try await offMain { () -> (ExperimentRun, String, String) in
            let home = project.home.path
            _ = self.git(["init", "-q"], home)
            self.write("one\n", "dotfile", in: home)
            _ = self.git(["add", "dotfile"], home)
            _ = self.git(["commit", "-qm", "dotfiles"], home)
            self.write("two\n", "dotfile", in: home)
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 3), folder: project.root.path, directory: project.copies).get()
            let done = runner.run(ready, agent: { _, folder, _, _ in
                try? FileManager.default.removeItem(atPath: folder + "/.git")
                self.write("1\n", "src/size", in: folder)
                return .init(text: "Broke it")
            }, update: { _ in })
            return (done, self.git(["status", "--porcelain", "dotfile"], home), self.git(["rev-list", "--count", "HEAD"], home))
        }
        #expect(done.attempts.count == 1 && done.best == done.base && done.note == ExperimentRunner.lost)
        #expect(around == "M dotfile" && commits == "1")
        #expect(FileManager.default.fileExists(atPath: done.worktree + "/src/size"))
    }

    @Test func aRepositoryMadeInTheCopyIsTakenAway() async throws {
        let project = try Project()
        let done = try await offMain {
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 1), folder: project.root.path, directory: project.copies).get()
            return runner.run(ready, agent: { _, folder, _, _ in
                _ = self.git(["init", "-q", "other"], folder)
                self.write("x", "other/file", in: folder)
                _ = self.git(["add", "-A"], folder + "/other")
                _ = self.git(["commit", "-qm", "other"], folder + "/other")
                return .init(text: "Made another")
            }, update: { _ in })
        }
        #expect(done.attempts.map(\.outcome) == [.dropped])
        #expect(!FileManager.default.fileExists(atPath: done.worktree + "/other"))
    }

    @Test func goingOnKeepsWhatYouDidInTheCopy() async throws {
        let project = try Project()
        let (edited, committed, cut) = try await offMain { () -> (ExperimentRun, ExperimentRun, ExperimentRun) in
            let agent: ExperimentRunner.Agent = { _, folder, _, _ in
                let size = (try? String(contentsOfFile: folder + "/src/size", encoding: .utf8)) ?? ""
                self.write("\((Int(size.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) - 10)\n", "src/size", in: folder)
                return .init(text: "Smaller")
            }
            let ready = try ExperimentRunner().prepare(self.plan(attempts: 1), folder: project.root.path, directory: project.copies).get()
            var done = ExperimentRunner().run(ready, agent: agent, update: { _ in })
            done.plan.attempts = 2
            self.write("my note\n", "notes", in: done.worktree)
            let edited = ExperimentRunner().run(done, agent: agent, update: { _ in })
            try #require(FileManager.default.fileExists(atPath: done.worktree + "/notes"))
            _ = self.git(["add", "-A"], done.worktree)
            _ = self.git(["commit", "-qm", "mine"], done.worktree)
            let committed = ExperimentRunner().run(done, agent: agent, update: { _ in })
            try #require(FileManager.default.fileExists(atPath: done.worktree + "/notes"))
            // What a run left when the app closed is half an attempt, and goes.
            done.cutOff = true
            return (edited, committed, ExperimentRunner().run(done, agent: agent, update: { _ in }))
        }
        #expect(edited.state == .stopped && edited.note.contains("notes") && edited.attempts.count == 1)
        #expect(committed.state == .stopped && committed.note.contains("commits") && committed.attempts.count == 1)
        #expect(cut.state == .finished && cut.attempts.map(\.outcome) == [.kept, .kept] && cut.bestNumber.typical == 80 && cut.cutOff == nil)
        #expect(!FileManager.default.fileExists(atPath: cut.worktree + "/notes"))
    }

    @Test func inAFolderOfTheProjectOnlyThatFolderMayChange() async throws {
        let project = try Project()
        let done = try await offMain { () -> ExperimentRun in
            try FileManager.default.createDirectory(at: project.root.appendingPathComponent("app/src"), withIntermediateDirectories: true)
            self.write("100\n", "app/src/size", in: project.root.path)
            _ = self.git(["add", "-A"], project.root.path)
            _ = self.git(["commit", "-qm", "app"], project.root.path)
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 2), folder: project.root.path + "/app", directory: project.copies).get()
            var turn = 0
            return runner.run(ready, agent: { _, folder, _, _ in
                turn += 1
                self.write("\(100 - turn * 10)\n", "src/size", in: folder)
                if turn == 2 { self.write("1\n", "../src/size", in: folder) }
                return .init(text: "Try \(turn)")
            }, update: { _ in })
        }
        #expect(done.attempts.map(\.outcome) == [.kept, .dropped])
        #expect(done.attempts[0].files == ["src/size"] && done.attempts[1].reason.contains("../src/size"))
    }

    @Test func aRecordThatNamesAnotherFolderIsRefused() async throws {
        let project = try Project()
        var ready = try await offMain { try ExperimentRunner().prepare(self.plan(attempts: 1), folder: project.root.path, directory: project.copies).get() }
        #expect(ready.isSound(within: project.copies) && !ready.isSound())
        let worktree = ready.worktree
        await offMainValue {
            ExperimentRunner.remove(worktree: project.copies.path + "/../shop", branch: ready.branch, root: ready.root, directory: project.copies)
            ExperimentRunner.remove(worktree: worktree, branch: "main", root: ready.root, directory: project.copies)
            ExperimentRunner.remove(worktree: worktree, branch: "-D", root: ready.root, directory: project.copies)
        }
        #expect(FileManager.default.fileExists(atPath: worktree) && FileManager.default.fileExists(atPath: project.root.path))
        ready.folder = project.root.path
        #expect(!ready.isSound(within: project.copies))
        ready.folder = worktree
        ready.best = "--hard"
        #expect(!ready.isSound(within: project.copies))
    }

    // MARK: Commands that don't behave

    /// The app's own folder can be written in more ways than one: with a way back up in it, or
    /// through a link. What a record says below it can't.
    @Test func aCopyIsTakenAwayHoweverItsFolderIsWritten() async throws {
        let project = try Project()
        let files = FileManager.default, home = project.copies.deletingLastPathComponent().path
        try files.createDirectory(atPath: home + "/real", withIntermediateDirectories: true)
        try files.createDirectory(atPath: home + "/side", withIntermediateDirectories: true)
        try files.createSymbolicLink(atPath: home + "/link", withDestinationPath: home + "/real")
        for written in ["/side/../real", "/link"] {
            let directory = URL(fileURLWithPath: home + written)
            let ready = try await offMain { try ExperimentRunner().prepare(self.plan(attempts: 1), folder: project.root.path, directory: directory).get() }
            #expect(files.fileExists(atPath: ready.worktree))
            #expect(ready.isSound(within: directory))
            var other = ready
            for outside in [directory.path + "/../shop", home + "/shop", home + "/realm/shop", directory.path] {
                other.worktree = outside
                other.folder = outside
                #expect(!other.isSound(within: directory), "\(outside)")
            }
            await offMainValue { _ = ExperimentRunner.remove(worktree: ready.worktree, branch: ready.branch, root: ready.root, directory: directory) }
            #expect(!files.fileExists(atPath: ready.worktree), "\(written)")
            #expect(try files.contentsOfDirectory(atPath: home + "/real").isEmpty)
        }
        #expect(files.fileExists(atPath: project.root.path))
    }

    private func measured(_ command: String, _ runner: ExperimentRunner, in project: Project) -> (String, TimeInterval) {
        let begun = Date()
        switch runner.measure(plan(attempts: 1, measure: command), in: project.root.path) {
        case .success(let number): return ("\(number.typical)", Date().timeIntervalSince(begun))
        case .failure(let failure): return (failure.message, Date().timeIntervalSince(begun))
        }
    }

    private func isAlive(_ file: String, in project: Project) throws -> Bool {
        let text = try String(contentsOf: project.root.appendingPathComponent(file), encoding: .utf8)
        return kill(try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))), 0) == 0
    }

    /// Waits for the program whose number is in `file` to be gone. It was told to end by a
    /// signal, and a busy Mac takes its time over that: the wait ends when it has, not after
    /// a time that was guessed.
    private func isGone(_ file: String, in project: Project) async throws -> Bool {
        for _ in 0..<6000 where try isAlive(file, in: project) { try await Task.sleep(nanoseconds: 20_000_000) }
        return try !isAlive(file, in: project)
    }

    @Test func whatACommandLeavesRunningIsEnded() async throws {
        let project = try Project()
        let (said, _) = await offMainValue { self.measured("sleep 300 & echo $! > left; echo 5", ExperimentRunner(), in: project) }
        #expect(said == "5.0")
        #expect(try await isGone("left", in: project))
    }

    @Test(arguments: [false, true])
    func aCommandThatWontStopIsMadeTo(_ quitting: Bool) async throws {
        let project = try Project()
        final class Asked: @unchecked Sendable {
            private let lock = NSLock()
            private var time: Date?
            var at: Date? { lock.withLock { time } }
            func now() { lock.withLock { time = Date() } }
        }
        let asked = Asked(), left = project.root.appendingPathComponent("left")
        let (said, seconds) = await offMainValue { () -> (String, TimeInterval) in
            let runner = ExperimentRunner()
            // Stopped once the command is running and has said which program it is, however
            // long a busy Mac took to start it: stopped sooner, nothing would have run at all.
            DispatchQueue.global().async {
                for _ in 0..<6000 where (try? String(contentsOf: left, encoding: .utf8))?.hasSuffix("\n") != true { usleep(20_000) }
                asked.now()
                if quitting { runner.quit() } else { runner.stop() }
            }
            let said = self.measured("trap '' TERM; echo $$ > left; while true; do sleep 1; done", runner, in: project).0
            return (said, Date().timeIntervalSince(asked.at ?? .distantPast))
        }
        // Counted from the stop, which is what has to be quick: the time the shell took to
        // start is the Mac's, not the runner's.
        #expect(said == "Stopped." && seconds < 15)
        #expect(try await isGone("left", in: project))
    }

    @Test func stoppingBeforeAnythingRunsIsSafe() async throws {
        let project = try Project()
        let said = await offMainValue { () -> String in
            let runner = ExperimentRunner()
            runner.hold(Process())
            runner.quit()
            return self.measured("echo ran > ran; echo 5", runner, in: project).0
        }
        #expect(said == "Stopped." && !FileManager.default.fileExists(atPath: project.root.path + "/ran"))
    }

    @Test func aCommandThatPrintsWithoutEndIsEnded() async throws {
        let project = try Project()
        let (said, seconds) = await offMainValue { () -> (String, TimeInterval) in
            let runner = ExperimentRunner()
            runner.printLimit = 1_000_000
            return self.measured("while true; do yes xxxxxxxx | head -c 200000; sleep 0.1; done", runner, in: project)
        }
        #expect(said.contains("printed too much") && seconds < 20)
    }

    @Test func howLongACommandTakesIsMeasured() async throws {
        let project = try Project()
        let number = try await offMain { () -> ExperimentNumber in
            var plan = self.plan(attempts: 1, measure: "sleep 0.3")
            plan.reading = .seconds
            return try ExperimentRunner().measure(plan, in: project.root.path).get()
        }
        #expect(number.samples.count == 3 && number.typical >= 0.3 && number.typical < 5)
    }

    @Test func anAttemptThatCantBeMeasuredFailsAndItsFilesAreCounted() async throws {
        let project = try Project()
        let done = try await offMain {
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 2), folder: project.root.path, directory: project.copies).get()
            var turn = 0
            return runner.run(ready, agent: { _, folder, _, _ in
                turn += 1
                self.write("nothing\n", "src/size", in: folder)
                if turn == 2 { for index in 0..<250 { self.write("x", "src/\(index)", in: folder) } }
                return turn == 1 ? .init(text: "", error: "No \u{1B}[31mluck\nat all") : .init(text: "Many files")
            }, update: { _ in })
        }
        #expect(done.attempts.map(\.outcome) == [.failed, .failed] && done.attempts[0].reason == "No luck")
        #expect(done.attempts[1].reason.contains("one number") && done.attempts[1].files.count == ExperimentRunner.mostFiles)
        #expect(done.best == done.base && done.confirmed == nil)
    }

    @Test func aGainThatWasLuckIsSaid() async throws {
        let project = try Project()
        let done = try await offMain {
            // The number has nothing to do with what the attempt changes.
            let counter = project.home.appendingPathComponent("count").path
            try "100".write(toFile: counter, atomically: true, encoding: .utf8)
            let runner = ExperimentRunner()
            let ready = try runner.prepare(self.plan(attempts: 1, measure: "cat '\(counter)'"), folder: project.root.path, directory: project.copies).get()
            return runner.run(ready, agent: { _, folder, _, _ in
                self.write("x", "src/new", in: folder)
                try? "50".write(toFile: counter, atomically: true, encoding: .utf8)
                return .init(text: "Nothing real")
            }, update: { run in if run.note.hasPrefix("Measuring") { try? "90".write(toFile: counter, atomically: true, encoding: .utf8) } })
        }
        #expect(done.attempts.map(\.outcome) == [.kept] && done.state == .finished)
        #expect(done.confirmed?.holds == false && done.confirmed?.best.typical == 90 && done.note.contains("attempt"))
    }

    @Test func anAttemptGetsNoMoreThanTheTimeThatIsLeft() async throws {
        let project = try Project()
        let limits = try await offMain { () -> [TimeInterval] in
            let runner = ExperimentRunner()
            var ready = try runner.prepare(self.plan(attempts: 3), folder: project.root.path, directory: project.copies).get()
            ready.spend.seconds = 50 * 60
            var limits: [TimeInterval] = []
            _ = runner.run(ready, agent: { _, _, _, runner in
                limits.append(runner.attemptLimit)
                return .init(text: "Nothing")
            }, update: { _ in })
            return limits + [runner.attemptLimit]
        }
        #expect(limits.count == 4 && limits[0] == 600 && limits[1] < 600 && limits[2] <= limits[1] && limits[3] == ExperimentRunner.attemptLimit)
        let hour = plan(attempts: 1)
        #expect(ExperimentRunner.limit(1800, ExperimentSpend(), hour) == 1800, "never longer than one may take")
        #expect(ExperimentRunner.limit(1800, ExperimentSpend(seconds: 3599), hour) == ExperimentRunner.shortestAttempt)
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
