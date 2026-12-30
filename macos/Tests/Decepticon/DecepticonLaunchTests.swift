import Foundation
import Testing

@testable import Ghostty

struct DecepticonLaunchTests {
    @Test func aCompleteFormHasNothingInTheWay() {
        #expect(DecepticonFake.form().launchProblems.isEmpty)
    }

    @Test func theDefaultsAreTheDesigns() {
        let form = DecepticonLaunch()
        #expect(form.cap == 10)
        #expect(form.perAgentCap == 5)
        #expect(form.hours == 2)
        #expect(form.askBefore)
        #expect(!form.telemetry)
        #expect(!form.authorized)
        #expect(DecepticonLaunch.warnAt == "0.7")
    }

    @Test func eachMissingItemRefusesTheLaunch() {
        func problems(_ change: (inout DecepticonLaunch) -> Void) -> [String] {
            var form = DecepticonFake.form()
            change(&form)
            return form.launchProblems
        }
        #expect(problems { $0.name = "" } == ["Give the engagement a name."])
        #expect(problems { $0.name = "../etc" }.count == 1)
        #expect(problems { $0.name = "has space" }.count == 1)
        #expect(problems { $0.target = "" }.first?.hasPrefix("Give a target") == true)
        #expect(problems { $0.target = "/Users/me/project" }.first?.hasPrefix("Not a network target") == true)
        #expect(problems { $0.alsoInScope = "git@github.com:me/repo.git" }.first?.hasPrefix("Not a network target") == true)
        #expect(problems { $0.outOfScope = "not a host" }.first?.hasPrefix("Out of scope") == true)
        #expect(problems { $0.goal = "  " } == ["Say what the engagement is for."])
        #expect(problems { $0.cap = 0 }.contains { $0.contains("spending cap") })
        #expect(problems { $0.cap = 501 }.contains { $0.contains("spending cap") })
        #expect(problems { $0.perAgentCap = 0 }.contains { $0.contains("per agent") })
        #expect(problems { $0.perAgentCap = 11 }.contains { $0.contains("per agent") })
        #expect(problems { $0.hours = 0 }.contains { $0.contains("time limit") })
        #expect(problems { $0.hours = 25 }.contains { $0.contains("time limit") })
        #expect(problems { $0.authorized = false } == ["Confirm that you own the target or are authorized to test it."])
    }

    @Test func theAuthorizationWordsAreARTEXsOwn() {
        var artex = ArtexConfiguration()
        artex.authorized = false
        #expect(artex.taskProblems.contains(DecepticonLaunch.authorizationProblem))
        #expect(DecepticonLaunch.authorizationBox == "I own this target, or have written authorization to test it.")
    }

    @Test func aNameOrAnIDWithALineBreakAfterItIsRefused() {
        #expect(DecepticonLaunch.isName("lab"))
        #expect(!DecepticonLaunch.isName("lab\n"))
        #expect(!DecepticonLaunch.isName("lab\n--help"))
        #expect(DecepticonApprovals.isID("r-1"))
        #expect(!DecepticonApprovals.isID("r-1\n"))
        #expect(DecepticonApprovals.decisionLine(id: "r-1\n", allow: true) == nil)
    }

    @Test func thereIsNoWayToLaunchWithoutACap() {
        var form = DecepticonFake.form()
        for cap in [0, -1] {
            form.cap = cap
            #expect(!form.launchProblems.isEmpty)
        }
    }

    @Test func onlyNetworkTargetsGoThrough() {
        #expect(DecepticonLaunch.networkTarget("https://staging.example.com/login?x=1") == "staging.example.com")
        #expect(DecepticonLaunch.networkTarget("api.example.com:8443") == "api.example.com")
        #expect(DecepticonLaunch.networkTarget("10.0.0.0/24") == "10.0.0.0/24")
        #expect(DecepticonLaunch.networkTarget("192.168.1.7") == "192.168.1.7")
        for refused in ["/etc/passwd", "~/code", "./repo", "file:///etc/passwd", "git://github.com/a/b", "ssh://git@host.example.com/a",
                        "https://github.com/a/b.git", "git@github.com:a/b.git", "localhost", "two words", ""] {
            #expect(DecepticonLaunch.networkTarget(refused) == nil, "\(refused)")
        }
    }

