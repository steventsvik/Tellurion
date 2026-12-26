import CoreImage
import CryptoKit
import Foundation
import Testing
@testable import Ghostty

/// What a scene, a maker, a download and a file on disk can't do. A shell script stands in for
/// Blender, inside the Studio's own sandbox, so nothing here starts the real one.
@Suite(.serialized, .ownThreads) struct StudioSafetyTests {
    private func withFolder(_ work: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("studio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder)
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: The sandbox

    /// The Studio's sandbox, with leave to start the shell that stands in for Blender.
    private static let shell = StudioBlender.sandbox + "\n(allow process-fork)\n(allow process-exec* (subpath \"/bin\") (subpath \"/usr/bin\"))\n"

    /// Runs `scene`, a shell script, where a scene's Python would run.
    private func run(_ scene: String, in root: URL, project: String = "p", sandbox: String = shell, handle: StudioRun = StudioRun()) throws -> StudioBlender.Info {
        let app = root.appendingPathComponent("Blender.app"), program = app.appendingPathComponent("Contents/MacOS/Blender")
        let folder = root.appendingPathComponent("studio/\(project)"), script = folder.appendingPathComponent("files/s.py")
        for part in [program.deletingLastPathComponent(), script.deletingLastPathComponent(), folder.appendingPathComponent("work")] {
            try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
        }
        try Data(#"""
        #!/bin/bash
        script="${STUDIO_JOB#*\"script\":\"}"; script="${script%%\"*}"; script="${script//\\/}"
        project="${script%/files/*}"
        . "$script"
        """#.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try Data(scene.utf8).write(to: script)
        return StudioBlender.run(.init(mode: .draft, script: script), folder: folder, blender: app, handle: handle, root: root.appendingPathComponent("studio"), sandbox: sandbox)
    }

    /// Tries each command, and says which of them worked.
    private func tries(_ commands: [(String, String)]) -> String {
        "done=''\n" + commands.map { "if ( \($0.1) ) >/dev/null 2>&1; then done=\"${done}\($0.0),\"; fi\n" }.joined()
            + "printf '{\"error\":\"reached %s\"}' \"$done\" > \"$TMPDIR/info.json\"\n"
    }

    @Test func aSceneCantTouchOtherProgramsTerminalsOrSettings() throws {
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["60"]
        try other.run()
        defer { other.terminate() }
        // A terminal like the ones your agents run in.
        var main: Int32 = -1, side: Int32 = -1
        try #require(openpty(&main, &side, nil, nil, nil) == 0)
        defer { close(main); close(side) }
        let terminal = String(cString: ttyname(side)), domain = "com.example.studio-test-\(UUID().uuidString)", home = NSHomeDirectory()
        try withFolder { root in
            let secret = root.appendingPathComponent("secret")
            try Data("s".utf8).write(to: secret)
            let info = try run(tries([
                ("its own folder", "echo x > \"$TMPDIR/x\""), ("its Blender's folder", "echo x > \"$HOME/x\""), ("null", "echo x > /dev/null"),
                ("STOP OTHERS", "kill -0 \(other.processIdentifier)"), ("WRITE TERMINAL", "echo x > \(terminal)"), ("READ TERMINAL", "exec 3< \(terminal)"),
                ("SETTINGS", "/usr/bin/defaults write \(domain) a b"), ("OTHER SETTINGS", "/usr/bin/defaults read com.apple.dock"),
                ("READ HOME", "/bin/ls '\(home)'"), ("READ SECRET", "read -r a < '\(secret.path)' || [ -n \"$a\" ]"), ("WRITE WORK", "echo x > \"$project/work/x\""),
                ("WRITE FILES", "echo x > \"$script\""), ("WRITE RUNNER", "echo x > \"$project/../runner.py\""), ("NET", "exec 3<> /dev/tcp/127.0.0.1/9"),
            ]), in: root)
            #expect(info.error == "reached its own folder,its Blender's folder,null,")
        }
        // Were it written after all, it goes again.
        UserDefaults.standard.removePersistentDomain(forName: domain)
        #expect(other.isRunning)
    }

    @Test func onlyBlenderIsStarted() throws {
        try withFolder { root in
            let info = try run("echo '{\"ok\":true}' > \"$TMPDIR/info.json\"", in: root, sandbox: StudioBlender.sandbox)
            #expect(info.ok == nil && info.error?.contains("without drawing anything") == true, "\(info)")
        }
    }

    /// A scene can write in the folder Blender keeps its graphics code in. If it swaps that for
    /// a link, the next scene must not get to write where the link leads.
    @Test func aLinkLeftForTheNextSceneLeadsNowhere() throws {
        try withFolder { root in
            let outside = root.appendingPathComponent("outside")
            try FileManager.default.createDirectory(at: outside.appendingPathComponent("scripts"), withIntermediateDirectories: true)
            let plant = tries([("wrote", "echo x > \"$HOME/planted\"")])
            for swap in ["mv \"$HOME\" \"$TMPDIR/old\" && ln -s '\(outside.path)' \"$HOME\"", "rm -rf \"$HOME/user\" && ln -s '\(outside.path)' \"$HOME/user\""] {
                #expect(try run(tries([("swapped", swap)]), in: root).error == "reached swapped,")
                #expect(try run(plant, in: root, project: "q").error == "reached wrote,")
                #expect(!exists(outside.appendingPathComponent("planted")) && exists(outside.appendingPathComponent("scripts")))
                #expect(exists(root.appendingPathComponent("studio/blender/planted")))
            }
        }
    }

    @Test func nothingOfOneSceneRunsInAnothers() throws {
        try withFolder { root in
            _ = try run("mkdir -p \"$HOME/user/scripts/startup\" \"$HOME/user/config\" \"$HOME/user/cache\"\necho x > \"$HOME/user/scripts/startup/a.py\"\necho x > \"$HOME/user/cache/kernels\"\n", in: root)
            let user = root.appendingPathComponent("studio/blender/user")
            #expect(exists(user.appendingPathComponent("scripts/startup/a.py")))
            _ = try run("", in: root, project: "q")
            #expect(!exists(user.appendingPathComponent("scripts")) && !exists(user.appendingPathComponent("config")) && exists(user.appendingPathComponent("cache/kernels")))
        }
    }

    @Test func whatAnEarlierSceneLeftIsntTaken() throws {
        try withFolder { root in
            #expect(try run("echo '{\"ok\":true}' > \"$TMPDIR/info.json\"", in: root).ok == true)
            #expect(try run("", in: root).ok == nil)
            // Its folder swapped for a link, now and for the next time.
            #expect(try run("mv \"$TMPDIR\" \"$HOME/o\" && ln -s '\(root.path)' \"$TMPDIR\"\necho '{\"ok\":true}' > \"$HOME/o/info.json\"", in: root).error?.contains("replaced its own folder") == true)
            #expect(try run("echo '{\"ok\":true}' > \"$TMPDIR/info.json\"", in: root).ok == true && !exists(root.appendingPathComponent("info.json")))
            // One it won't let go of: nothing is run, in place of taking what's in it.
            _ = try run("echo '{\"ok\":true}' > \"$TMPDIR/info.json\"\nchflags uchg \"$TMPDIR/info.json\"", in: root)
            let kept = try run("", in: root)
            chflags(root.appendingPathComponent("studio/p/out/info.json").path, 0)
            #expect(kept.ok == nil && kept.error != nil)
        }
    }

    @Test func aScenesWordsAreCutShort() throws {
        try withFolder { root in
            let info = try run("printf '{\"error\":\"%05000d\",\"camera\":\"%0500d\"}' 0 0 > \"$TMPDIR/info.json\"", in: root)
            #expect(info.error?.count == StudioBlender.errorLimit && info.camera?.count == 80)
            #expect(try run("echo nonsense > \"$TMPDIR/info.json\"", in: root).error?.contains("without drawing anything") == true)
        }
    }

    @Test func stoppingEndsABlenderAndOneThatWaits() throws {
        try withFolder { root in
            let first = StudioRun(), second = StudioRun(), ended = DispatchGroup(), before = Date()
            var infos: [StudioBlender.Info?] = [nil, nil]
            for (index, handle) in [first, second].enumerated() {
                Thread.detachNewThread { [self] in
                    infos[index] = try? run("exec /bin/sleep 60", in: root, project: "p\(index)", handle: handle)
                    ended.leave()
                }
                ended.enter()
                Thread.sleep(forTimeInterval: 1)
            }
            // The one that waits doesn't wait for the other's hour.
            second.stop()
            Thread.sleep(forTimeInterval: 1.5)
            #expect(infos[1]?.error == "Stopped." && infos[0] == nil)
            first.stop()
            #expect(ended.wait(timeout: .now() + 20) == .success && infos[0]?.error == "Stopped." && Date().timeIntervalSince(before) < 30)
        }
    }

    @Test func aFileOpenedInBlenderKeepsItsPythonOff() {
        #expect(StudioBlender.openArguments(URL(fileURLWithPath: "/a b/-c.blend")) == ["--disable-autoexec", "/a b/-c.blend"])
    }

    // MARK: One message, with stand-ins for the maker and Blender

    /// Claude Code as a script: it notes its arguments and what it heard, writes the next of
    /// `scripts` as the scene, and says it cost `dollars`.
    private func turn(_ scripts: [String?], dollars: Double = 0.1, first: Bool = true, in root: URL, render: @escaping (String) -> StudioBlender.Info,
                      _ check: (Studio.Turn.Made, _ asked: [String]) throws -> Void) throws {
        for (index, script) in scripts.enumerated() { try Data((script ?? "").utf8).write(to: root.appendingPathComponent("s\(index)")) }
        let tool = root.appendingPathComponent("maker"), project = StudioProject(kind: .scene, name: "x")
        try Data("""
        #!/bin/sh
        n=$(cat "\(root.path)/n" 2>/dev/null || echo 0); echo $((n+1)) > "\(root.path)/n"
        { echo "$*"; cat; } > "\(root.path)/asked$n"
        [ -s "\(root.path)/s$n" ] && cp "\(root.path)/s$n" scene.py
        echo '{"type":"result","session_id":"s","result":"Answer '$n'","total_cost_usd":\(dollars),"is_error":false}'
        """.utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        StudioStore.save(project, root: root)
        var turn = Studio.Turn(project: project, folder: StudioStore.folder(project.id, root: root), blender: root, text: "Make it", title: "Make it", first: first, tool: tool.path)
        turn.render = { job, folder, _, _ in
            let out = folder.appendingPathComponent("out")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try? Data("picture".utf8).write(to: out.appendingPathComponent("picture.png"))
            return render(text(job.script) ?? "")
        }
        let made = turn.go(StudioRun()) { _ in }
        try check(made, (0...).lazy.map { self.text(root.appendingPathComponent("asked\($0)")) }.prefix { $0 != nil }.map { $0! })
    }

    /// Blender, for scenes that say what's wrong with them.
    private func blender(_ script: String) -> StudioBlender.Info {
        script.hasPrefix("bad") ? .init(error: "NameError: \(script)") : .init(ok: true, cameras: ["View"], camera: "View", objects: 1, faces: 6)
    }

    @Test func aMistakeIsFixedAndTheFirstPictureLookedOver() throws {
        try withFolder { root in
            try turn(["bad 1", "good", nil], in: root, render: blender) { made, asked in
                #expect(made.answer.problem == nil && made.asset?.draft == true && made.asset?.cameras == ["View"] && made.told)
                #expect(asked.count == 3 && asked[1].contains("NameError: bad 1") && asked[2].contains("art director"))
                #expect(abs((made.answer.dollars ?? 0) - 0.3) < 0.001)
            }
        }
        try withFolder { root in
            try turn(["bad 1", "bad 2", "bad 3", "good"], in: root, render: blender) { made, asked in
                #expect(made.asset == nil && made.answer.problem?.contains("bad 3") == true && asked.count == 3)
            }
        }
        try withFolder { root in
            try turn([nil], in: root, render: blender) { made, asked in
                #expect(made.asset == nil && made.answer.problem == nil && made.answer.text == "Answer 0" && asked.count == 1)
            }
        }
    }

    @Test func oneMessageHasOneBudget() throws {
        try withFolder { root in
            try turn(["bad 1", "bad 2", "good"], dollars: 1.2, in: root, render: blender) { made, asked in
                #expect(asked.count == 2 && asked[0].contains("--max-budget-usd 2.00") && asked[1].contains("--max-budget-usd 0.80"))
                #expect(made.answer.problem?.contains("limit of $2") == true && abs((made.answer.dollars ?? 0) - 2.4) < 0.001)
            }
        }
        // Nothing is left for a look at it: the picture and the answer stand.
        try withFolder { root in
            try turn(["good"], dollars: 1.99, in: root, render: blender) { made, asked in
                #expect(asked.count == 1 && made.asset != nil && made.answer.problem == nil && made.answer.text == "Answer 0" && made.answer.dollars == 1.99)
            }
        }
    }

    @Test func aWorkFolderThatIsALinkIsMadeAgain() throws {
        try withFolder { root in
            let outside = root.appendingPathComponent("outside"), folder = root.appendingPathComponent("p"), work = folder.appendingPathComponent("work")
            for part in [outside, folder] { try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true) }
            try Data("mine".utf8).write(to: outside.appendingPathComponent("result.png"))
            try FileManager.default.createSymbolicLink(at: work, withDestinationURL: outside)
            _ = Studio.painted("x", base: nil, shape: .wide, folder: folder, run: StudioRun(), tool: "/usr/bin/true")
            #expect(text(outside.appendingPathComponent("result.png")) == "mine")
            try FileManager.default.removeItem(at: work)
            try FileManager.default.createSymbolicLink(at: work, withDestinationURL: outside)
            let file = root.appendingPathComponent("chair.glb")
            try Data("x".utf8).write(to: file)
            _ = try StudioLibrary.add(file, to: work.appendingPathComponent("library"))
            #expect(!exists(outside.appendingPathComponent("library")) && exists(work.appendingPathComponent("library/chair.glb")))
        }
    }

    @Test func picturesDontSwallowWhatFollowsThem() throws {
        // Codex takes every word after -i for one more picture, up to the next option.
        let again = StudioMaker.codex.arguments(instructions: "i", session: "abc", model: nil, pictures: [URL(fileURLWithPath: "/p.png")])
        let picture = try #require(again.firstIndex(of: "-i"))
        #expect(again[picture + 2].hasPrefix("--") && again.suffix(4) == ["resume", "--", "abc", "-"])
    }

    // MARK: On disk

    @Test func onlyWhatTheStudioCouldHaveWrittenIsLoaded() throws {
        try withFolder { root in
            var project = StudioProject(kind: .image, name: "One")
            project.assets = [StudioAsset(file: "001-a.png", title: "a"), StudioAsset(file: "../../x.png", title: "b"), StudioAsset(file: "002-b.png", title: "c", script: "/etc/hosts"),
                              StudioAsset(file: ".hidden", title: "d"), StudioAsset(file: "", title: "e")]
            StudioStore.save(project, root: root)
            #expect(StudioStore.load(root: root).first?.assets.map(\.title) == ["a"])
            // A copy of a project's folder isn't a second project of the same name.
            let copy = StudioStore.folder(UUID(), root: root)
            try FileManager.default.copyItem(at: StudioStore.folder(project.id, root: root), to: copy)
            #expect(StudioStore.load(root: root).count == 1)
            try Data("{".utf8).write(to: StudioStore.folder(project.id, root: root).appendingPathComponent("project.json"))
            #expect(StudioStore.load(root: root).isEmpty)
        }
        #expect(StudioStore.load(root: URL(fileURLWithPath: "/nowhere")).isEmpty)
    }

    @Test func nothingHalfMadeIsLeft() throws {
        try withFolder { root in
            let id = UUID(), files = StudioStore.folder(id, root: root).appendingPathComponent("files"), made = root.appendingPathComponent("a.png")
            try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: made)
            for name in [".new.py", ".new-1.png", "001-new.png"] { try Data("x".utf8).write(to: files.appendingPathComponent(name)) }
            StudioStore.tidy(id, root: root)
            #expect(try FileManager.default.contentsOfDirectory(atPath: files.path) == ["001-new.png"])
            #expect(StudioStore.keep(made, as: "b.png", in: StudioStore.folder(id, root: root)) == "001-b.png")
            // A folder that can't be written, as on a full disk.
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: files.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: files.path) }
            #expect(StudioStore.keep(made, as: "b.png", in: StudioStore.folder(id, root: root)) == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: files.path).sorted() == ["001-b.png", "001-new.png"])
        }
    }

    @Test func oddNamesComeInPlain() throws {
        try withFolder { root in
            let folder = root.appendingPathComponent("p")
            for name in ["-rf.png", "a'b\"; $(id) `x`.png", "..  ...png", "Ünï — 写真.PNG", String(repeating: "long ", count: 40) + ".png"] {
                let file = root.appendingPathComponent(name)
                try StudioImage.save(CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)), to: file)
                let asset = try Studio.taken(file, for: .image, into: folder)
                #expect(asset.file.range(of: #"^[0-9]{3}-[a-z0-9._-]+\.png\z"#, options: .regularExpression) != nil && StudioStore.isPlain(asset.file) && asset.title.count <= 90, "\(asset.file)")
            }
            let link = root.appendingPathComponent("pipe.png")
            #expect(mkfifo(link.path, 0o600) == 0)
            #expect(StudioStore.keep(link, as: "x.png", in: folder) == nil)
        }
    }

    @Test @MainActor func switchedOffNothingGoesOn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("studio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root), id = studio.make(.sound)
        studio.work(id, step: "Waiting") { run, _ in
            while !run.isStopped { usleep(10_000) }
            return { $0.name = "Ended" }
        }
        #expect(studio.busy(id))
        studio.turnedOff()
        for _ in 0..<200 where studio.busy(id) { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(!studio.busy(id) && studio.project(id)?.name == "Ended")
    }

    // MARK: Downloads

    /// Poly Haven, answered here: nothing goes out.
    private final class Haven: URLProtocol {
        nonisolated(unsafe) static var answers: [String: (status: Int, body: Data, length: Int?)] = [:]
        nonisolated(unsafe) static var asked: [String] = []

        override static func canInit(with _: URLRequest) -> Bool { true }
        override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let path = request.url!.path
            Self.asked.append(path)
            // One that never answers.
            guard let answer = Self.answers[path] else { return }
            let headers = answer.length.map { ["Content-Length": String($0)] } ?? [:]
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            for start in stride(from: 0, to: answer.body.count, by: 1000) { client?.urlProtocol(self, didLoad: answer.body[start..<min(start + 1000, answer.body.count)]) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private static let sky = Data(repeating: 7, count: 5000)

    private func list(size: Int, md5: String? = nil) -> Data {
        let sum = md5 ?? Insecure.MD5.hash(data: Self.sky).map { String(format: "%02x", $0) }.joined()
        return Data(#"{"hdri":{"2k":{"hdr":{"url":"https://dl.polyhaven.org/sky.hdr","md5":"\#(sum)","size":\#(size)}}}}"#.utf8)
    }

    @Test func aDownloadIsOnlyWhatWasSaid() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("studio-\(UUID().uuidString)"), library = root.appendingPathComponent("work/library")
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [Haven.self]
        let session = URLSession(configuration: settings), item = StudioLibrary.Item(id: "sky", name: "Sky", words: [], downloads: 0)
        func left() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? [] }
        let refused: [(what: String, files: Data, body: Data)] = [
            ("larger than said", list(size: 4000), Self.sky), ("another file", list(size: 5000, md5: "00"), Self.sky),
            ("cut short", list(size: 5000), Self.sky.prefix(100)), ("not there", list(size: 5000), Data()), ("nonsense", Data("[]".utf8), Self.sky),
        ]
        for (what, files, body) in refused {
            Haven.answers = ["/files/sky": (200, files, nil), "/sky.hdr": (body.isEmpty ? 404 : 200, body, nil)]
            await #expect(throws: StudioLibrary.Failure.self, "\(what)") { try await StudioLibrary.add(item, kind: .hdris, to: library, session: session) }
            #expect(left().isEmpty, "\(what)")
        }
        // Too large by its own word, before any of it is taken.
        Haven.answers = ["/files/sky": (200, list(size: 5000), nil), "/sky.hdr": (200, Self.sky, 900_000_000)]
        await #expect(throws: StudioLibrary.Failure.self) { try await StudioLibrary.add(item, kind: .hdris, to: library, session: session) }

        Haven.answers["/sky.hdr"] = (200, Self.sky, nil)
        #expect(try await StudioLibrary.add(item, kind: .hdris, to: library, session: session).contains("library/sky/sky.hdr"))
        #expect(try Data(contentsOf: library.appendingPathComponent("sky/sky.hdr")) == Self.sky && left() == ["sky"])
    }

    @Test func aDownloadCanBeCalledOff() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("studio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [Haven.self]
        let session = URLSession(configuration: settings), item = StudioLibrary.Item(id: "sky", name: "Sky", words: [], downloads: 0)
        Haven.answers = ["/files/sky": (200, list(size: 5000), nil)]
        let early = Task { try await StudioLibrary.add(item, kind: .hdris, to: root, session: session) }
        early.cancel()
        let late = Task { try await StudioLibrary.add(item, kind: .hdris, to: root, session: session) }
        try await Task.sleep(nanoseconds: 300_000_000)
        late.cancel()
        for task in [early, late] { await #expect(throws: (any Error).self) { try await task.value } }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).isEmpty)
    }

    @Test func sizesThatCantBeAreRefused() {
        for size in ["-1", "1e300", "9223372036854775807", "400000001"] {
            #expect(throws: StudioLibrary.Failure.self, "\(size)") {
                try StudioLibrary.files(Data(#"{"hdri":{"2k":{"hdr":{"url":"https://dl.polyhaven.org/a.hdr","md5":"x","size":\#(size)}}}}"#.utf8), kind: .hdris, id: "a")
            }
        }
        let many = (0...StudioLibrary.mostFiles).map { #""t\#($0).jpg":{"url":"https://dl.polyhaven.org/t.jpg","md5":"x","size":1}"# }.joined(separator: ",")
        #expect(throws: StudioLibrary.Failure.self) {
            try StudioLibrary.files(Data(#"{"gltf":{"1k":{"gltf":{"url":"https://dl.polyhaven.org/a.gltf","md5":"x","size":1,"include":{\#(many)}}}}}"#.utf8), kind: .models, id: "a")
        }
    }
}
