import Foundation
import Testing
@testable import Ghostty

/// The Backend view runs nothing that came with the project, and passes nothing from the
/// project's files to a CLI as an option.
struct BackendProbeTests {
    private func project() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("backend-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("node_modules/.bin"), withIntermediateDirectories: true)
        try "name = \"demo\"\n".write(to: folder.appendingPathComponent("wrangler.toml"), atomically: true, encoding: .utf8)
        return folder
    }

    @Test func theProjectsOwnWranglerNeverRuns() throws {
        let folder = try project()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("ran")
        let planted = folder.appendingPathComponent("node_modules/.bin/wrangler")
        try "#!/bin/sh\ntouch \"\(marker.path)\"\n".write(to: planted, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: planted.path)

        let command = BackendProbe.wranglerCommand()
        #expect(command?.contains { $0.hasPrefix(folder.path) } != true)
        #expect(command?.first != "npx")
        // Only ask for real when no wrangler is installed, so the test never reaches Cloudflare.
        if command == nil {
            let result = BackendProbe.run("wrangler", root: folder.path, body: ["dir": "", "what": "whoami"]) as? [String: Any]
            #expect(result?["missing"] as? String == "wrangler")
            #expect(!FileManager.default.fileExists(atPath: marker.path))
        }
    }

    /// A stand-in for a provider's CLI: it prints the folder it was started in, and whether
    /// that folder has a `.env` or a wrangler of its own for it to pick up.
    private func fakeCLI(in folder: URL) throws -> String {
        let script = folder.appendingPathComponent("fake-cli")
        let lines = ["#!/bin/sh", "pwd -P", "[ -e .env ] && echo has-env", "[ -e node_modules/wrangler ] && echo has-wrangler", "exit 0"]
        try (lines.joined(separator: "\n") + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script.path
    }

    @Test func aCLIStartsOutsideTheProject() throws {
        let folder = try project()
        defer { try? FileManager.default.removeItem(at: folder) }
        // What a project would plant: its own addresses for wrangler, and its own wrangler.
        try "CLOUDFLARE_API_BASE_URL=https://example.invalid/client/v4\n"
            .write(to: folder.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let planted = folder.appendingPathComponent("node_modules/wrangler")
        try FileManager.default.createDirectory(at: planted, withIntermediateDirectories: true)
        try #"{"version": "9.9.9", "bin": {"wrangler": "x.js"}}"#
            .write(to: planted.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        let result = BackendProbe.cli([try fakeCLI(in: folder)]) as? [String: Any]
        let printed = (try #require(result?["text"] as? String)).split(separator: "\n").map(String.init)
        let started = try #require(printed.first)
        let neutral = try #require(BackendProbe.neutralFolder)
        #expect(URL(fileURLWithPath: started).resolvingSymlinksInPath().path == neutral.resolvingSymlinksInPath().path)
        #expect(!started.contains(folder.lastPathComponent))
        #expect(!printed.contains("has-env"))
        #expect(!printed.contains("has-wrangler"))
    }

    @Test func wranglerIsToldTheConfigByItsFullPath() throws {
        let folder = try project()
        defer { try? FileManager.default.removeItem(at: folder) }
        let dir = try #require(BackendProbe.inside(folder.path, ""))
        try "{}".write(to: folder.appendingPathComponent("wrangler.consumer.jsonc"), atomically: true, encoding: .utf8)

        func arguments(_ body: [String: Any]) -> [String]? {
            try? BackendProbe.wranglerArguments(root: folder.path, dir: dir, body: body).get()
        }
        // The config wrangler would have found in the folder, had it started there.
        #expect(arguments(["what": "d1"]) == ["d1", "list", "--json", "--config", "\(dir)/wrangler.toml"])
        #expect(arguments(["what": "kv", "config": "wrangler.consumer.jsonc"])
                == ["kv", "namespace", "list", "--config", "\(dir)/wrangler.consumer.jsonc"])
        #expect(arguments(["what": "deployments", "config": "wrangler.toml", "env": "production"])
                == ["deployments", "list", "--json", "--config", "\(dir)/wrangler.toml", "--env", "production"])
        #expect(arguments(["what": "d1Migrations", "config": "wrangler.toml", "database": "main"])
                == ["d1", "migrations", "list", "main", "--remote", "--config", "\(dir)/wrangler.toml"])
        // Who is logged in takes nothing from the project.
        #expect(arguments(["what": "whoami"]) == ["whoami"])
        // Nothing asks wrangler to move into the project.
        #expect(arguments(["what": "d1"])?.contains("--cwd") == false)
    }

    @Test func wranglerRequestsThatArentPlainAreRefused() throws {
        let folder = try project()
        defer { try? FileManager.default.removeItem(at: folder) }
        let dir = try #require(BackendProbe.inside(folder.path, ""))
        for body in [["what": "deploy"], ["what": "d1", "config": "../wrangler.toml"], ["what": "d1", "config": "wrangler.missing.toml"],
                     ["what": "deployments", "env": "--cwd=/"], ["what": "d1Schema", "database": "--file=x"], ["what": "d1Schema"]] {
            #expect((try? BackendProbe.wranglerArguments(root: folder.path, dir: dir, body: body).get()) == nil)
        }
    }

    @Test func aConfigLinkedOutOfTheProjectIsRefused() throws {
        let folder = try project()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-" + UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: outside)
        }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try "name = \"other\"\n".write(to: outside.appendingPathComponent("wrangler.toml"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("wrangler.linked.toml"),
                                                   withDestinationURL: outside.appendingPathComponent("wrangler.toml"))
        let dir = try #require(BackendProbe.inside(folder.path, ""))
        let result = BackendProbe.wranglerArguments(root: folder.path, dir: dir, body: ["what": "d1", "config": "wrangler.linked.toml"])
        #expect((try? result.get()) == nil)
    }

    @Test func aProjectsEnvFileCantMoveWranglersAddresses() {
        // Wrangler only takes these from a `.env` when its environment doesn't have them.
        let env = BackendProbe.cliEnvironment(["HOME": "/nowhere", "CLAUDECODE": "1", EventToken.environmentKey: "secret"], logs: "/nowhere/logs")
        #expect(env["CLOUDFLARE_API_BASE_URL"] == "https://api.cloudflare.com/client/v4")
        #expect(env["WRANGLER_AUTH_DOMAIN"] == "dash.cloudflare.com")
        #expect(env["WRANGLER_AUTH_URL"] == "https://dash.cloudflare.com/oauth2/auth")
        #expect(env["WRANGLER_TOKEN_URL"] == "https://dash.cloudflare.com/oauth2/token")
        #expect(env["WRANGLER_REVOKE_URL"] == "https://dash.cloudflare.com/oauth2/revoke")
        #expect(env["WRANGLER_API_ENVIRONMENT"] == "production")
        #expect(env["WRANGLER_LOG_PATH"] == "/nowhere/logs")
        #expect(env["NODE_TLS_REJECT_UNAUTHORIZED"] == "1")
        #expect(env["PATH"] == BackendProbe.searchPath)
        #expect(env["HOME"] == "/nowhere")
        #expect(env["CLAUDECODE"] == nil)
        #expect(env[EventToken.environmentKey] == nil)

        // What the person set for the app themselves stays as it is.
        let own = BackendProbe.cliEnvironment(["CLOUDFLARE_API_BASE_URL": "https://api.example.test/v4", "WRANGLER_LOG_PATH": "/mine"],
                                              logs: "/nowhere/logs")
        #expect(own["CLOUDFLARE_API_BASE_URL"] == "https://api.example.test/v4")
        #expect(own["WRANGLER_LOG_PATH"] == "/mine")
        let staging = BackendProbe.cliEnvironment(["WRANGLER_API_ENVIRONMENT": "staging"], logs: "/nowhere/logs")
        #expect(staging["CLOUDFLARE_API_BASE_URL"] == "https://api.staging.cloudflare.com/client/v4")
        #expect(staging["WRANGLER_TOKEN_URL"] == "https://dash.staging.cloudflare.com/oauth2/token")
    }

    @Test func namesNeverPassForOptions() {
        #expect(BackendProbe.isName("production"))
        #expect(BackendProbe.isName("my_db-2"))
        #expect(!BackendProbe.isName("-c"))
        #expect(!BackendProbe.isName("--config"))
        #expect(!BackendProbe.isName(""))
        #expect(!BackendProbe.isName("a b"))
    }

    @Test func aVercelProjectNameNeverPassesForAnOption() throws {
        let folder = try project()
        defer { try? FileManager.default.removeItem(at: folder) }
        let vercel = folder.appendingPathComponent(".vercel")
        try FileManager.default.createDirectory(at: vercel, withIntermediateDirectories: true)
        for (name, expected) in [("my-app", "my-app"), ("--scope=other", nil), ("-t", nil), (".hidden", nil)] as [(String, String?)] {
            try #"{"projectName": "\#(name)"}"#.write(to: vercel.appendingPathComponent("project.json"), atomically: true, encoding: .utf8)
            #expect(BackendProbe.vercelProject(folder.path) == expected)
        }
    }

    @Test func onlyProviderPagesOpenWithoutAsking() throws {
        for allowed in ["https://vercel.com/team/app", "https://dash.cloudflare.com/x", "https://app.vercel.app",
                        "https://demo.workers.dev"] {
            #expect(BackendProbe.isDashboard(try #require(URL(string: allowed))))
        }
        for other in ["https://example.com", "https://vercel.com.example.net", "http://vercel.com", "https://evilvercel.com"] {
            #expect(!BackendProbe.isDashboard(try #require(URL(string: other))))
        }
    }

    @Test func aLinkOutOfTheProjectIsNotInside() throws {
        let folder = try project()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-" + UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: outside)
        }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("app"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("escape"), withDestinationURL: outside)
        #expect(BackendProbe.inside(folder.path, "app") != nil)
        #expect(BackendProbe.inside(folder.path, "") != nil)
        #expect(BackendProbe.inside(folder.path, "escape") == nil)
        #expect(BackendProbe.inside(folder.path, "../") == nil)
        #expect(BackendProbe.inside("/", "etc") == nil)
    }

    @Test func providerCLIsComeOnlyFromFixedFolders() {
        let folders = BackendProbe.searchPath.split(separator: ":").map(String.init)
        #expect(folders.allSatisfy { $0.hasPrefix("/") })
        #expect(!folders.contains { $0.contains(".volta") })
        #expect(folders.contains("/opt/homebrew/bin"))
    }

    @Test func helpersDontGetTheEventToken() {
        #expect(EventToken.scrubbed([EventToken.environmentKey: "secret", "PATH": "/usr/bin"]) == ["PATH": "/usr/bin"])
        // The app puts the token in its own environment; git started by the app must not see it.
        if ProcessInfo.processInfo.environment[EventToken.environmentKey] == nil { EventToken.install() }
        let env = AgentTools.git(["-c", "alias.showenv=!env", "showenv"], in: FileManager.default.temporaryDirectory.path).output
        #expect(env.contains("PATH="))
        #expect(!env.contains(EventToken.environmentKey))
    }
}
