import Foundation
import Testing
@testable import Ghostty

struct ExperimentCoreTests {
    private func plan(better: ExperimentPlan.Better = .lower, mayChange: [String] = ["src"]) -> ExperimentPlan {
        ExperimentPlan(goal: "Load faster", number: "Load time", better: better, measure: "./time.sh", mayChange: mayChange)
    }

    private func number(_ samples: Double...) throws -> ExperimentNumber { try #require(ExperimentNumber(samples)) }

    @Test func aPlanIsReadOutOfTheReply() throws {
        let reply = """
        Here's what I'd do.
        ```experiment
        {"goal":"Load faster","number":"Load time","unit":"ms","better":"lower","measure":"./time.sh",
         "guards":[{"name":"Tests","command":"npm test"}],"mayChange":["src"],"attempts":5000,"dollars":4}
        ```
        """
        let found = ExperimentPlan.find(in: reply)
        #expect(found.text == "Here's what I'd do.")
        let plan = try #require(found.plan).get()
        #expect(plan.unit == "ms" && plan.guards.first?.command == "npm test" && plan.dollars == 4)
        #expect(plan.attempts == ExperimentPlan.mostAttempts && plan.minutes == 60)
    }

    @Test func aHalfWrittenPlanIsHidden() {
        let found = ExperimentPlan.find(in: "One moment.\n```experiment\n{\"goal\":")
        #expect(found.text == "One moment." && found.plan == nil)
        #expect(ExperimentPlan.find(in: "No plan yet.").plan == nil)
    }

    @Test(arguments: [
        #"{"number":"n","better":"lower","measure":"x","mayChange":["src"]}"#,
        #"{"goal":"g","number":"n","better":"sideways","measure":"x","mayChange":["src"]}"#,
        #"{"goal":"g","number":"n","better":"lower","measure":"x\nrm y","mayChange":["src"]}"#,
        #"{"goal":"g","number":"n","better":"lower","measure":"x","mayChange":[]}"#,
        #"{"goal":"g","number":"n","better":"lower","measure":"x","mayChange":["../other"]}"#,
        #"{"goal":"g","number":"n","better":"lower","measure":"x","mayChange":["/etc"]}"#,
        "not json",
    ])
    func aPlanThatCantBeUsedIsRefused(_ json: String) {
        #expect(throws: ExperimentPlan.Problem.self) { try ExperimentPlan.read(Data(json.utf8)).get() }
    }

    @Test func onlyAgreedFilesMayChange() {
        #expect(plan().offLimits(["src/a.js", "src2/b.js", "test/a.js"]) == ["src2/b.js", "test/a.js"])
        #expect(plan(mayChange: ["."]).offLimits(["any/file", ".git/config"]) == [".git/config"])
        #expect(plan(mayChange: ["./src/"]).offLimits(["src/a.js"]).isEmpty)
    }

    @Test(arguments: [("412\n", 412), ("a 1\nb 2\nmedian 41.5 ms\n\n", 41.5), ("total: 1,204 KB", 1204), ("-3e2", -300), (".5", 0.5)])
    func theLastLinesNumberIsRead(_ output: String, _ expected: Double) {
        #expect(ExperimentNumber.read(output) == expected)
    }

    @Test(arguments: ["", "done", "3 of 5", "10 ms 20 ms", "v1.2.3"])
    func anUnclearNumberIsNotGuessed(_ output: String) {
        #expect(ExperimentNumber.read(output) == nil)
    }

    @Test func aGainHasToBeLargerThanTheWobble() throws {
        let best = try number(100, 104, 96)
        #expect(best.typical == 100 && best.wobble == 4 && best.isSteady)
        #expect(try !number(97, 97, 97).beats(best, .lower))
        #expect(try number(90, 91, 92).beats(best, .lower))
        #expect(try !number(90, 91, 92).beats(best, .higher))
        #expect(try number(99).beats(number(100), .lower))
        #expect(try !number(100).beats(number(100), .lower))
        #expect(try !number(50, 100, 150).isSteady)
        #expect(ExperimentNumber([.nan]) == nil && ExperimentNumber([]) == nil)
    }

    @Test func theVerdictComesFromFacts() throws {
        let best = try number(100), good = try number(50)
        func judge(_ changed: [String], broken: String? = nil, _ value: ExperimentNumber?) -> ExperimentAttempt.Outcome {
            ExperimentAttempt.judge(plan(), changed: changed, brokenGuard: broken, number: value, best: best).outcome
        }
        #expect(judge(["src/a.js"], good) == .kept)
        #expect(judge(["src/a.js", "time.sh"], good) == .dropped)
        #expect(judge(["src/a.js"], broken: "Tests", good) == .dropped)
        #expect(judge([], good) == .dropped)
        #expect(judge(["src/a.js"], nil) == .failed)
        #expect(judge(["src/a.js"], best) == .dropped)
    }

    @Test func theLimitsStopTheNextAttempt() {
        var plan = plan()
        plan.dollars = 2
        #expect(ExperimentSpend().reached(plan) == nil)
        #expect(ExperimentSpend(attempts: 10).reached(plan) != nil)
        #expect(ExperimentSpend(seconds: 3600).reached(plan) != nil)
        #expect(ExperimentSpend(dollars: 2).reached(plan) != nil)
    }
}
