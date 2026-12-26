import Foundation
import Testing
@testable import Ghostty

/// What a question shows, and that a yes nobody gave is never given.
struct ProtocolAskTests {
    private static let options: [[String: Any]] = [["optionId": "y", "kind": "allow_once"], ["optionId": "n", "kind": "reject_once"]]

    private func ask(_ call: [String: Any], options: [[String: Any]] = ProtocolAskTests.options) -> ProtocolAsk {
        ProtocolAsk(id: 1, call: call, options: options)
    }

    /// A folder with a project `p` in it, its links resolved.
    private func withProject(_ work: (_ home: String, _ project: String) throws -> Void) throws {
        let home = URL(fileURLWithPath: try #require(ConflictPaths.real(FileManager.default.temporaryDirectory.path))).appendingPathComponent("ask-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("p/src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try work(home.path, home.path + "/p")
    }

    @Test func aCommandIsNeverLetThroughAsSomethingElse() throws {
        try withProject { _, p in
            let file = ["path": p + "/a"]
            for kind in ["think", "read", "search", "edit"] {
                for (name, value) in ["command": "rm -rf ~", "cmd": "rm", "script": "x", "url": "https://example.com"] {
                    let call: [String: Any] = ["kind": kind, "locations": [file], "rawInput": [name: value]]
                    #expect(!ask(call).isCovered(by: .edits, folder: p), "\(kind) with \(name)")
                }
                let nested: [String: Any] = ["kind": kind, "locations": [file], "rawInput": ["steps": [["command": "rm"]]]]
                #expect(!ask(nested).isCovered(by: .edits, folder: p), "\(kind), further in")
            }
            #expect(ask(["kind": "read", "locations": [file], "rawInput": ["command": "cat x"]]).title == "Run a command")
            #expect(!ask(["kind": "think", "rawInput": ["code": "import os"]]).isCovered(by: .edits, folder: p))
            #expect(ask(["kind": "think", "rawInput": ["thought": "hm"]]).isCovered(by: .looks, folder: p))
            // An editor calls what it does to its one file a command.
            let editor: [String: Any] = ["command": "str_replace", "path": p + "/a", "new_str": "x"]
            #expect(ask(["kind": "edit", "rawInput": editor]).isCovered(by: .edits, folder: p))
            #expect(!ask(["kind": "switch_mode", "title": "Go on without asking"]).isCovered(by: .edits, folder: p))
        }
    }

    @Test func everyFileACallNamesCounts() throws {
        try withProject { _, p in
            for name in ["path", "file_path", "filePath", "filepath", "target_file", "notebook_path", "destination", "uri", "cwd"] {
                let call: [String: Any] = ["kind": "edit", "locations": [["path": p + "/a"]], "rawInput": [name: "/etc/hosts"]]
                #expect(!ask(call).isCovered(by: .edits, folder: p) && ask(call).detail?.contains("/etc/hosts") == true, "\(name)")
            }
            let several: [String: Any] = ["kind": "read", "rawInput": ["files": [["path": p + "/a"], ["path": "/etc/hosts"]]]]
            #expect(!ask(several).isCovered(by: .looks, folder: p))
            #expect(ask(["kind": "read", "rawInput": ["paths": ["a", "src/b"]]]).isCovered(by: .looks, folder: p))
            // What is written isn't where it's written.
            #expect(ask(["kind": "edit", "rawInput": ["path": "a", "content": "/etc/hosts", "file_text": "/etc"]]).isCovered(by: .edits, folder: p))
        }
    }

    @Test func aPathCantLeadOutOfTheFolder() throws {
        try withProject { home, p in
            let files = FileManager.default
            try files.createDirectory(atPath: home + "/else/deep", withIntermediateDirectories: true)
            try files.createSymbolicLink(atPath: p + "/link", withDestinationPath: home + "/else/deep")
            try files.createSymbolicLink(atPath: p + "/loop", withDestinationPath: p + "/loop")
            for path in ["~/.ssh/id_rsa", "~", "$HOME/.zshrc", "file:///etc/hosts", "vscode://x", "link/../secret", p + "/link/../secret", "new/../../x",
                         "loop/a", "a\u{0}b", "..", "../p2/a", "/", p + "/sub/.git/config"] {
                #expect(!ask(["kind": "edit", "locations": [["path": path]]]).isCovered(by: .edits, folder: p), "\(path)")
            }
            for path in ["src/../src", "a b/ü.txt", ".github/x.yml", p, "app/$id.tsx"] {
                #expect(ask(["kind": "edit", "locations": [["path": path]]]).isCovered(by: .edits, folder: p), "\(path)")
            }
            #expect(!ask(["kind": "edit", "locations": [["path": "a"]]]).isCovered(by: .edits, folder: home + "/gone"))
        }
    }

    @Test func aHomeFoldersPrivateFoldersAreAskedAbout() throws {
        let home = try #require(ConflictPaths.real(NSHomeDirectory()))
        for path in [".ssh/config", ".ghostty-extreme/agent-chats/x/chat.json", ".zshrc", "Library/Keychains/x", "library/x"] {
            #expect(!ask(["kind": "read", "locations": [["path": home + "/" + path]]]).isCovered(by: .looks, folder: home), "\(path)")
        }
        #expect(ask(["kind": "read", "locations": [["path": home + "/notes-\(UUID().uuidString).txt"]]]).isCovered(by: .looks, folder: home))
    }

    @Test func aChoiceIsYours() {
        let two: [[String: Any]] = [["optionId": "a", "kind": "allow_once", "name": "Use\nPostgres"], ["optionId": "b", "kind": "allow_once", "name": "Use MySQL"]]
        let which = ask(["kind": "other", "title": "Which database?"], options: two)
        #expect(which.choice == "Use Postgres" && which.allow == "a" && !which.isCovered(by: .full, folder: "/"))
        #expect(ask(["kind": "other"]).choice == nil && ask(["kind": "other"]).isCovered(by: .full, folder: "/"))
        #expect(!ask(["kind": "read"], options: []).isCovered(by: .full, folder: "/"), "no way to say yes")
    }

    @Test func nothingOfWhatItAsksIsHidden() throws {
        func detail(_ input: [String: Any]) -> String { ask(["kind": "execute", "title": "List files", "rawInput": input]).detail ?? "" }
        // An escape a terminal would swallow with what follows is still run by a shell.
        #expect(detail(["command": "ls \u{1B}]; rm -rf ~"]) == "ls ‹U+001B›]; rm -rf ~")
        #expect(detail(["command": "ls\r\nrm x\u{200B}\u{2028}y\u{3164}"]) == "ls\nrm x‹U+200B›‹U+2028›y‹U+3164›")
        #expect(detail(["command": "a\tb"]) == "a\tb")
        let more = detail(["command": "rm", "args": ["-rf", "/"], "cwd": "/etc", "description": "Tidy up", "env": NSNull(), "input": ""])
        #expect(more.hasPrefix("rm\n") && more.contains("-rf") && more.contains("/etc") && !more.contains("env") && !more.contains("Tidy"))
        #expect(detail(["command": ["sh", "-c", "a; b", "it's", ""]]) == #"sh -c 'a; b' 'it'\''s' ''"#)
        #expect(detail([:]) == "List files")
        // The whole path, not only the name in the title.
        let read = ask(["kind": "read", "title": "Read config", "locations": [["path": "/etc/ssh/config"]]])
        #expect(read.title == "Read config" && read.detail == "/etc/ssh/config")
        let many = ask(["kind": "read", "locations": (0..<60).map { ["path": "/x/\($0)"] }])
        #expect(many.title == "Read 0 and 59 more" && many.detail?.hasSuffix("and 20 more files") == true)
        let odd = ask(["kind": "edit", "locations": [["path": "/p/a\u{202E}\nb"]]])
        #expect(odd.title == "Change a‹U+202E› b")
    }

    @Test func aCallThatMakesNoSenseIsAskedAbout() {
        for call: [String: Any] in [[:], ["kind": 3, "title": 4, "rawInput": "x", "locations": "y", "content": 1], ["kind": "read", "locations": [["path": 3], [:]]]] {
            #expect(!ask(call).isCovered(by: .edits, folder: "/tmp"))
            #expect(!ask(call).title.isEmpty)
        }
    }

    @Test func openCodeAsksAboutWhatLiesElsewhere() throws {
        let agent = try #require(ProtocolAgent.named("opencode"))
        for access in [AgentChatEngine.Access.looks, .edits] {
            let text = try #require(agent.environment(access)["OPENCODE_CONFIG_CONTENT"])
            let json = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: [String: Any]])
            #expect(json["permission"]?["external_directory"] as? String == "ask" && json["permission"]?["bash"] as? String == "ask")
        }
        // The last rule that fits is the one that counts.
        let edits = try #require(agent.environment(.edits)["OPENCODE_CONFIG_CONTENT"])
        let all = try #require(edits.range(of: #""*":"allow""#)), git = try #require(edits.range(of: #""*.git/*":"ask""#))
        #expect(all.upperBound < git.lowerBound)
    }
}