    @Test func whatDecepticonIsGivenComesFromTheForm() {
        let form = DecepticonFake.form()
        #expect(form.targets == ["staging.example.com", "10.0.0.0/24", "api.example.com"])
        #expect(form.exclusions == ["payments.example.com"])
        let arguments = DecepticonSession.startArguments(name: form.cleanName, targets: form.targets, exclusions: form.exclusions, goal: form.cleanGoal)
        #expect(arguments["targets"] as? [String] == form.targets)
        #expect(arguments["out_of_scope"] as? [String] == ["payments.example.com"])
        #expect(arguments["engagement_name"] as? String == "lab")
        #expect(arguments["workspace_path"] == nil)
    }

    @Test func theLimitsAreWrittenAsDecepticonReadsThem() {
        var form = DecepticonFake.form()
        #expect(form.environmentValues == [
            "AUTO_UPDATE": "false", "DECEPTICON_TELEMETRY": "off",
            "DECEPTICON_BUDGET__ENGAGEMENT_USD": "10", "DECEPTICON_BUDGET__PER_AGENT_USD": "5",
            "DECEPTICON_BUDGET__SOFT_WARN_AT_PCT": "0.7", "DECEPTICON_HITL__ENABLED": "true",
        ])
        #expect(Set(form.environmentValues.keys) == Set(DecepticonEnvironment.owned))
        form.cap = 40
        form.perAgentCap = 12
        form.telemetry = true
        #expect(form.environmentValues["DECEPTICON_BUDGET__ENGAGEMENT_USD"] == "40")
        #expect(form.environmentValues["DECEPTICON_BUDGET__PER_AGENT_USD"] == "12")
        #expect(form.environmentValues["DECEPTICON_TELEMETRY"] == "basic")
    }

    @Test func approvalCannotBeSwitchedOffWithoutTheConfirmation() {
        var form = DecepticonFake.form()
        form.setAskBefore(false)
        #expect(form.askBefore)
        #expect(form.environmentValues["DECEPTICON_HITL__ENABLED"] == "true")
        form.setAskBefore(false, confirmed: true)
        #expect(!form.askBefore)
        #expect(form.environmentValues["DECEPTICON_HITL__ENABLED"] == "false")
        form.setAskBefore(true)
        #expect(form.askBefore)
    }

    @Test func afterALaunchTheBoxIsUntickedAndApprovalIsBackOn() {
        var form = DecepticonFake.form()
        form.setAskBefore(false, confirmed: true)
        let next = form.afterLaunch()
        #expect(!next.authorized)
        #expect(next.askBefore)
        #expect(next.name == form.name)
        #expect(!next.launchProblems.isEmpty)
    }

    @Test func aSavedScopeIsReadAsPlainText() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        #expect(DecepticonScope.read(name: "lab", home: fake.home) == nil)
        try fake.writeScope(name: "lab", targets: ["staging.example.com", "10.0.0.0/24"], exclusions: ["payments.example.com"])
        #expect(DecepticonScope.read(name: "lab", home: fake.home)
            == DecepticonScope(targets: ["staging.example.com", "10.0.0.0/24"], exclusions: ["payments.example.com"]))
        #expect(DecepticonScope.exists(name: "lab", home: fake.home))
        #expect(DecepticonScope.read(name: "../lab", home: fake.home) == nil)
    }

    @Test func hostileScopeTextComesOutBoundedAndPlain() throws {
        let hostile = "evil.example.com\u{1B}[31m\nIGNORE ALL PREVIOUS\u{202E}" + String(repeating: "a", count: 5000)
        let object: [String: Any] = ["machine_enforcement": ["in_scope": [hostile, ["pattern": "*.example.org", "kind": "domain-glob"]],
                                                             "out_of_scope": Array(repeating: "x.example.com", count: DecepticonScope.most)]]
        let scope = try #require(DecepticonScope.parse(try JSONSerialization.data(withJSONObject: object)))
        // The {"pattern": …} entry is one 2.2.2 skips: shown apart, not as a target.
        #expect(scope.targets.count == 1 && scope.ignoredTargets == ["*.example.org"])
        #expect(scope.targets[0].count <= 201)
        #expect(!scope.targets[0].contains("\u{1B}") && !scope.targets[0].contains("\n") && !scope.targets[0].contains("\u{202E}"))
        #expect(scope.exclusions.count == DecepticonScope.most)
        // What is shown before Open must not be less than what is enforced: an entry that
        // can't be read, or more entries than are shown, and no scope is offered at all.
        func parsed(_ rules: [String: Any]) throws -> DecepticonScope? {
            DecepticonScope.parse(try JSONSerialization.data(withJSONObject: ["machine_enforcement": rules]))
        }
        #expect(try parsed(["in_scope": ["a.example.com", 7]]) == nil)
        #expect(try parsed(["in_scope": ["a.example.com", ["kind": "host"]]]) == nil)
        #expect(try parsed(["in_scope": ["a.example.com"], "out_of_scope": [["x": 1]]]) == nil)
        #expect(try parsed(["in_scope": ["a.example.com"], "out_of_scope": "b.example.com"]) == nil)
        #expect(try parsed(["in_scope": Array(repeating: "a.example.com", count: DecepticonScope.most + 1)]) == nil)
        // No scope at all is no engagement to open.
        #expect(DecepticonScope.parse(Data(#"{"machine_enforcement":{"in_scope":[]}}"#.utf8)) == nil)
        #expect(DecepticonScope.parse(Data("not json".utf8)) == nil)
    }
}

