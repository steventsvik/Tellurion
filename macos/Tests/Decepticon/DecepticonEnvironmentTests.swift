import Foundation
import Testing

@testable import Ghostty

struct DecepticonEnvironmentTests {
    private let existing = """
    # my Decepticon
    ANTHROPIC_API_KEY=sk-ant-secret
    DECEPTICON_MODEL_PROFILE=max
    AUTO_UPDATE=true
      export DECEPTICON_TELEMETRY=basic
    POSTGRES_PASSWORD="p w = d"

    """

    @Test func onlyTellurionsKeysChangeAndEveryOtherLineIsTheSame() {
        let values = DecepticonFake.form().environmentValues
        let next = DecepticonEnvironment.updated(existing, setting: values)
        let before = existing.components(separatedBy: "\n"), after = next.components(separatedBy: "\n")
        for line in before where !line.contains("AUTO_UPDATE") && !line.contains("DECEPTICON_TELEMETRY") {
            #expect(after.contains(line))
        }
        #expect(after[0...2] == before[0...2])
        #expect(after[3] == "AUTO_UPDATE=false")
        #expect(after[4] == "DECEPTICON_TELEMETRY=off")
        #expect(after[5] == before[5])
        #expect(next.contains("DECEPTICON_BUDGET__ENGAGEMENT_USD=10\n"))
        #expect(next.contains("DECEPTICON_BUDGET__PER_AGENT_USD=5\n"))
        #expect(next.contains("DECEPTICON_BUDGET__SOFT_WARN_AT_PCT=0.7\n"))
        #expect(next.contains("DECEPTICON_HITL__ENABLED=true\n"))
        // Doing it again changes nothing: nothing is added a second time.
        #expect(DecepticonEnvironment.updated(next, setting: values) == next)
    }

    @Test func aKeyThatIsNotTellurionsIsNeverWritten() {
        let next = DecepticonEnvironment.updated(existing, setting: ["ANTHROPIC_API_KEY": "x", "DECEPTICON_MODEL_PROFILE": "eco", "NEW_KEY": "1"])
        #expect(next == existing)
    }

    @Test func aFileWithoutAFinalNewlineKeepsItsLastLine() {
        let next = DecepticonEnvironment.updated("A=1", setting: ["AUTO_UPDATE": "false"])
        #expect(next == "A=1\nAUTO_UPDATE=false\n")
    }

    @Test func writingKeepsTheFilePrivateAndNeedsOneToExist() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        #expect(!DecepticonEnvironment.isSetUp(home: fake.home))
        #expect(throws: (any Error).self) { try DecepticonEnvironment.write(["AUTO_UPDATE": "false"], home: fake.home) }
        // Tellurion does not set Decepticon up: no file is made where there was none.
        #expect(!FileManager.default.fileExists(atPath: DecepticonEnvironment.file(home: fake.home).path))

