import Foundation
import Testing
@testable import Ghostty

/// The checks on ids that go into file names, shell lines and commands. What they check
/// arrives as JSON, and a string from JSON once slipped a line break past a pattern's `$`.
struct IdentifierChecksTests {
    /// The text as the app gets it: out of a JSON file.
    private func fromJSON(_ text: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [text])
        return try #require((JSONSerialization.jsonObject(with: data) as? [String])?.first)
    }

    private var checks: [(name: String, good: String, check: (String) -> Bool)] {
        [
            ("simulator", "5F3A1C9E-2B7D-4E61-9A0C-3D8B6F2E1A47", SimulatorAttachment.isUDID),
            ("request", "tc-1700000000-1000", AgentControlRequest.isID),
            ("localhost session", "lh-1700000000-1000", LocalhostSessions.isSessionID),
            ("Linear issue", "ENG-123", LinearInbox.isIdentifier),
            ("commit", String(repeating: "a", count: 40), AgentWorktrees.isCommit),
            ("model", "qwen2.5-coder:7b", LocalCodex.isValidName),
            ("branch", "feat/login-2", AgentWorktrees.isValidBranch),
        ]
    }

    @Test func aGoodIdPasses() throws {
        for item in checks {
            #expect(item.check(item.good), "\(item.name)")
            #expect(item.check(try fromJSON(item.good)), "\(item.name) from JSON")
        }
    }

    @Test func nothingMayFollowAnId() throws {
        for item in checks {
            for tail in ["\n", "\r\n", "\r", "\u{2028}", "\u{2029}", "\u{85}", "\n; id", " ", "\t", "\0"] {
                #expect(!item.check(item.good + tail), "\(item.name) then \(tail.debugDescription)")
                #expect(!item.check(try fromJSON(item.good + tail)), "\(item.name) from JSON then \(tail.debugDescription)")
            }
        }
    }

    @Test func nothingMayComeBeforeAnId() throws {
        for item in checks {
            // A model's name isn't a path (it is quoted into a variable), and names like
            // "hf.co/user/model" have dots and slashes of their own.
            for head in ["\n", " ", "-", "--flag=", "../", "\u{202E}"] where !(item.name == "model" && head == "../") {
                #expect(!item.check(try fromJSON(head + item.good)), "\(item.name) after \(head.debugDescription)")
            }
            #expect(!item.check(""), "\(item.name), empty")
        }
    }
}
