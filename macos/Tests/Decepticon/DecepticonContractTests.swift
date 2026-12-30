import Foundation
import Testing

@testable import Ghostty

/// Points where Tellurion's words and checks have to match what release 2.2.2 does.
struct DecepticonContractTests {
    // MARK: Approvals

    /// 2.2.2's six rules (`hitl.py`): what each waits, and what silence means for it.
    private static let rules: [(rule: String, seconds: Double, silence: String)] = [
        ("T1003", 300, "deny"), ("T1486", 600, "deny"), ("T1485", 600, "deny"),
        ("^(sliver_implant|sliver_generate|c2_deploy)", 300, "deny"), ("^(sigma_to|yara_to)_", 180, "deny"),
        ("^bash$", 120, "allow"),
    ]

    private func request(_ rule: [String: Any]?) -> DecepticonApprovals.Request? {
        var row: [String: Any] = ["kind": "approval_request", "request_id": "r-1", "engagement_name": "lab", "agent_name": "exploit",
                                  "tool_name": "bash", "tool_args_redacted": [String: Any](), "reason": "", "created_at": 1_798_538_400.0]
        if let rule { row["matched_rule"] = rule }
        return DecepticonApprovals.requests(in: [row]).first
    }

    @Test func noRuleIsSaidToRefuseUnlessItDoes() throws {
        for rule in Self.rules {
            // A rule names a technique or a tool pattern, never both.
            let named = rule.rule.hasPrefix("T") ? "technique_tag" : "tool_pattern"
            let asked = try #require(request([named: rule.rule, "timeout_seconds": rule.seconds, "default_on_timeout": rule.silence]))
            #expect(asked.timeout == rule.seconds)
            if rule.silence == "deny" {
                #expect(asked.silence == .refuses)
                #expect(asked.silenceText == "No answer in time is a refusal.")
            } else {
                #expect(asked.silence == .runs)
                #expect(!asked.silenceText.contains("refus"))
                #expect(asked.silenceText == "No answer in 2 minutes: it runs. Deny stops it.")
            }
        }
        // A request that doesn't say, or says something else: no promise either way.
        for rule in [nil, [:], ["default_on_timeout": "redirect"], ["default_on_timeout": 1]] as [[String: Any]?] {
            let asked = try #require(request(rule))
            #expect(asked.silence == .unsaid)
            #expect(!asked.silenceText.contains("refusal") && !asked.silenceText.contains("runs"))
        }
    }

    @Test func theWaitIsSaidInWholeUnits() {
        #expect(DecepticonApprovals.Request.span(120) == "2 minutes")
        #expect(DecepticonApprovals.Request.span(60) == "1 minute")
        #expect(DecepticonApprovals.Request.span(90) == "90 seconds")
        #expect(DecepticonApprovals.Request.span(600) == "10 minutes")
    }

    @Test func theFormSaysWhatApprovalDoesIn222() {
        let note = DecepticonLaunch.approvalNote
        #expect(note.contains("every shell command") && note.contains("2 minutes") && note.contains("the command runs"))
        #expect(!note.contains("Not before every command"))
        // Where the cap is set: what a cap does to a provider without prices.
        #expect(DecepticonLaunch.capNote.contains("provider whose cost it can't count"))
    }

    // MARK: Turning off

    @Test func decepticonThatWasNeverSetUpHasNoServicesToWarnAbout() {
        typealias Look = DecepticonWorkspace.Look
        // Never installed, and installed without setup: its launcher serves nothing without .env.
        #expect(DecepticonTurnOff.running(after: Look(standing: .missing, setUp: false, services: nil)) == false)
        #expect(DecepticonTurnOff.running(after: Look(standing: .pinned, setUp: false, services: nil)) == false)
        // Set up and no answer: that is still "couldn't find out".
        #expect(DecepticonTurnOff.running(after: Look(standing: .pinned, setUp: true, services: nil)) == nil)
        #expect(DecepticonTurnOff.running(after: Look(standing: .other, setUp: true, services: nil)) == nil)
        let up = DecepticonWorkspace.Service(name: "litellm", state: "running", health: "")
        #expect(DecepticonTurnOff.running(after: Look(standing: .pinned, setUp: true, services: [up])) == true)
        #expect(DecepticonTurnOff.running(after: Look(standing: .pinned, setUp: true, services: [])) == false)
    }

    @Test func whatTheUserIsToldToTypeCanBeTyped() {
        #expect(DecepticonWorkspace.summary(of: #"{"ok":false}"#).contains("`~/.local/bin/decepticon doctor --no-update`"))
    }

    // MARK: Docker

    private func standing(installed: Set<String> = [], listening: Set<String> = [], environment: [String: String] = [:]) -> DecepticonDocker.Standing {
        DecepticonDocker.standing(home: "/Users/someone", environment: environment, exists: { installed.contains($0) },
                                  listens: { listening.contains($0) })
    }

    @Test func dockerIsMissingStoppedOrRunning() {
        let desktop: Set = ["/Applications/Docker.app", "/usr/local/bin/docker"]
        let orbstack: Set = ["/Applications/OrbStack.app", "/Users/someone/.orbstack/bin/docker"]
        #expect(standing() == .missing)
        #expect(standing(installed: desktop) == .stopped)
        #expect(standing(installed: ["/opt/homebrew/bin/docker"]) == .stopped)
        #expect(standing(installed: desktop, listening: ["/Users/someone/.docker/run/docker.sock"]) == .running)
        #expect(standing(installed: ["/usr/local/bin/docker"], listening: ["/var/run/docker.sock"]) == .running)
        #expect(standing(installed: orbstack, listening: ["/Users/someone/.orbstack/run/docker.sock"]) == .running)
        // The socket the user's own setting names.
        #expect(standing(installed: ["/usr/local/bin/docker"], listening: ["/tmp/mine.sock"],
                         environment: ["DOCKER_HOST": "unix:///tmp/mine.sock"]) == .running)
        // A Docker somewhere else is not for this to judge, and nothing is said.
        #expect(standing(installed: ["/usr/local/bin/docker"], environment: ["DOCKER_HOST": "tcp://10.0.0.9:2375"]) == .unknown)
        #expect(DecepticonDocker.text(.unknown) == nil && DecepticonDocker.text(.running) == nil)
        #expect(DecepticonDocker.text(.missing) == DecepticonDocker.missingText)
        #expect(DecepticonDocker.text(.stopped) == DecepticonDocker.stoppedText)
    }

    @Test func aSocketIsRunningOnlyWhenSomethingListens() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dk-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("d.sock").path
        #expect(!DecepticonDocker.listens(path))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(descriptor) }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        try #require(bound == 0)
        // A socket file nobody listens on is a stopped Docker's leftover.
        #expect(!DecepticonDocker.listens(path))
        try #require(listen(descriptor, 1) == 0)
        #expect(DecepticonDocker.listens(path))
        #expect(!DecepticonDocker.listens(folder.appendingPathComponent("none.sock").path))
        #expect(!DecepticonDocker.listens(String(repeating: "x", count: 300)))
    }
}
