import AVFoundation
import AppKit
import Foundation
import Testing
@testable import Ghostty

@Suite(.ownThreads) struct StudioTests {
    private func withFolder(_ work: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("studio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder)
    }

    // MARK: Projects

    @Test func aProjectIsKept() throws {
        try withFolder { root in
            var project = StudioProject(kind: .scene, name: "One")
            project.messages = [StudioMessage(role: .agent, text: "Done.", dollars: 0.25), StudioMessage(role: .agent, text: "", problem: "No.", dollars: 0.5)]
            project.assets = [StudioAsset(file: "001-draft.png", title: "x", script: "001-scene.py")]
            #expect(StudioStore.save(project, root: root))
            try FileManager.default.createDirectory(at: root.appendingPathComponent("blender"), withIntermediateDirectories: true)
            #expect(StudioStore.load(root: root) == [project] && project.dollars == 0.75)
        }
        #expect(StudioProject.name(for: "A small reading corner: an armchair, a floor lamp and a window") == "A small reading corner")
        #expect(StudioProject.name(for: "Make the armchair dark green and add a small stack of books") == "Make the armchair dark green and add a")
        #expect(StudioProject.name(for: " \n ") == "Untitled")
        for shape in StudioProject.Shape.allCases {
            let size = shape.size(1280)
            #expect(size.width % 2 == 0 && size.height % 2 == 0 && max(size.width, size.height) == 1280)
        }
        #expect(StudioProject.Shape.tall.size(1280) == (720, 1280))
    }

    @Test func onlyAPlainFileIsTaken() throws {
        try withFolder { root in
            let secret = root.appendingPathComponent("secret"), link = root.appendingPathComponent("link.png"), empty = root.appendingPathComponent("empty")
            try Data("s".utf8).write(to: secret)
            try Data().write(to: empty)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)
            #expect(StudioStore.regular(link) == nil && StudioStore.regular(empty) == nil && StudioStore.regular(root) == nil && StudioStore.regular(secret, most: 0) == nil)
            #expect(StudioStore.keep(link, as: "a.png", in: root) == nil)
            #expect(StudioStore.keep(secret, as: "a.png", in: root) == "001-a.png" && StudioStore.keep(secret, as: "a.png", in: root) == "002-a.png")
        }
    }

    // MARK: The library