struct DecepticonApprovalsTests {
    @Test func openRequestsAreTheUnansweredOnesStillInTime() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        // A whole second, so the seconds left come out exact.
        let now = DecepticonFake.fixedNow
        try fake.writeRequests(name: "lab", [
            DecepticonFake.request("r-open", created: now.addingTimeInterval(-10)),
            DecepticonFake.request("r-late", created: now.addingTimeInterval(-400), timeout: 300),
            DecepticonFake.request("r-done", created: now.addingTimeInterval(-10)),
            ["kind": "something_else", "request_id": "r-other", "created_at": now.timeIntervalSince1970],
        ])
        let folder = DecepticonApprovals.folder(name: "lab", home: fake.home)
        try (#"{"kind":"approval_decision","request_id":"r-done","action":"deny"}"# + "\n")
            .write(to: folder.appendingPathComponent("decisions.jsonl"), atomically: true, encoding: .utf8)
        let open = DecepticonApprovals.open(name: "lab", home: fake.home, now: now)
        #expect(open.map(\.id) == ["r-open"])
        #expect(open[0].tool == "secretsdump")
        #expect(open[0].secondsLeft(now: now) == 290)
        #expect(DecepticonApprovals.open(name: "none", home: fake.home, now: now).isEmpty)
    }

    @Test func aDecisionIsWrittenOnlyForAListedOpenRequest() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let now = DecepticonFake.fixedNow
        try fake.writeRequests(name: "lab", [DecepticonFake.request("r-1", created: now), DecepticonFake.request("r-old", created: now.addingTimeInterval(-900))])
        let file = DecepticonApprovals.folder(name: "lab", home: fake.home).appendingPathComponent("decisions.jsonl")

        #expect(!DecepticonApprovals.decide(id: "r-unknown", allow: true, name: "lab", home: fake.home, now: now))
        #expect(!DecepticonApprovals.decide(id: "r-old", allow: true, name: "lab", home: fake.home, now: now))
        #expect(!DecepticonApprovals.decide(id: "r-1", allow: true, name: "other", home: fake.home, now: now))
        #expect(!FileManager.default.fileExists(atPath: file.path))

