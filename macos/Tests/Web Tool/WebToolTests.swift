import Foundation
import Testing
@testable import Ghostty

/// The web tool's switch and what its window says, from what the script reports.
struct WebToolTests {
    private func setup(_ reach: String, connected: String = #"{"claude": true, "codex": false}"#) throws -> WebTool.Setup {
        let json = #"{"server": "tellurion-web", "command": ["python3"], "agent_reach": \#(reach), "platforms": ["youtube"], "searxng": "http://127.0.0.1:8899", "connected": \#(connected)}"#
        return try WebTool.setup(from: Data(json.utf8)).get()
    }

    private let install = "uv tool install https://github.com/Panniantong/Agent-Reach/releases/latest/download/agent-reach.zip && agent-reach setup"

    @Test func readsWhatTheScriptReports() throws {
        let found = try setup(#"{"installed": true, "path": "/x/agent-reach", "version": "1.6.3", "usable": true, "problem": null, "minimum": "1.6", "upgrade": "uv tool install --force x", "install": "\#(install)", "page": "https://github.com/Panniantong/Agent-Reach"}"#)
        #expect(found.connected == ["claude": true, "codex": false])
        #expect(found.agentReach.usable && found.agentReach.version == "1.6.3")
        #expect(found.agentReach.summary.hasPrefix("Version 1.6.3."))
        #expect(found.agentReach.install == install)
    }

    @Test func saysWhenAgentReachIsTooOldOrMissing() throws {
        let old = try setup(#"{"installed": true, "path": "/x/agent-reach", "version": "1.5.0", "usable": false, "problem": "Agent Reach 1.5.0 is too old", "minimum": "1.6", "upgrade": "uv tool install --force x", "install": "x", "page": ""}"#)
        #expect(old.agentReach.summary == "Version 1.5.0 is too old. It needs 1.6 or later")
        let silent = try setup(#"{"installed": true, "path": "/x/agent-reach", "version": null, "usable": false, "problem": "Agent Reach didn't say which version it is", "minimum": "1.6", "upgrade": "uv tool install --force x", "install": "x", "page": ""}"#)
        #expect(silent.agentReach.summary == "Agent Reach didn't say which version it is")
        let missing = try setup(#"{"installed": false, "path": null, "version": null, "usable": false, "problem": "Agent Reach isn't installed", "minimum": "1.6", "upgrade": "uv tool install --force x", "install": "x", "page": ""}"#)
        #expect(missing.agentReach.summary.hasPrefix("Not installed."))
    }

    @Test func saysWhetherMinerUIsThere() throws {
        let json = #"{"agent_reach": {"installed": false, "usable": false, "version": null, "problem": null, "install": "x", "upgrade": "y", "page": ""}, "mineru": {"installed": true, "path": "/x/mineru-kit", "version": "4.5.6", "page": "https://github.com/opendatalab/MinerU"}, "connected": {}}"#
        let found = try WebTool.setup(from: Data(json.utf8)).get()
        #expect(found.mineru.installed && found.mineru.summary.hasPrefix("Version 4.5.6."))
        // An older script's answer has no MinerU in it, and is still read.
        let before = try setup(#"{"installed": false, "usable": false, "version": null, "problem": null, "install": "x", "upgrade": "y", "page": ""}"#)
        #expect(!before.mineru.installed && before.mineru.summary.hasPrefix("Not installed."))
    }

    @Test func somethingUnreadableIsAFailureNotACrash() {
        for text in ["", "Traceback", "[]", #"{"connected": 5}"#] {
            guard case .failure(let failure) = WebTool.setup(from: Data(text.utf8)) else {
                Issue.record("\(text) was read")
                continue
            }
            #expect(failure.message == "The web tool answered with something unreadable.")
        }
    }

    @Test func aFailureIsTheScriptsLastLineWithoutItsName() {
        #expect(WebTool.message(from: "Traceback…\nweb-tool: claude isn't installed\n") == "claude isn't installed")
        #expect(WebTool.message(from: "zsh: command not found: python3") == "zsh: command not found: python3")
        #expect(WebTool.message(from: " \n") == "It failed without saying why.")
    }

    /// It's added to agents' own settings, so it's the user's to switch on, and it's set up from Settings.
    @Test func itStartsSwitchedOffAndOpensFromSettings() {
        #expect(TellurionSettings.optIn.contains(.webTool))
        #expect(!TellurionPreset.essentials.features.contains(.webTool))
        #expect(TellurionFeature.webTool.group == .agents)
        #expect(TellurionFeature.webTool.settingsWindow != nil)
        #expect(TellurionFeature.matching("web search").contains(.webTool))
    }
}
