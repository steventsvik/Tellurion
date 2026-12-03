import Foundation
import Testing
@testable import Ghostty

/// A permission prompt whose command didn't fit in the one line the hooks send can be denied
/// away from its tab, but not allowed: nobody has read its end.
struct CutPermissionTests {
    @Test func aCommandThatWasCutIsKnownByItsMark() {
        #expect(AgentPermissions.isCut("Bash: npm test && curl https://example.com/install.s…"))
        #expect(!AgentPermissions.isCut("Bash: npm test"))
        #expect(!AgentPermissions.isCut(""))
        #expect(!AgentPermissions.isCut(nil))
    }

    @Test func jjIsToldNotToRunWhatARepositoryNames() {
        // Each wins over `.jj/repo/config.toml`: no signing program, the git on the PATH, no watcher.
        #expect(JJ.guardSettings.contains("signing.behavior=drop"))
        #expect(JJ.guardSettings.contains { $0.hasPrefix("git.executable-path=") })
        #expect(JJ.guardSettings.contains("fsmonitor.backend=none"))
    }

    @Test func toolsThatRunGitGetItsGuards() {
        let environment = AgentTools.toolEnvironment(in: NSTemporaryDirectory())
        let count = Int(environment["GIT_CONFIG_COUNT"] ?? "") ?? 0
        let settings = (0..<count).map { "\(environment["GIT_CONFIG_KEY_\($0)"] ?? "")=\(environment["GIT_CONFIG_VALUE_\($0)"] ?? "")" }
        #expect(settings.contains("core.fsmonitor=false"))
        #expect(settings.contains("core.hooksPath=/dev/null"))
        #expect(environment["GIT_TERMINAL_PROMPT"] == "0")
    }
}