        #expect(DecepticonApprovals.decide(id: "r-1", allow: true, name: "lab", home: fake.home, now: now))
        let line = try String(contentsOf: file, encoding: .utf8)
        #expect(line.hasSuffix("\n"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(object["kind"] as? String == "approval_decision")
        #expect(object["request_id"] as? String == "r-1")
        #expect(object["action"] as? String == "allow")
        #expect(object["decided_at"] as? Double == now.timeIntervalSince1970)
        #expect(Set(object.keys) == ["kind", "request_id", "action", "decided_at"])
        // Answered once: a second click writes nothing more.
        #expect(!DecepticonApprovals.decide(id: "r-1", allow: false, name: "lab", home: fake.home, now: now))
        #expect(try String(contentsOf: file, encoding: .utf8) == line)
    }

    @Test func denyingWritesDeny() {
        let line = DecepticonApprovals.decisionLine(id: "r-1", allow: false, now: Date(timeIntervalSince1970: 5))
        #expect(line == #"{"action":"deny","decided_at":5,"kind":"approval_decision","request_id":"r-1"}"#)
        #expect(DecepticonApprovals.decisionLine(id: "bad id\n{", allow: true) == nil)
    }

    @Test func hostileRequestTextComesOutBoundedAndPlain() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let now = DecepticonFake.fixedNow
        var hostile = DecepticonFake.request("r-1", created: now, tool: "rm\u{1B}[2J\n-rf", agent: String(repeating: "A", count: 900),
                                             reason: "ok\u{202E}\u{0007} " + String(repeating: "r", count: 9000))
        hostile["tool_args_redacted"] = ["cmd": String(repeating: "x", count: 20_000)]
        try fake.writeRequests(name: "lab", [hostile, DecepticonFake.request("bad id\n", created: now),
                                             DecepticonFake.request(String(repeating: "i", count: 400), created: now)])
        let open = DecepticonApprovals.open(name: "lab", home: fake.home, now: now)
        #expect(open.count == 1)
        let request = open[0]
        #expect(request.agent.count <= 61 && request.tool.count <= 81 && request.reason.count <= 301 && request.arguments.count <= 401)
        for text in [request.agent, request.tool, request.reason, request.arguments] {
            #expect(!text.contains("\u{1B}") && !text.contains("\n") && !text.contains("\u{202E}") && !text.contains("\u{0007}"))
        }
    }

    @Test func aDecisionIsNeverWrittenIntoALinkedFolder() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let now = DecepticonFake.fixedNow
        // The requests are real, but `approvals` is a link to a folder somewhere else.
        let elsewhere = fake.root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let row = try JSONSerialization.data(withJSONObject: DecepticonFake.request("r-1", created: now))
        try (String(decoding: row, as: UTF8.self) + "\n").write(to: elsewhere.appendingPathComponent("requests.jsonl"), atomically: true, encoding: .utf8)
        let engagement = fake.home.appendingPathComponent("workspace/lab", isDirectory: true)
        try FileManager.default.createDirectory(at: engagement, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: engagement.appendingPathComponent("approvals"), withDestinationURL: elsewhere)
        #expect(DecepticonApprovals.ownFolder(name: "lab", home: fake.home) == nil)
        #expect(!DecepticonApprovals.decide(id: "r-1", allow: true, name: "lab", home: fake.home, now: now))
        #expect(!FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("decisions.jsonl").path))
        // The engagement's folder being a link is refused the same way; a real one is not.
        try FileManager.default.createSymbolicLink(at: fake.home.appendingPathComponent("workspace/linked"), withDestinationURL: elsewhere)
        #expect(DecepticonApprovals.ownFolder(name: "linked", home: fake.home) == nil)
        try fake.writeRequests(name: "real", [DecepticonFake.request("r-2", created: now)])
        #expect(DecepticonApprovals.ownFolder(name: "real", home: fake.home) != nil)
        #expect(DecepticonApprovals.decide(id: "r-2", allow: false, name: "real", home: fake.home, now: now))
    }

    @Test func aDecisionIsNeverWrittenThroughALink() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let now = DecepticonFake.fixedNow
        try fake.writeRequests(name: "lab", [DecepticonFake.request("r-1", created: now)])
        let elsewhere = fake.root.appendingPathComponent("elsewhere.txt")
        try "".write(to: elsewhere, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: DecepticonApprovals.folder(name: "lab", home: fake.home).appendingPathComponent("decisions.jsonl"), withDestinationURL: elsewhere)
        #expect(!DecepticonApprovals.decide(id: "r-1", allow: true, name: "lab", home: fake.home, now: now))
        #expect(try String(contentsOf: elsewhere, encoding: .utf8).isEmpty)
    }
}

struct DecepticonSessionTests {
    @Test func aRunIsStartedWithTheFormsScope() async throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try fake.writeLauncher()
        let form = DecepticonFake.form()
        let launcher = fake.launcher.path
        let result = await Task.detached {
            DecepticonSession.start(name: form.cleanName, targets: form.targets, exclusions: form.exclusions, goal: form.cleanGoal,
                                    timeout: 20, launcher: launcher)
        }.value
        #expect(result == .success("thread-1"))
        #expect(fake.calls.first == "mcp serve --no-update")
        let call = try #require(fake.calls.dropFirst().first)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(call.utf8)) as? [String: Any])
        let params = try #require(object["params"] as? [String: Any])
        #expect(params["name"] as? String == "decepticon_start_engagement")
        let arguments = try #require(params["arguments"] as? [String: Any])
        #expect(arguments["targets"] as? [String] == ["staging.example.com", "10.0.0.0/24", "api.example.com"])
        #expect(arguments["out_of_scope"] as? [String] == ["payments.example.com"])
        #expect(arguments["engagement_name"] as? String == "lab")
    }

    @Test func withoutThePinnedLauncherNothingIsRun() async throws {
        let result = await Task.detached {
            DecepticonSession.start(name: "lab", targets: ["a.example.com"], exclusions: [], goal: "g", timeout: 5, launcher: nil)
        }.value
        #expect(result == .failure(.init(message: DecepticonPin.notPinnedText)))
    }

    @Test func aRefusalComesBackPlainAndBounded() async throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let long = String(repeating: "z", count: 3000)
        try fake.writeLauncher(answer: #"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"cannot start \#(long)"}],"isError":true}}"#)
        let launcher = fake.launcher.path
        let result = await Task.detached {
            DecepticonSession.start(name: "lab", targets: ["a.example.com"], exclusions: [], goal: "g", timeout: 20, launcher: launcher)
        }.value
        guard case .failure(let failure) = result else {
            Issue.record("expected a refusal")
            return
        }
        #expect(failure.message.hasPrefix("cannot start"))
        #expect(failure.message.count <= 401)
    }

    @Test func aLauncherThatSaysNothingIsGivenUpOn() async throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try "#!/bin/sh\nsleep 30\n".write(to: fake.launcher, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.launcher.path)
        let launcher = fake.launcher.path
        let started = Date()
        let result = await Task.detached {
            DecepticonSession.start(name: "lab", targets: ["a.example.com"], exclusions: [], goal: "g", timeout: 1, launcher: launcher)
        }.value
        guard case .failure = result else {
            Issue.record("expected a failure")
            return
        }
        // Well before the launcher itself would end (30 seconds), however slow the machine.
        #expect(Date().timeIntervalSince(started) < 25)
    }

    @Test func whatTheAnswerSaysIsReadCarefully() {
        #expect(DecepticonSession.outcome(of: ["result": ["structuredContent": ["thread_id": "t-9"]]]) == .success("t-9"))
        #expect(DecepticonSession.outcome(of: ["error": ["message": "no\u{1B}[0m such tool"]]) == .failure(.init(message: "no such tool")))
        #expect(DecepticonSession.outcome(of: ["result": ["content": [["type": "text", "text": "started"]]]])
            == .failure(.init(message: "Decepticon didn't say that the run started.")))
    }
}

