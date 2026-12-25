import Foundation
import Testing
@testable import Ghostty

/// What a finished run leaves, and when its tab may close.
struct RunResultsTests {
    private var run: ScheduledRun {
        ScheduledRun(task: UUID(), name: "Scout", date: Date(timeIntervalSince1970: 1_798_000_000), why: "09:00", state: .finished,
                     branch: "agents/scout", folder: "/tmp/project")
    }
    private let ending = RunResults.Ending(agent: "Claude Code", transcript: nil, resume: "claude --resume x",
                                           screen: "$ make\n```\nok\n\n   \n")

    @Test func theFileHoldsTheAnswerAndTheWholeTerminal() {
        let text = RunResults.text(run, ending, answer: "It builds now.\n\nTwo lines.")
        #expect(text.hasPrefix("# Scout: 09:00\n"))
        #expect(text.contains("- Branch: agents/scout") && text.contains("- Folder: /tmp/project"))
        #expect(text.contains("`claude --resume x`"))
        #expect(text.contains("## Its answer\n\nIt builds now.\n\nTwo lines."))
        // Its own fence doesn't end ours, and the blank rows at the end are gone.
        #expect(text.hasSuffix("````text\n$ make\n```\nok\n````\n"))
    }

    @Test func aRunIsSavedForYouOnlyAndFoundAgain() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let run = run
        #expect(RunResults.save(run, ending, in: root))
        // Saved again when the tab closes: the same file.
        #expect(RunResults.save(run, ending, in: root))
        let file = RunResults.file(for: run, in: root)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).count == 1)
    }

    @Test func aFileThatCantBeWrittenIsSaid() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runs-\(UUID().uuidString)")
        try Data().write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!RunResults.save(run, ending, in: root))
    }

    @Test func onlyATabNobodyNeedsCloses() {
        let free = RunResults.Tab(idle: true, takenOver: false, onShow: false, split: false, needed: false, running: false)
        #expect(free.mayClose)
        for change: (inout RunResults.Tab) -> Void in [{ $0.idle = false }, { $0.takenOver = true }, { $0.onShow = true },
                                                       { $0.split = true }, { $0.needed = true }, { $0.running = true }] {
            var tab = free
            change(&tab)
            #expect(!tab.mayClose)
        }
    }

    @Test func aCommandLeftRunningIsNoticedAndAToolServerIsNot() {
        let start = Date(timeIntervalSince1970: 1000)
        func process(_ pid: Int32, under parent: Int32, _ name: String, after: TimeInterval) -> ProcessProbe.BSDInfo {
            .init(pid: pid, ppid: parent, name: name, start: start.addingTimeInterval(after))
        }
        let calm = [process(10, under: 1, "claude", after: 0), process(11, under: 10, "node", after: 3),
                    process(12, under: 10, "caffeinate", after: 200), process(13, under: 1, "make", after: 300)]
        #expect(!RunResults.isRunningSomething(agent: 10, processes: calm))
        let busy = calm + [process(14, under: 10, "zsh", after: 90), process(15, under: 14, "make", after: 90)]
        #expect(RunResults.isRunningSomething(agent: 10, processes: busy))
    }

    @Test func aRunComesBackOnlyWithARealSession() {
        var run = run
        #expect(run.resumeLine == nil)
        run.kind = "claude"
        run.session = "x; rm -rf ~"
        #expect(run.resumeLine == nil)
        run.session = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        #expect(run.resumeLine == " claude --resume 6F9619FF-8B86-D011-B42D-00C04FC964FF\n")
    }

    @Test func aRunFromBeforeStillReads() throws {
        let data = try JSONEncoder().encode(run)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("saved") && !text.contains("session"))
        #expect(try JSONDecoder().decode(ScheduledRun.self, from: data).saved == nil)
    }
}
