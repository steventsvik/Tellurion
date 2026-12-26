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

    @Test(arguments: ["1_000", "0x1F", "12:30", "1.204,5", "41,5 ms", "NaN", "inf", "1e999", "1e300", "-", "5x3"])
    func aNumberWrittenInAnotherWayIsNotHalfRead(_ output: String) {
        #expect(ExperimentNumber.read(output) == nil)
    }

    @Test(arguments: [("0", 0), ("-0.5 ms", -0.5), ("\u{1B}[32m12 ms\u{1B}[0m\u{7}\n", 12), ("10%\r100%\r7 ms", 7), ("took 12.", 12)])
    func colorsAndProgressDontGetInTheWay(_ output: String, _ expected: Double) {
        #expect(ExperimentNumber.read(output) == expected)
    }

    @Test func aLineTooLongToBeAnAnswerIsNotRead() {
        #expect(ExperimentNumber.read(String(repeating: "x", count: 995) + " 123456") == nil)
        #expect(ExperimentNumber.read(String(repeating: "junk\n", count: 50_000) + "8") == 8)
    }

    @Test func aKeptNumberWithoutSamplesIsRefused() throws {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ExperimentNumber.self, from: Data(#"{"samples":[]}"#.utf8)) }
        let number = try number(3, 1, 2)
        #expect(try JSONDecoder().decode(ExperimentNumber.self, from: JSONEncoder().encode(number)) == number)
    }

    @Test func zeroAndNegativeNumbersAreCompared() throws {
        #expect(try number(-5).beats(number(0), .lower) && !number(-5).beats(number(0), .higher))
        #expect(try number(-3).beats(number(-5), .higher) && number(0).isSteady)
        #expect(try number(5).change(from: number(0)) == nil)
        #expect(try number(-6).change(from: number(-5)) == -0.2)
        let worse = try ExperimentAttempt.judge(plan(), changed: ["src/a"], brokenGuard: nil, number: number(120), best: number(100))
        #expect(worse.outcome == .dropped && worse.reason.contains("Worse"))
    }

    private func written(_ extra: String) throws -> ExperimentPlan {
        try ExperimentPlan.read(Data(#"{"goal":"g","number":"n","better":"lower","measure":"x","mayChange":["src"]\#(extra)}"#.utf8)).get()
    }

    @Test func onlyTheUserCanTakeTheSpendingLimitAway() throws {
        for extra in ["", #","dollars":null"#, #","dollars":0"#, #","dollars":-3"#] {
            #expect(try written(extra).dollars == ExperimentPlan.usualDollars)
        }
        #expect(try written(#","dollars":0.001"#).dollars == 0.1)
        #expect(try written(#","dollars":1e9"#).dollars == 1000)
        #expect(try written(#","attempts":-1,"minutes":0"#).attempts == 1)
        #expect(ExperimentFormat.dollars(5) == "$5" && ExperimentFormat.dollars(0.5) == "$0.50")
    }

    @Test func theLastCentIsNotWorthAnAttempt() {
        var plan = plan()
        plan.dollars = 1
        #expect(ExperimentSpend(dollars: 0.995).reached(plan) != nil && ExperimentSpend(dollars: 0.98).reached(plan) == nil)
        #expect(ExperimentSpend(seconds: 1e300).minutes == 1_000_000 && ExperimentSpend(seconds: -5).minutes == 0)
    }

    /// Two guards of one name would be shown as one, with the second's command never seen.
    @Test func everyCommandHasANameOfItsOwn() {
        #expect(throws: ExperimentPlan.Problem.self) {
            try written(#","guards":[{"name":"Tests","command":"npm test"},{"name":" Tests ","command":"rm -rf x"}]"#)
        }
    }

    @Test func aCommandCantHideAnythingFromTheCard() {
        for hidden in ["a\u{202E}b", "a\u{200B}b", "a\u{1B}[8mb", "a\u{2028}b", "a\\nb".replacingOccurrences(of: "\\n", with: "\n")] {
            #expect(throws: ExperimentPlan.Problem.self) { try written(#","guards":[{"name":"T","command":\#(Self.json(hidden))}]"#) }
            #expect(!ExperimentPlan.isInside("src/" + hidden))
        }
    }

    private static func json(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @Test func aPlanThatWasCutOffIsSaidOnceTheReplyIsWhole() {
        let found = ExperimentPlan.find(in: "Here.\n```experiment\n{\"goal\":", whole: true)
        #expect(found.text == "Here." && found.plan == .failure(.init(message: "The plan was cut off.")))
        #expect(ExperimentPlan.find(in: "No plan yet.", whole: true).plan == nil)
    }

    @Test func anAgentsOwnSettingsHaveToBeAgreedToByName() {
        #expect(plan(mayChange: ["."]).offLimits([".claude/settings.json", "app/.claude/hooks/a.sh", "a"]) == [".claude/settings.json", "app/.claude/hooks/a.sh"])
        #expect(plan(mayChange: [".claude/skills"]).offLimits([".claude/skills/a.md", ".claude/settings.json"]) == [".claude/settings.json"])
    }

    @Test func aMeasuringScriptThatMayBeChangedIsPointedOut() {
        var plan = plan(mayChange: ["."])
        plan.guards = [.init(name: "Tests", command: "node --test 'test/all.js' && npm test --silent")]
        #expect(plan.exposed == ["time.sh", "test/all.js"])
        plan.mayChange = ["src"]
        #expect(plan.exposed.isEmpty)
    }

    @Test func whatAnAgentSaysIsOnePlainLine() {
        #expect(ExperimentRunner.idea("One.\r\n\r\nTwo\u{0} \u{1B}[31mred\u{202E}\nthree") == "Two red three")
        #expect(ExperimentRunner.idea(" \n\n ") == "No description")
        #expect(ExperimentRunner.idea(String(repeating: "a", count: 5000)).count == 300)
    }
}
