import CoreImage
import Foundation
import Testing
@testable import Ghostty

/// The workspaces with stand-ins for Claude Code and Codex.
@MainActor struct StudioMakingTests {
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("studio-\(UUID().uuidString)")

    private func tool(_ script: String) throws -> String {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("tool-\(UUID().uuidString)")
        try Data(("#!/bin/sh\n" + script).utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    private func picture(_ name: String, _ color: CIColor = .red) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent(name)
        try StudioImage.save(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 36)), to: file)
        return file
    }

    /// Claude Code's answer around a JSON object.
    private func claude(_ json: String) throws -> String {
        try tool("cat > \"\(root.path)/asked\"\nprintf '%s' '{\"type\":\"result\",\"session_id\":\"s\",\"total_cost_usd\":0.02,\"usage\":{\"output_tokens\":5},\"structured_output\":\(json)}'")
    }

    private func wait(_ studio: Studio, _ id: UUID) async throws {
        for _ in 0..<600 where studio.busy(id) { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(!studio.busy(id))
    }

    @Test func aPictureIsPainted() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try picture("source.png"), folder = root.appendingPathComponent("p")
        let said = #"printf '{"type":"item.completed","item":{"type":"agent_message","text":"A red field."}}\n{"type":"turn.completed"}\n'"#
        let good = try tool("cat > ../asked\ncp '\(source.path)' result.png\n\(said)")
        let made = Studio.painted("a red field", base: source, shape: .wide, folder: folder, run: StudioRun(), tool: good)
        #expect(made.asset?.file == "001-picture.png" && made.answer.text == "A red field." && made.answer.problem == nil)
        #expect(try String(contentsOf: folder.appendingPathComponent("asked"), encoding: .utf8).contains("Change only what the user asks for"))
        // Only words: that's its answer. Nothing at all, a link, or something that isn't a picture is a problem.
        let words = Studio.painted("x", base: nil, shape: .wide, folder: folder, run: StudioRun(), tool: try tool("cat > /dev/null\n\(said)"))
        #expect(words.asset == nil && words.answer.text == "A red field." && words.answer.problem == nil)
        for bad in ["ln -s '\(source.path)' result.png", "echo hello > result.png", ":"] {
            let none = Studio.painted("x", base: nil, shape: .wide, folder: folder, run: StudioRun(), tool: try tool("cat > /dev/null\n\(bad)"))
            #expect(none.asset == nil && none.answer.problem != nil, "\(bad)")
        }
    }

    @Test func aSoundIsComposedAndChanged() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("p"), project = StudioProject(kind: .sound, name: "S")
        let good = try claude(#"{"name":"Small chime","answer":"A soft chime.","seconds":0.5,"layers":[{"wave":"sine","from":880}]}"#)
        let made = Studio.composed("a chime", base: nil, project: project, folder: folder, run: StudioRun(), tool: good)
        let asset = try #require(made.asset)
        #expect(asset.title == "Small chime" && asset.media == .sound && abs((asset.seconds ?? 0) - 0.5) < 0.01 && made.answer.text == "A soft chime." && made.answer.dollars == 0.02)
        let recipe = try #require(asset.script)
        _ = Studio.composed("lower", base: folder.appendingPathComponent("files/\(recipe)"), project: project, folder: folder, run: StudioRun(), tool: good)
        let asked = try String(contentsOf: root.appendingPathComponent("asked"), encoding: .utf8)
        #expect(asked.contains("Small chime") && asked.contains("What to change: lower"))
        for bad in [#"{"answer":"?"}"#, #"{"seconds":1,"layers":[]}"#] {
            let none = Studio.composed("x", base: nil, project: project, folder: folder, run: StudioRun(), tool: try claude(bad))
            #expect(none.asset == nil && none.answer.problem != nil && none.answer.dollars == 0.02)
        }
    }

    @Test func workMovesIntoAFilmAndItIsMade() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appendingPathComponent("studio")), pictures = studio.make(.image)
        studio.bring([try picture("001-beach photo.png"), root.appendingPathComponent("notes.txt")], to: pictures)
        try await wait(studio, pictures)
        let asset = try #require(studio.project(pictures)?.assets.first)
        #expect(asset.file == "001-beach-photo.png" && studio.project(pictures)?.assets.count == 1)
        // Changed here, for nothing, into a new one.
        studio.retouch(asset, in: pictures, step: "x") { StudioImage.cropped($0, to: .square) }
        try await wait(studio, pictures)
        #expect(studio.project(pictures)?.assets.count == 2)

        studio.use(asset, from: pictures, in: nil, kind: .film)
        let film = try #require(studio.open)
        try await wait(studio, film)
        studio.bring([try picture("two.png", .blue)], to: film)
        try await wait(studio, film)
        var project = try #require(studio.project(film))
        #expect(project.kind == .film && project.cut?.clips.count == 2 && project.things.count == 2 && project.madeCut == nil)
        studio.film(film, long: 320)
        try await wait(studio, film)
        project = try #require(studio.project(film))
        #expect(project.madeCut == project.cut && project.things.count == 2 && studio.shown(in: project)?.media == .video)
        // Another cut, then back to the film's own.
        let first = project.cut, made = try #require(studio.shown(in: project))
        studio.change(film) { $0.cut?.clips.removeLast() }
        studio.goBack(to: made, in: film)
        #expect(studio.project(film)?.cut == first)
        // And all of it is still there after a restart.
        #expect(Set(StudioStore.load(root: studio.root).map(\.id)) == [pictures, film])
    }

    @Test func aFilmIsPlanned() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        var project = StudioProject(kind: .film, name: "F")
        project.assets = [StudioAsset(file: "001-a.png", title: "A"), StudioAsset(file: "002-film.mp4", media: .video, title: "Old film", script: "003-cut.json")]
        #expect(project.things.map(\.file) == ["001-a.png"])
        let made = Studio.planned("calm", project: project, run: StudioRun(), tool: try claude(#"{"answer":"Calm.","clips":[{"file":"001-a.png","length":3},{"file":"002-film.mp4","length":3}]}"#))
        #expect(made.cut?.clips.map(\.file) == ["001-a.png"] && made.answer.text == "Calm.")
        let none = Studio.planned("calm", project: project, run: StudioRun(), tool: try claude(#"{"answer":"x","clips":[]}"#))
        #expect(none.cut == nil && none.answer.problem != nil)
    }

    @Test func piecesAreMoved() {
        let clips = ["a", "b", "c"].map { StudioClip(file: $0) }
        var cut = StudioCut(clips: clips)
        cut.move(clips[0].id, to: clips[2].id)
        #expect(cut.clips.map(\.file) == ["b", "c", "a"])
        cut.move(clips[0].id, by: 1)
        cut.move(clips[0].id, by: -1)
        #expect(cut.clips.map(\.file) == ["b", "a", "c"])
        let copy = StudioCut(clips: ["b", "a", "c"].map { StudioClip(file: $0) })
        #expect(cut.isSame(as: copy) && copy != cut && !cut.isSame(as: nil) && !cut.isSame(as: StudioCut(clips: clips)))
        cut.again(clips[1].id)
        #expect(cut.clips.map(\.file) == ["b", "b", "a", "c"] && Set(cut.clips.map(\.id)).count == 4)
    }

    @Test func stoppingReachesWorkThatIsNoProgram() {
        let run = StudioRun()
        var ended = 0
        run.onStop { ended += 1 }
        run.stop()
        run.onStop { ended += 1 }
        #expect(ended == 2 && run.isStopped)
    }

    @Test func aProjectFromBeforeTheOtherKindsOpens() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"scene","name":"Old","date":1,"messages":[],"assets":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","file":"a.png","media":"picture","title":"x","date":1}],"shape":"16:9","maker":"claude","added":[]}"#
        let project = try JSONDecoder().decode(StudioProject.self, from: Data(old.utf8))
        #expect(project.cut == nil && project.assets[0].seconds == nil)
        for kind in StudioKind.allCases { #expect(!kind.title.isEmpty && !kind.detail.isEmpty) }
    }
}
