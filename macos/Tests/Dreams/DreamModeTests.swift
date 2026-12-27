import Foundation
import Testing
@testable import Ghostty

@MainActor
struct DreamModeTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: 1)) ?? Date()
    }

    @Test func aNightsDreamWaitsForItsHourAndForQuiet() {
        var project = DreamProject(root: "/p", nightlySince: at(10, 15), hour: 2)
        func due(_ now: Date, idle: TimeInterval = 600, lowPower: Bool = false) -> Bool { project.isDue(now: now, idle: idle, lowPower: lowPower, calendar: calendar) }
        #expect(!due(at(10, 16)), "turned on in the afternoon, it waits for the night")
        #expect(!due(at(11, 1)))
        #expect(due(at(11, 2)) && !due(at(11, 2), idle: 10) && !due(at(11, 2), lowPower: true))
        #expect(due(at(11, 9)), "the Mac slept through its hour")
        project.dreams = [DreamRecord(date: at(11, 9))]
        #expect(!due(at(11, 23)) && due(at(12, 2)))
        project.nightlySince = nil
        #expect(!due(at(13, 2)))
    }

    @Test func aClockThatWasWrongDoesntStopTheNights() {
        var project = DreamProject(root: "/p", nightlySince: at(1, 12), dreams: [DreamRecord(date: at(5, 3)), DreamRecord(date: at(30, 3))], lookedUntil: at(30, 3))
        #expect(project.isDue(now: at(6, 3), idle: 600, lowPower: false, calendar: calendar), "the one from the future doesn't count")
        project.dreams.append(DreamRecord(date: at(6, 3)))
        #expect(!project.isDue(now: at(6, 4), idle: 600, lowPower: false, calendar: calendar))
        #expect(project.since(at(6, 3)) == at(6, 3).addingTimeInterval(-DreamMoments.lately) && project.since(at(31, 3)) == at(30, 3))
        project.hour = 99
        #expect(!project.isDue(now: at(20, 3), idle: 600, lowPower: false, calendar: calendar))
    }

    @Test func theNightTheClocksChangeHasOneDream() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        for (month, day) in [(3, 14), (11, 7)] {
            let midnight = try #require(calendar.date(from: DateComponents(year: 2027, month: month, day: day)))
            var project = DreamProject(root: "/p", nightlySince: midnight.addingTimeInterval(-86_400 / 2)), dreamt = 0
            for step in 0..<(20 * 12) {
                let now = midnight.addingTimeInterval(Double(step) * 300)
                guard project.isDue(now: now, idle: 600, lowPower: false, calendar: calendar) else { continue }
                project.dreams.append(DreamRecord(date: now))
                dreamt += 1
            }
            #expect(dreamt == 1, "month \(month)")
        }
    }

    @Test func aRequestInOtherWordsIsTheSameHabit() {
        var project = DreamProject(root: "/p")
        func ask(_ text: String, _ times: Int, _ kind: DreamMoment.Kind = .repeated) -> DreamMoment { DreamMoment(id: "", kind: kind, text: text, times: times, date: Date(), key: text) }
        project.take(.init(shown: [ask("write the release notes from merged pull requests", 4)]), record: DreamRecord(), until: Date())
        let again = ask("please write the release notes from merged pull requests", 5)
        #expect(project.fresh([again]).isEmpty, "no model is asked about it again")
        #expect(project.fresh([ask("please write the release notes from merged pull requests", 7)]).count == 1)
        #expect(project.fresh([ask("translate every string into German and French", 4), ask("write the release notes from merged pull requests", 4, .routine)]).count == 2)
        project.take(.init(shown: [again]), record: DreamRecord(), until: Date())
        #expect(project.seen == ["repeated " + again.key: 5], "it's kept once, however it's worded")
    }

    @Test func whatIsKeptDoesntGrowForEver() {
        var project = DreamProject(root: "/p", ideas: [idea("A", .accepted)])
        project.ideas[0].accepted = at(1, 0)
        let id = project.ideas[0].id
        for night in 0..<120 {
            let date = at(2, 0).addingTimeInterval(Double(night) * 86_400)
            project.take(.init(again: [id: [DreamMoment(id: "m1", kind: .correction, text: "\(night)", date: date)]], counted: [id: project.ideas[0].proof]), record: DreamRecord(date: date), until: date)
        }
        #expect(project.dreams.count == 100 && project.ideas[0].again.count == 20 && project.ideas[0].again.last?.text == "119" && project.ideas[0].proof.since == 120)
    }

    private func idea(_ title: String, _ state: DreamIdea.State = .new, found: Date = Date(timeIntervalSince1970: 0)) -> DreamIdea {
        DreamIdea(kind: .rule, title: title, why: "", name: "n", text: title, moments: [], state: state, found: found)
    }

    @Test func aDreamCountsForAcceptedIdeasAndAFailedOneForNone() {
        var project = DreamProject(root: "/p", ideas: [idea("A", .accepted), idea("B", .accepted), idea("C")])
        for index in 0..<2 { project.ideas[index].accepted = at(1, 0) }
        let moment = DreamMoment(id: "m1", kind: .correction, text: "again", date: Date())
        let sessions = (1...5).map { DreamWork(session: "\($0)", agent: "claude", folder: "/p", last: at($0 + 1, 0), prompts: [.init(text: "Go", date: at($0 + 1, 0))]) }
        let counted = project.recount(sessions, until: at(4, 5))
        #expect(counted.count == 2 && counted[project.ideas[0].id]?.sinceSessions == 3)
        project.take(.init(new: [idea("c"), idea("D")], again: [project.ideas[0].id: [moment]], counted: counted), record: DreamRecord(date: at(4, 5)), until: at(4, 5))
        #expect(project.ideas.map(\.title) == ["A", "B", "C", "D"] && project.ideas.map(\.proof.sinceSessions) == [3, 3, 0, 0])
        #expect(project.ideas[0].again == [moment] && project.ideas[0].proof.since == 1 && project.lookedUntil == at(4, 5))
        project.take(.init(counted: project.recount(sessions, until: at(9, 1))), record: DreamRecord(date: at(9, 1), problem: "No network"), until: at(9, 1))
        #expect(project.ideas[0].proof.sinceSessions == 3 && project.lookedUntil == at(4, 5), "what a failed dream read is read again")
        project.take(.init(counted: project.recount(sessions, until: at(9, 1))), record: DreamRecord(date: at(9, 1)), until: at(9, 1))
        #expect(project.ideas[0].proof.sinceSessions == 5, "each session counts once")
    }

    @Test func aHabitIsOnlyNewsAgainOnceItHasGrown() {
        var project = DreamProject(root: "/p")
        func habit(_ times: Int) -> DreamMoment { DreamMoment(id: "", kind: .waiting, text: "w", times: times, date: Date(), key: "waiting") }
        #expect(project.fresh([habit(10)]).count == 1)
        project.take(.init(shown: [habit(10)]), record: DreamRecord(), until: Date())
        #expect(project.fresh([habit(12)]).isEmpty && project.fresh([habit(15)]).count == 1)
        #expect(project.fresh([DreamMoment(id: "", kind: .correction, text: "no", date: Date())]).count == 1)
    }

    @Test func theNewestDreamsFirstIdeaIsTheOneThing() {
        var project = DreamProject(root: "/p")
        project.take(.init(new: [idea("Old")]), record: DreamRecord(date: at(1, 1)), until: at(1, 1))
        project.take(.init(new: [idea("First"), idea("Second")]), record: DreamRecord(date: at(2, 1)), until: at(2, 1))
        #expect(project.waiting.map(\.title) == ["First", "Second", "Old"])
    }

    /// A project with one saved session that holds a correction, and a stand-in for the model.
    private func withLab(_ thought: DreamMode.Thought, session: Bool = true, think: DreamMode.Think? = nil,
                         _ work: (DreamMode, _ root: String, _ asked: () -> [String], _ again: () -> DreamMode) async throws -> Void) async throws {
        final class Asked: @unchecked Sendable { var prompts: [String] = [] }
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("dream-\(UUID().uuidString)")
        let root = home.appendingPathComponent("shop"), sessions = home.appendingPathComponent("projects/x")
        for folder in [root, sessions] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: home) }
        if session {
            let stamp = Date().formatted(.iso8601)
            let lines = [#"{"type":"assistant","cwd":"\#(root.path)","timestamp":"\#(stamp)","message":{"content":[{"type":"text","text":"I used npm."}]}}"#,
                         #"{"type":"user","cwd":"\#(root.path)","timestamp":"\#(stamp)","message":{"content":"No, always use pnpm"}}"#]
            try lines.joined(separator: "\n").write(to: sessions.appendingPathComponent("s.jsonl"), atomically: true, encoding: .utf8)
        }
        let asked = Asked()
        func lab() -> DreamMode {
            DreamMode(store: home.appendingPathComponent("store"), roots: SessionSearchRoots(claude: home.appendingPathComponent("projects"), codex: nil)) { thinker, question, run in
                asked.prompts.append(question.body)
                return await think?(thinker, question, run) ?? thought
            }
        }
        try await work(lab(), root.path, { asked.prompts }, lab)
    }

    private func finish(_ lab: DreamMode) async throws {
        for _ in 0..<4800 where lab.dreaming != nil { try await Task.sleep(nanoseconds: 25_000_000) }
        try #require(lab.dreaming == nil)
    }

    private let good = Data(#"{"ideas":[{"kind":"rule","title":"Use pnpm","why":"w","name":"use-pnpm","text":"Use pnpm.","moments":["m1"]}],"again":[]}"#.utf8)

    @Test func aDreamBecomesAnIdeaYouAcceptAndTakeBack() async throws {
        try await withLab(.init(json: good, dollars: 0.02)) { lab, root, asked, again in
            lab.dream(root)
            try await finish(lab)
            let idea = try #require(lab.project(root)?.ideas.first)
            #expect(asked().count == 1 && asked()[0].contains("No, always use pnpm") && lab.project(root)?.dreams.last?.dollars == 0.02)
            let later = again()
            later.load()
            #expect(later.project(root) == lab.project(root), "it's all there after a restart")
            let file = root + "/CLAUDE.md"
            #expect(!FileManager.default.fileExists(atPath: file), "an idea changes nothing by itself")
            lab.accept(idea, text: "Use pnpm, never npm.", in: root)
            for _ in 0..<4800 where lab.project(root)?.ideas.first?.state != .accepted { try await Task.sleep(nanoseconds: 25_000_000) }
            #expect(try String(contentsOfFile: file, encoding: .utf8) == "- Use pnpm, never npm.\n")
            // Nothing new since: no model is asked, and nothing is counted against the idea.
            lab.dream(root)
            try await finish(lab)
            #expect(asked().count == 1 && lab.project(root)?.dreams.last?.moments == 0 && lab.project(root)?.ideas.first?.proof.before == 1)
            lab.undo(try #require(lab.project(root)?.ideas.first), in: root)
            #expect(!FileManager.default.fileExists(atPath: file) && lab.project(root)?.ideas.first?.state == .new)
        }
    }

    @Test func aProjectWithoutSessionsAsksNobody() async throws {
        try await withLab(.init(json: good), session: false) { lab, root, asked, _ in
            lab.dream(root)
            try await finish(lab)
            #expect(asked().isEmpty && lab.problem == nil && lab.project(root)?.ideas.isEmpty == true)
        }
    }

    @Test func anAnswerThatCantBeReadIsSaidAndTriedAgain() async throws {
        try await withLab(.init(json: Data("{}".utf8))) { lab, root, asked, _ in
            lab.dream(root)
            try await finish(lab)
            #expect(lab.problem != nil && lab.project(root)?.lookedUntil == nil)
            lab.dream(root)
            try await finish(lab)
            #expect(asked().count == 2)
        }
    }

    @Test func stopTakesEffectAtOnceAndALateAnswerIsDropped() async throws {
        try await withLab(.init(json: good)) { lab, root, asked, _ in
            lab.dream(root)
            lab.stop()
            #expect(lab.dreaming == nil && lab.problem == "Stopped." && lab.project(root)?.dreams.count == 1)
            lab.stop()
            // The next one can start right away, and only it counts.
            lab.dream(root)
            try await finish(lab)
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(lab.project(root)?.dreams.count == 2 && lab.project(root)?.ideas.count == 1 && asked().count == 1)
        }
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<4800 where !done() { try await Task.sleep(nanoseconds: 25_000_000) }
        try #require(done())
    }

    @Test func thePageShowsHowYouWorkWithoutAskingAModel() async throws {
        try await withLab(.init(json: good)) { lab, root, asked, _ in
            lab.look(root)
            try await wait { lab.reports[root] != nil }
            #expect(asked().isEmpty && lab.reports[root]?.sessions == 1 && lab.projects.isEmpty)
            #expect(lab.reports[root]?.projects.isEmpty == true, "a temporary folder isn't offered as a project")
        }
    }

    @Test func anIdeaThatDidntHelpGetsBetterWordsYouApprove() async throws {
        try await withLab(.init(json: Data(#"{"ideas":[{"kind":"rule","title":"Use pnpm","why":"w","name":"use-pnpm","text":"Use pnpm.","tool":"none","moments":["m1"]}],"again":[],"text":"Run pnpm add, never npm install."}"#.utf8))) { lab, root, asked, _ in
            lab.dream(root)
            try await finish(lab)
            lab.accept(try #require(lab.project(root)?.ideas.first), text: "Use pnpm.", in: root)
            try await wait { lab.project(root)?.ideas.first?.state == .accepted }
            let file = root + "/CLAUDE.md"
            lab.askForRewrite(try #require(lab.project(root)?.ideas.first), in: root)
            try await wait { lab.project(root)?.ideas.first?.rewrite != nil }
            #expect(asked().count == 2 && asked()[1].contains("Use pnpm.") && lab.rewriting == nil)
            #expect(try String(contentsOfFile: file, encoding: .utf8) == "- Use pnpm.\n", "nothing changes until you say so")
            lab.acceptRewrite(try #require(lab.project(root)?.ideas.first), text: "Run pnpm add, never npm install.", in: root)
            try await wait { lab.project(root)?.ideas.first?.rewrite == nil }
            #expect(try String(contentsOfFile: file, encoding: .utf8) == "- Run pnpm add, never npm install.\n")
            #expect(lab.project(root)?.ideas.first?.text == "Run pnpm add, never npm install.")
        }
    }

    @Test func turningItOffForgetsWhatWasReadAboutYou() async throws {
        try await withLab(.init(json: good)) { lab, root, _, again in
            lab.dream(root)
            try await finish(lab)
            let home = URL(fileURLWithPath: root).deletingLastPathComponent(), kept = home.appendingPathComponent("store/sessions/v2.json").path
            #expect(FileManager.default.fileExists(atPath: kept))
            lab.turnedOff()
            try await wait { !FileManager.default.fileExists(atPath: kept) }
            let later = again()
            later.load()
            #expect(later.project(root)?.ideas.count == 1, "your ideas stay")
        }
    }

    /// A stand-in that thinks until it's stopped, like a program that's asked.
    private final class Slow: @unchecked Sendable {
        private let lock = NSLock()
        private var (begun, ended) = (0, 0)
        var counts: [Int] { lock.withLock { [begun, ended] } }

        func think(_ run: HeadlessAgent.Run) async -> DreamMode.Thought {
            lock.withLock { begun += 1 }
            while !run.isStopped { try? await Task.sleep(nanoseconds: 10_000_000) }
            lock.withLock { ended += 1 }
            return DreamMode.Thought(problem: "Stopped.")
        }
    }

    @Test func quittingInTheMiddleOfADreamLeavesTheNightToBeDreamt() async throws {
        let slow = Slow()
        let think: DreamMode.Think = { _, _, run in await slow.think(run) }
        try await withLab(.init(json: good), think: think) { lab, root, _, again in
            lab.setNightly(true, hour: 0, for: root)
            lab.dream(root)
            try await wait { slow.counts == [1, 0] }
            lab.quitting()
            try await wait { slow.counts == [1, 1] }
            try await Task.sleep(nanoseconds: 100_000_000)
            let later = again()
            later.load()
            #expect(later.project(root)?.dreams.isEmpty == true && later.project(root)?.nightlySince != nil)
        }
    }

    @Test func quittingStopsTheSearchForBetterWords() async throws {
        let slow = Slow()
        let answer = DreamMode.Thought(json: good)
        let think: DreamMode.Think = { _, question, run in
            question.schema == DreamAnswer.rewritingSchema ? await slow.think(run) : answer
        }
        try await withLab(answer, think: think) { lab, root, _, _ in
            lab.dream(root)
            try await finish(lab)
            lab.accept(try #require(lab.project(root)?.ideas.first), text: "Use pnpm.", in: root)
            try await wait { lab.project(root)?.ideas.first?.state == .accepted }
            lab.askForRewrite(try #require(lab.project(root)?.ideas.first), in: root)
            try await wait { slow.counts == [1, 0] }
            lab.quitting()
            try await wait { slow.counts == [1, 1] }
            #expect(lab.project(root)?.ideas.first?.rewrite == nil)
        }
    }

    // MARK: Clicks at awkward times

    private let skill = Data(#"{"ideas":[{"kind":"skill","title":"Use pnpm","why":"w","name":"use-pnpm","text":"Use pnpm.","moments":["m1"]}],"again":[]}"#.utf8)

    @Test func aSecondClickSavesNothingTwice() async throws {
        try await withLab(.init(json: skill)) { lab, root, _, _ in
            lab.dream(root)
            try await finish(lab)
            let idea = try #require(lab.project(root)?.ideas.first)
            #expect((0..<3).map { _ in lab.accept(idea, text: "Use pnpm.", in: root) } == [true, false, false], "only the first click saves")
            lab.undo(idea, in: root)
            try await wait { lab.project(root)?.ideas.first?.state == .accepted }
            #expect(!lab.accept(idea, text: "Use pnpm.", in: root), "nor does one after it was saved")
            #expect(try FileManager.default.contentsOfDirectory(atPath: root + "/.claude/skills") == ["use-pnpm"] && lab.problem == nil)
            // The view may still hold the idea as it was before it was saved.
            lab.undo(idea, in: root)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root + "/.claude/skills").isEmpty)
        }
    }

    @Test func turnedOffWhileItSavesItLeavesNothingBehind() async throws {
        try await withLab(.init(json: skill)) { lab, root, _, again in
            lab.dream(root)
            try await finish(lab)
            let before = try #require(lab.project(root))
            lab.accept(try #require(before.ideas.first), text: "Use pnpm.", in: root)
            lab.turnedOff()
            try await Task.sleep(nanoseconds: 500_000_000)
            // On a busy Mac the save may still be taking its file back.
            try await wait { !FileManager.default.fileExists(atPath: root + "/.claude/skills/use-pnpm") }
            #expect(!FileManager.default.fileExists(atPath: root + "/.claude/skills/use-pnpm"))
            let later = again()
            later.load()
            #expect(later.projects == [before], "no second, empty project hides the first")
        }
    }

    @Test func aSaveThatFailsIsSaidAndCanBeTriedAgain() async throws {
        try await withLab(.init(json: good)) { lab, root, _, _ in
            lab.dream(root)
            try await finish(lab)
            let idea = try #require(lab.project(root)?.ideas.first), file = root + "/CLAUDE.md"
            try "- Use pnpm.\n".write(toFile: file, atomically: true, encoding: .utf8)
            lab.accept(idea, text: "Use pnpm.", in: root)
            try await wait { lab.problem != nil }
            #expect(lab.project(root)?.ideas.first?.state == .new)
            try await Task.sleep(nanoseconds: 50_000_000)
            lab.accept(idea, text: "Use pnpm, never npm.", in: root)
            try await wait { lab.project(root)?.ideas.first?.state == .accepted }
            #expect(lab.problem == nil)
        }
    }

    @Test func aDamagedFileDoesntHideTheOthers() async throws {
        try await withLab(.init(json: good)) { lab, root, _, again in
            lab.dream(root)
            try await finish(lab)
            let store = URL(fileURLWithPath: root).deletingLastPathComponent().appendingPathComponent("store")
            for (name, text) in [("a", ""), ("b", "{\"root\":7}"), ("c", "[]")] { try text.write(to: store.appendingPathComponent(name + ".json"), atomically: true, encoding: .utf8) }
            let later = again()
            later.load()
            #expect(later.projects == lab.projects && later.projects.count == 1)
            let file = store.appendingPathComponent("\(later.projects[0].id.uuidString).json").path
            #expect((try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            try FileManager.default.removeItem(at: store)
            later.load()
            #expect(later.projects.isEmpty)
        }
    }
}
