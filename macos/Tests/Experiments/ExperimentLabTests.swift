import Foundation
import Testing
@testable import Ghostty

/// The whole way through the Lab, with a script in Claude Code's place. It writes to the test
/// home, so it only runs where one is set.
@MainActor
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
        setenv("TELLURION_TEST_CHAT", tool.path, 1)
        defer { unsetenv("TELLURION_TEST_CHAT") }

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
        #expect(record.restored.run?.state == .stopped)
    }
}
