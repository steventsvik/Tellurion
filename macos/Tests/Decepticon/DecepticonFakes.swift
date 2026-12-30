import CryptoKit
import Foundation

@testable import Ghostty

/// Stand-ins for Decepticon in tests: a folder of its own, and a launcher that is a shell
/// script the test writes. It records how it was called and answers from a table. Nothing of
/// Decepticon's is ever run and nothing is fetched.
struct DecepticonFake {
    let root: URL
    var home: URL { root.appendingPathComponent(".decepticon") }
    var launcher: URL { root.appendingPathComponent("bin/decepticon") }
    var log: URL { root.appendingPathComponent("calls.log") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("decepticon-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
    }

    /// The "now" of every test that compares times: a whole second, never the real clock, so
    /// nothing depends on when a second ticks or how long the machine takes.
    static let fixedNow = Date(timeIntervalSince1970: 1_900_000_000)

    func remove() { try? FileManager.default.removeItem(at: root) }

    /// Writes the launcher. It logs its arguments, a line a call, and speaks just enough MCP
    /// on `mcp serve` to answer a start with `answer`.
    func writeLauncher(answer: String = #"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"{\"thread_id\":\"thread-1\"}"}],"isError":false}}"#) throws {
        let script = """
        #!/bin/sh
        echo "$*" >> '\(log.path)'
        case "$1" in
          --version) echo "Decepticon 2.2.2" ;;
          status) echo '[{"Service":"litellm","State":"running","Health":"healthy"}]' ;;
          mcp)
            while IFS= read -r line; do
              case "$line" in
                *'"id":1'*) echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{},"serverInfo":{"name":"fake","version":"0"}}}' ;;
                *'"id":2'*) printf '%s\\n' "$line" >> '\(log.path)'
                            echo 'not json at all'
                            echo '{"jsonrpc":"2.0","method":"notifications/message","params":{}}'
                            echo '\(answer)' ;;
              esac
            done ;;
        esac
        exit 0
        """
        try script.write(to: launcher, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
    }

    /// Stand-ins for the release's two configuration files, with the hashes they really have.
    static let stackContents = ["docker-compose.yml": "services: {}\n", "config/litellm.yaml": "model_list: []\n"]
    static var stackFiles: [DecepticonStack.File] {
        stackContents.sorted { $0.key > $1.key }.map { path, text in
            DecepticonStack.File(path: path, sha256: SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined())
        }
    }

    /// Puts the stand-in files and the version marker in `home`, as a finished install leaves them.
    static func writeStack(to home: URL, version: String = DecepticonPin.version) throws {
        for (path, text) in stackContents {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        try (version + "\n").write(to: DecepticonStack.versionFile(home: home), atomically: true, encoding: .utf8)
    }

    var calls: [String] {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func writeEnv(_ text: String) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try text.write(to: home.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
    }

    func writeScope(name: String, targets: [String], exclusions: [String] = []) throws {
        let plan = home.appendingPathComponent("workspace/\(name)/plan")
        try FileManager.default.createDirectory(at: plan, withIntermediateDirectories: true)
        let object: [String: Any] = ["engagement_name": name, "machine_enforcement": ["in_scope": targets, "out_of_scope": exclusions]]
        try JSONSerialization.data(withJSONObject: object).write(to: plan.appendingPathComponent("roe.json"))
    }

    func writeRequests(name: String, _ rows: [[String: Any]]) throws {
        let folder = DecepticonApprovals.folder(name: name, home: home)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = try rows.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
        try (text + "\n").write(to: folder.appendingPathComponent("requests.jsonl"), atomically: true, encoding: .utf8)
    }

    static func request(_ id: String, created: Date = Date(), timeout: Double = 300, tool: String = "secretsdump",
                        agent: String = "postexploit", reason: String = "Credential dumping") -> [String: Any] {
        ["kind": "approval_request", "request_id": id, "engagement_name": "lab", "agent_name": agent, "tool_name": tool,
         "tool_args_redacted": ["target": "10.0.0.5"], "reason": reason, "created_at": created.timeIntervalSince1970,
         "matched_rule": ["timeout_seconds": timeout, "default_on_timeout": "deny"]]
    }

    /// A form with nothing in the way of launching it.
    static func form(_ name: String = "lab") -> DecepticonLaunch {
        var form = DecepticonLaunch()
        form.name = name
        form.target = "https://staging.example.com/login"
        form.alsoInScope = "10.0.0.0/24, api.example.com"
        form.outOfScope = "payments.example.com"
        form.goal = "Find what an outsider can reach."
        form.authorized = true
        return form
    }
}