        try fake.writeEnv(existing)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: DecepticonEnvironment.file(home: fake.home).path)
        try DecepticonEnvironment.write(DecepticonFake.form().environmentValues, home: fake.home)
        let text = try String(contentsOf: DecepticonEnvironment.file(home: fake.home), encoding: .utf8)
        #expect(text.contains("ANTHROPIC_API_KEY=sk-ant-secret\n"))
        #expect(text.contains("DECEPTICON_HITL__ENABLED=true\n"))
        let mode = try FileManager.default.attributesOfItem(atPath: DecepticonEnvironment.file(home: fake.home).path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // Only the one file: no copy beside it or anywhere under the folder.
        let files = try FileManager.default.subpathsOfDirectory(atPath: fake.root.path).filter { !$0.hasPrefix("bin") }
        #expect(files.sorted() == [".decepticon", ".decepticon/.env"])
    }

    @Test func aFileThatIsNotTextIsLeftAlone() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        try FileManager.default.createDirectory(at: fake.home, withIntermediateDirectories: true)
        let bytes = Data([0xFF, 0xFE, 0x00, 0x41])
        try bytes.write(to: DecepticonEnvironment.file(home: fake.home))
        #expect(throws: (any Error).self) { try DecepticonEnvironment.write(["AUTO_UPDATE": "false"], home: fake.home) }
        #expect(try Data(contentsOf: DecepticonEnvironment.file(home: fake.home)) == bytes)
    }

    @Test func theOldCopyWithItsKeysIsDeleted() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let support = fake.root.appendingPathComponent("Support")
        let folder = support.appendingPathComponent("decepticon")
        let config = folder.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try "ANTHROPIC_API_KEY=sk-ant-secret\n".write(to: folder.appendingPathComponent("decepticon.environment"), atomically: true, encoding: .utf8)
        try "kept".write(to: fake.root.appendingPathComponent("target"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: config.appendingPathComponent("litellm.yaml"),
                                                   withDestinationURL: fake.root.appendingPathComponent("target"))
        try "other".write(to: support.appendingPathComponent("unrelated.txt"), atomically: true, encoding: .utf8)

        #expect(DecepticonEnvironment.removeOldCopy(support: support))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("unrelated.txt").path))
        // What a link pointed at is not deleted with the link.
        #expect(FileManager.default.fileExists(atPath: fake.root.appendingPathComponent("target").path))
        #expect(!DecepticonEnvironment.removeOldCopy(support: support))
    }

    @Test func aRealFileBesideTheOldCopyIsNotTellurionsToDelete() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let support = fake.root.appendingPathComponent("Support")
        let config = support.appendingPathComponent("decepticon/config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try "mine".write(to: config.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        try "K=1\n".write(to: support.appendingPathComponent("decepticon/decepticon.environment"), atomically: true, encoding: .utf8)
        #expect(DecepticonEnvironment.removeOldCopy(support: support))
        #expect(FileManager.default.fileExists(atPath: config.appendingPathComponent("notes.txt").path))
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("decepticon/decepticon.environment").path))
    }

    @Test func theLauncherNeverGetsTheAppsTokensOrTheOldVariables() throws {
        let fake = try DecepticonFake()
        defer { fake.remove() }
        let base = ["GHOSTTY_EXTREME_EVENT_TOKEN": "t", "TELLURION_VENICE_TOKEN": "v", "PATH": "/usr/bin", "AUTO_UPDATE": "true"]
        let environment = DecepticonEnvironment.process(base: base, home: fake.home, testCopy: false, path: { $0 ?? "" })
        #expect(environment["GHOSTTY_EXTREME_EVENT_TOKEN"] == nil)
        #expect(environment["TELLURION_VENICE_TOKEN"] == nil)
        #expect(environment["PATH"] == "/usr/bin")
        #expect(environment["DECEPTICON_HOME"] == fake.home.path)
        #expect(environment["AUTO_UPDATE"] == "false")
        #expect(environment["DECEPTICON_ENV_FILE"] == nil)
        #expect(environment["DECEPTICON_CONFIG_DIR"] == nil)
        #expect(environment["DECEPTICON_STACK_NAME"] == nil)
        // A test copy's services are a Compose project of their own.
        #expect(DecepticonEnvironment.process(base: base, home: fake.home, testCopy: true)["DECEPTICON_STACK_NAME"] == "tellurion-test")
    }

    @Test func theConsolesCommandTakesTheTokensOutToo() throws {
        let prefix = DecepticonEnvironment.consolePrefix(home: URL(fileURLWithPath: "/tmp/it's here/.decepticon"), testCopy: false)
        #expect(prefix.hasPrefix("/usr/bin/env -u GHOSTTY_EXTREME_EVENT_TOKEN -u TELLURION_VENICE_TOKEN "))
        #expect(prefix.contains(#"DECEPTICON_HOME='/tmp/it'\''s here/.decepticon'"#))
        #expect(prefix.contains("AUTO_UPDATE='false'"))
        #expect(!prefix.contains("DECEPTICON_ENV_FILE"))
    }

    @Test func decepticonsHomeIsItsOwnFolderAndNotTellurions() {
        #expect(DecepticonEnvironment.home.lastPathComponent == ".decepticon")
        #expect(!DecepticonEnvironment.home.path.hasPrefix(AgentTools.supportFolder.path))
        #expect(!DecepticonEnvironment.home.path.hasPrefix(AgentTools.root.path))
        #expect(DecepticonPin.launcher.path.hasSuffix("/.local/bin/decepticon"))
    }

    @Test func theLimitsAreReadFromTellurionsKeysOnly() {
        let none = DecepticonEnvironment.limits(in: "OPENAI_API_KEY=sk-secret\nDECEPTICON_MODEL_PROFILE=eco\n")
        #expect(none == DecepticonEnvironment.Limits())
        #expect(none.lacking.count == 3)
        #expect(none.repairs == [
            "AUTO_UPDATE": "false", "DECEPTICON_BUDGET__ENGAGEMENT_USD": "10", "DECEPTICON_BUDGET__PER_AGENT_USD": "5",
            "DECEPTICON_BUDGET__SOFT_WARN_AT_PCT": "0.7", "DECEPTICON_HITL__ENABLED": "true",
        ])
        let whole = DecepticonEnvironment.limits(in: """
        export DECEPTICON_BUDGET__ENGAGEMENT_USD="25"
          DECEPTICON_BUDGET__PER_AGENT_USD = 5 # mine
        DECEPTICON_BUDGET__SOFT_WARN_AT_PCT=0.5
        DECEPTICON_HITL__ENABLED='True'
        """)
        #expect(whole == .init(cap: 25, perAgent: 5, warnAt: 0.5, approval: true))
        #expect(whole.lacking.isEmpty)
        #expect(whole.repairs.isEmpty)
    }

    @Test func theWeakestSettingCounts() {
        // Set twice: whichever line Decepticon believes, the limit must hold.
        let twice = DecepticonEnvironment.limits(in: """
        DECEPTICON_BUDGET__ENGAGEMENT_USD=40
        DECEPTICON_BUDGET__ENGAGEMENT_USD=0
        DECEPTICON_BUDGET__PER_AGENT_USD=5
        DECEPTICON_HITL__ENABLED=true
        DECEPTICON_HITL__ENABLED=false
        """)
        #expect(twice.cap == 0)
        #expect(twice.approval == false)
        #expect(twice.lacking.count == 2)
        for bad in ["", "none", "-3", "unlimited"] {
            let limits = DecepticonEnvironment.limits(in: "DECEPTICON_BUDGET__ENGAGEMENT_USD=\(bad)\n")
            #expect((limits.cap ?? 0) <= 0, "\(bad)")
            #expect(limits.repairs["DECEPTICON_BUDGET__ENGAGEMENT_USD"] == "10")
        }
        for off in ["false", "0", "no", "off", "", "maybe"] {
            #expect(DecepticonEnvironment.limits(in: "DECEPTICON_HITL__ENABLED=\(off)\n").approval == false, "\(off)")
        }
        // A cap that is set is kept: only what lacks is written.
        let kept = DecepticonEnvironment.limits(in: "DECEPTICON_BUDGET__ENGAGEMENT_USD=40\nDECEPTICON_BUDGET__PER_AGENT_USD=8\n")
        #expect(kept.repairs == ["AUTO_UPDATE": "false", "DECEPTICON_BUDGET__SOFT_WARN_AT_PCT": "0.7", "DECEPTICON_HITL__ENABLED": "true"])
    }

    @Test func theConsoleIsStartedWithoutTheAppsTokens() {
        let console = DecepticonEnvironment.console(home: URL(fileURLWithPath: "/tmp/d"), testCopy: false)
        for name in DecepticonEnvironment.withheld { #expect(console[name] == "") }
        #expect(DecepticonEnvironment.withheld == ["GHOSTTY_EXTREME_EVENT_TOKEN", "TELLURION_VENICE_TOKEN"])
        #expect(console["DECEPTICON_HOME"] == "/tmp/d")
        #expect(console["AUTO_UPDATE"] == "false")
    }
}