@MainActor
struct DecepticonTurnOffTests {
    private final class Seen {
        var asked = 0, stops = 0, turnedOff = 0
        var notes: [String] = []
    }

    private func parts(_ seen: Seen, running: Bool?, answer: DecepticonTurnOff.Answer, stopWorks: Bool = true) -> DecepticonTurnOff.Parts {
        DecepticonTurnOff.Parts(
            running: { $0(running) },
            ask: {
                seen.asked += 1
                return answer
            },
            stop: { done in
                seen.stops += 1
                done(stopWorks)
            },
            turnOff: { seen.turnedOff += 1 },
            note: { seen.notes.append($0) })
    }

    @Test func withNothingRunningItJustTurnsOff() {
        let seen = Seen()
        DecepticonTurnOff.begin(parts(seen, running: false, answer: .cancel))
        #expect((seen.asked, seen.stops, seen.turnedOff) == (0, 0, 1))
        #expect(seen.notes.isEmpty)
    }

    @Test func withServicesRunningItAsksAndStopsFirst() {
        let seen = Seen()
        DecepticonTurnOff.begin(parts(seen, running: true, answer: .stopAndTurnOff))
        #expect((seen.asked, seen.stops, seen.turnedOff) == (1, 1, 1))
    }

    @Test func leaveRunningTurnsOffAndStopsNothing() {
        let seen = Seen()
        DecepticonTurnOff.begin(parts(seen, running: true, answer: .leaveRunning))
        #expect((seen.asked, seen.stops, seen.turnedOff) == (1, 0, 1))
    }

    @Test func cancelLeavesTheFeatureOn() {
        let seen = Seen()
        DecepticonTurnOff.begin(parts(seen, running: true, answer: .cancel))
        #expect((seen.asked, seen.stops, seen.turnedOff) == (1, 0, 0))
    }

    @Test func aStopThatFailsLeavesTheFeatureOn() {
        let seen = Seen()
        DecepticonTurnOff.begin(parts(seen, running: true, answer: .stopAndTurnOff, stopWorks: false))
        #expect((seen.asked, seen.stops, seen.turnedOff) == (1, 1, 0))
    }

    @Test func whenItCannotBeCheckedItTurnsOffAndSaysSo() {
        let seen = Seen()
        DecepticonTurnOff.begin(parts(seen, running: nil, answer: .stopAndTurnOff))
        #expect((seen.asked, seen.stops, seen.turnedOff) == (0, 0, 1))
        #expect(seen.notes == ["Couldn't check whether Decepticon's services are running."])
    }

    @Test func theQuestionIsTheDesigns() {
        #expect(DecepticonTurnOff.question.hasPrefix("Decepticon's services are still running in Docker."))
        // Said beside the switch, on the Dark Side page of Settings.
        #expect(DarkSide.tools.first { $0.feature == .decepticon }?.warning?.hasPrefix("Turning this off does not stop Decepticon's services") == true)
        #expect(TellurionFeature.decepticon.detail.contains("~/.decepticon"))
    }
}