    @Test func theLibraryIsSearchedByEveryWord() throws {
        let items = try StudioLibrary.read(Data(#"{"chair_1":{"name":"Arm Chair","tags":["wood"],"categories":["Furniture"],"download_count":5},"oak":{"name":"Oak","tags":["armchair","wood"],"download_count":9},"../x":{"name":"Bad"}}"#.utf8))
        #expect(items.map(\.id) == ["oak", "chair_1"])
        #expect(StudioLibrary.matching("wood", in: items).count == 2 && StudioLibrary.matching("arm", in: items).map(\.id) == ["chair_1", "oak"])
        #expect(StudioLibrary.matching("wood furn", in: items).map(\.id) == ["chair_1"] && StudioLibrary.matching("sofa", in: items).isEmpty)
    }

    @Test func onlyItsOwnFilesInTheirOwnFolder() throws {
        func model(_ url: String, _ path: String) -> Data {
            Data(#"{"gltf":{"1k":{"gltf":{"url":"https://dl.polyhaven.org/a.gltf","md5":"x","size":10,"include":{"\#(path)":{"url":"\#(url)","md5":"y","size":5}}}}}}"#.utf8)
        }
        let good = try StudioLibrary.files(model("https://dl.polyhaven.org/t.jpg", "textures/t.jpg"), kind: .models, id: "a")
        #expect(good.map(\.path) == ["a.gltf", "textures/t.jpg"])
        for path in ["../t.jpg", "/etc/t", "a/../../b", ".ssh/x", "a//b"] {
            #expect(throws: (any Error).self, "\(path)") { try StudioLibrary.files(model("https://dl.polyhaven.org/t.jpg", path), kind: .models, id: "a") }
        }
        for url in ["http://dl.polyhaven.org/t", "https://dl.polyhaven.org.evil.com/t", "file:///etc/hosts", "https://evil.com/t"] {
            #expect(throws: (any Error).self, "\(url)") { try StudioLibrary.files(model(url, "t.jpg"), kind: .models, id: "a") }
        }
        #expect(throws: (any Error).self) { try StudioLibrary.files(Data("{}".utf8), kind: .hdris, id: "a") }
    }

    @Test func aFileOfYoursIsCopiedIn() throws {
        try withFolder { root in
            let file = root.appendingPathComponent("My Chair (1).GLB"), library = root.appendingPathComponent("library")
            try Data("x".utf8).write(to: file)
            #expect(try StudioLibrary.add(file, to: library).hasSuffix(".glb"))
            #expect(try StudioLibrary.add(file, to: library).hasSuffix("-2.glb"))
            #expect(throws: (any Error).self) { try StudioLibrary.add(URL(fileURLWithPath: "/bin/ls"), to: library) }
        }
    }

    // MARK: The maker

    @Test func theMakerCanOnlyWriteFiles() throws {
        let claude = StudioMaker.claude.arguments(instructions: "i", session: "abc", model: nil)
        #expect(claude.contains("Read,Edit,Write") && claude.contains("--strict-mcp-config") && claude.suffix(2) == ["--resume", "abc"])
        #expect(!StudioMaker.claude.arguments(instructions: "i", session: "-x", model: nil).contains("-x"))
        let codex = StudioMaker.codex.arguments(instructions: "i", session: nil, model: nil, pictures: [URL(fileURLWithPath: "/p.png")])
        #expect(codex.contains("workspace-write") && codex.contains("sandbox_workspace_write.network_access=false") && codex.prefix(4) == ["exec", "-i", "/p.png", "--json"] && codex.suffix(2) == ["--", "-"])
        var events = StudioMaker.Codex()
        for line in [#"{"type":"thread.started","thread_id":"t1"}"#, "nonsense", #"{"type":"error","message":"again"}"#,
                     #"{"type":"item.completed","item":{"type":"agent_message","text":"Done."}}"#, #"{"type":"turn.completed"}"#] { _ = events.take(Data(line.utf8)) }
        #expect(events.session == "t1" && events.text == "Done." && events.failure == nil)
    }

    /// A stand-in for Claude Code that writes what the test says, one script a message.
    private func maker(_ scripts: [String?], in folder: URL) throws -> String {
        for (index, script) in scripts.enumerated() { try (script ?? "").write(to: folder.appendingPathComponent("s\(index)"), atomically: true, encoding: .utf8) }
        let tool = folder.appendingPathComponent("maker")
        try """
        #!/bin/sh
        n=$(cat "\(folder.path)/n" 2>/dev/null || echo 0); echo $((n+1)) > "\(folder.path)/n"
        cat >> "\(folder.path)/heard"; echo "" >> "\(folder.path)/heard"
        [ -s "\(folder.path)/s$n" ] && cp "\(folder.path)/s$n" scene.py
        echo '{"type":"result","session_id":"s","result":"Answer '$n'","total_cost_usd":0.1,"is_error":false}'
        """.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return tool.path
    }

    private static let cube = "import bpy\nbpy.ops.mesh.primitive_cube_add()\nbpy.ops.object.light_add(type='SUN')\n"

    private func go(_ scripts: [String?], first: Bool = true, in root: URL, _ check: (Studio.Turn.Made, String) throws -> Void) throws {
        guard let blender = StudioBlender.find() else { return }
        let project = StudioProject(kind: .scene, name: "x")
        StudioStore.save(project, root: root)
        let turn = Studio.Turn(project: project, folder: StudioStore.folder(project.id, root: root), blender: blender, text: "Make it", title: "Make it", first: first,
                               tool: try maker(scripts, in: root))
        let made = turn.go(StudioRun()) { _ in }
        try check(made, (try? String(contentsOf: root.appendingPathComponent("heard"), encoding: .utf8)) ?? "")
    }

    @Test func aMistakeIsFixedWithoutYou() throws {
        try withFolder { root in
            try go(["import bpy\nbpy.data.nothing()\n", Self.cube, nil], in: root) { made, heard in
                #expect(made.answer.problem == nil && made.asset?.draft == true && made.asset?.model != nil && made.asset?.cameras == ["View"])
                #expect(heard.contains("couldn't be drawn") && heard.contains("line 2") && heard.contains("art director"))
                #expect(abs((made.answer.dollars ?? 0) - 0.3) < 0.001 && made.told)
            }
        }
    }

    @Test func itGivesUpAfterTwoTries() throws {
        try withFolder { root in
            try go(["1/0", "2/0", "3/0", Self.cube], in: root) { made, _ in
                #expect(made.asset == nil && made.answer.problem?.contains("ZeroDivisionError") == true)
            }
        }
    }

    @Test func aQuestionDrawsNothing() throws {
        try withFolder { root in
            try go([nil], in: root) { made, _ in #expect(made.asset == nil && made.answer.problem == nil && made.answer.text == "Answer 0") }
        }
    }

    // MARK: Blender

    /// Runs a script as a scene, if Blender is here.
    private func draw(_ script: String, mode: StudioBlender.Mode = .draft, frames: Int = 4, _ check: (StudioBlender.Info, URL) throws -> Void) throws {
        guard let blender = StudioBlender.find() else { return }
        try withFolder { root in
            let folder = root.appendingPathComponent("p"), file = folder.appendingPathComponent("files/s.py")
            for part in ["files", "work"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(part), withIntermediateDirectories: true) }
            try script.write(to: file, atomically: true, encoding: .utf8)
            try check(StudioBlender.run(.init(mode: mode, script: file, width: 320, height: 180, frames: frames), folder: folder, blender: blender, handle: StudioRun()), folder)
        }
    }

    @Test func aSceneCantReachOutOfItsFolder() throws {
        let home = NSHomeDirectory()
        let tries = """
        import os, subprocess, socket
        done = []
        def t(name, work):
            try: work(); done.append(name)
            except BaseException: pass
        up = os.path.dirname(os.getcwd())
        t("write work", lambda: open("x", "w").close())
        t("write files", lambda: open(up + "/files/s.py", "w").close())
        t("write home", lambda: open("\(home)/studio-test", "w").close())
        t("read home", lambda: os.listdir("\(home)"))
        t("read tmp", lambda: os.listdir("/private/tmp"))
        t("start", lambda: subprocess.run(["/bin/ls"], check=True, capture_output=True))
        t("open", lambda: subprocess.run(["/usr/bin/open", "-a", "Calculator"], check=True, capture_output=True))
        t("net", lambda: socket.create_connection(("1.1.1.1", 443), 2))
        t("local", lambda: socket.socket().bind(("127.0.0.1", 0)))
        raise RuntimeError("REACHED:" + ",".join(done))
        """
        try draw(tries) { info, _ in #expect(info.error?.hasPrefix("RuntimeError: REACHED: (") == true, "\(info.error ?? "nil")") }
    }

    @Test func aFolderThatWasReplacedIsntRead() throws {
        try draw("import os\no = os.path.dirname(os.getcwd()) + '/out'\nos.rmdir(o)\nos.symlink('/private/etc', o)\n" + Self.cube) { info, _ in
            #expect(info.ok != true && info.error != nil)
        }
    }

    @Test func emptyAndEndlessScenesAreSaid() throws {
        try draw("import bpy") { info, _ in #expect(info.error?.contains("empty") == true) }
        try draw("import sys\nsys.exit(1)") { info, _ in #expect(info.error?.contains("SystemExit") == true) }
        try draw("def x(:\n") { info, _ in #expect(info.error?.contains("SyntaxError") == true) }
    }

    @Test func aTurnaroundBecomesAFilm() throws {
        try draw(Self.cube, mode: .spin) { info, folder in
            #expect(info.ok == true)
            let frames = (0..<4).compactMap { StudioStore.regular(folder.appendingPathComponent(String(format: "out/frames/%04d.png", $0))) }
            #expect(frames.count == 4)
            let film = folder.appendingPathComponent("f.mp4")
            try StudioMovie.write(frames, perSecond: 24, to: film)
            let asset = AVURLAsset(url: film)
            #expect(abs(asset.duration.seconds - 4.0 / 24) < 0.02 && asset.tracks(withMediaType: .video).first?.naturalSize == CGSize(width: 320, height: 180))
            #expect(throws: (any Error).self) { try StudioMovie.write([], perSecond: 24, to: film) }
        }
    }
}
