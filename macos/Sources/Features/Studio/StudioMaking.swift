#if os(macOS)
import AVFoundation
import AppKit
import CoreImage
import RealityKit

/// What each workspace but the 3D one does, and how work moves between them.
extension Studio {
    // MARK: Bringing things in

    /// What `file` becomes in a project: a copy in its files. Off the main thread.
    nonisolated static func taken(_ file: URL, title: String? = nil, for kind: StudioKind, into folder: URL) throws -> StudioAsset {
        let name = file.lastPathComponent
        guard let media = StudioAsset.Media.of(file), kind.takes.contains(media) else {
            throw StudioImage.Failure("\(name) can't go in a \(kind.title.lowercased()).")
        }
        let stem = AgentWorktrees.slug(String(file.deletingPathExtension().lastPathComponent.drop { $0.isNumber || $0 == "-" }.prefix(40)), fallback: media.rawValue)
        if media == .picture { _ = try StudioImage.load(file) }
        let seconds = media == .sound || media == .video ? length(file) : nil
        if media == .sound || media == .video, seconds == nil { throw StudioImage.Failure("\(name) couldn't be read.") }
        guard let kept = StudioStore.keep(file.resolvingSymlinksInPath(), as: stem + "." + file.pathExtension.lowercased(), in: folder) else {
            throw StudioImage.Failure("\(name) couldn't be copied, or is too large.")
        }
        return StudioAsset(file: kept, media: media, title: ScheduledGitHub.line(title ?? file.deletingPathExtension().lastPathComponent, limit: 90), seconds: seconds)
    }

    nonisolated static func length(_ file: URL) -> Double? {
        let seconds = AVURLAsset(url: file).duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    /// Files dropped on or chosen for a project, wherever that kind keeps them.
    func bring(_ files: [URL], to id: UUID, title: String? = nil) {
        guard let project = project(id), !files.isEmpty else { return }
        if project.kind == .scene { return add(files, to: id) }
        guard !busy(id) else { return }
        problem = nil
        let folder = folder(id), kind = project.kind
        if kind == .scan {
            return work(id, step: "Taking in the photos") { run, _ in
                var wrong: String?
                do { _ = try StudioScan.add(files, to: folder.appendingPathComponent("photos"), stopped: { run.isStopped }) } catch { wrong = error.localizedDescription }
                return { [wrong] project in
                    project.date = Date()
                    if let wrong, wrong != "Stopped." { Studio.shared.problem = wrong }
                }
            }
        }
        work(id, step: "Bringing it in") { run, _ in
            var made: [StudioAsset] = [], wrong: String?
            for file in files.prefix(200) where !run.isStopped {
                do { made.append(try Studio.taken(file, title: title, for: kind, into: folder)) } catch { wrong = error.localizedDescription }
            }
            return { [made, wrong] project in
                project.assets += made
                project.date = Date()
                if kind == .film { made.forEach { project.include($0) } }
                if let wrong { Studio.shared.problem = wrong }
            }
        }
    }

    /// Takes something made in one project into another, or into a new one.
    func use(_ asset: StudioAsset, from id: UUID, in other: UUID?, kind: StudioKind) {
        let source = file(asset.file, in: id)
        let to = other ?? make(kind)
        if other == nil { change(to) { $0.name = StudioProject.name(for: asset.title) } }
        open = to
        bring([source], to: to, title: asset.title)
    }

    // MARK: Pictures

    /// Codex paints a new picture, or the one that's shown again with a change.
    func paint(_ text: String, in project: StudioProject) {
        let id = project.id, folder = folder(id), base = changes(project) ? shown(in: project).map { file($0.file, in: id) } : nil
        problem = nil
        said(text, in: id)
        work(id, step: "Painting. This takes about half a minute") { run, step in
            let made = Studio.painted(text, base: base, shape: project.shape, folder: folder, run: run, step: step)
            return { project in
                if let asset = made.asset { project.assets.append(asset) }
                project.messages.append(StudioMessage(role: .agent, text: made.answer.text, problem: made.answer.problem))
            }
        }
    }

    /// Whether the next message changes the picture or sound that's shown.
    func changes(_ project: StudioProject) -> Bool { !anew.contains(project.id) && shown(in: project) != nil }

    nonisolated static func painted(_ text: String, base: URL?, shape: StudioProject.Shape, folder: URL, run: StudioRun, tool: String? = nil,
                                    step: @escaping (String) -> Void = { _ in }) -> (asset: StudioAsset?, answer: StudioMaker.Answer) {
        let work = folder.appendingPathComponent("work", isDirectory: true), result = work.appendingPathComponent("result.png")
        do { try StudioStore.own(work) } catch { return (nil, StudioMaker.Answer(problem: "The project's folder is full or can't be written.")) }
        try? FileManager.default.removeItem(at: result)
        var answer = StudioMaker.codex.ask(StudioImage.message(text, shape: shape, changing: base != nil), instructions: "", session: nil, model: nil, pictures: base.map { [$0] } ?? [],
                                           folder: work, handle: run, tool: tool)
        guard answer.problem == nil else { return (nil, answer) }
        do {
            guard let made = StudioStore.regular(result, most: 200_000_000) else {
                if answer.text.isEmpty { answer.problem = "Codex didn't make a picture. It needs a ChatGPT plan that includes pictures." }
                return (nil, answer)
            }
            _ = try StudioImage.load(made)
            guard let name = StudioStore.keep(made, as: "picture.png", in: folder) else { throw StudioImage.Failure("The picture couldn't be saved.") }
            return (StudioAsset(file: name, title: ScheduledGitHub.line(text, limit: 90)), answer)
        } catch {
            answer.problem = error.localizedDescription
            return (nil, answer)
        }
    }

    /// Changes the shown picture on this Mac, into a new one.
    func retouch(_ asset: StudioAsset, in id: UUID, step: String, _ edit: @escaping (CIImage) throws -> CIImage) {
        guard !busy(id) else { return }
        problem = nil
        let from = file(asset.file, in: id), folder = folder(id)
        work(id, step: step) { run, _ in
            let made = Studio.kept(asset.title, as: "picture.png", in: folder, run: run) { try StudioImage.save(edit(StudioImage.load(from)), to: $0) }
            return { $0.take(made) }
        }
    }

    /// Something `write` makes beside the project's files, then kept among them.
    nonisolated static func kept(_ title: String, media: StudioAsset.Media = .picture, as name: String, in folder: URL, run: StudioRun? = nil,
                                 _ write: (URL) throws -> Void) -> Result<StudioAsset, Error> {
        let new = folder.appendingPathComponent("files", isDirectory: true).appendingPathComponent(".new-\(UUID().uuidString)." + (name as NSString).pathExtension)
        defer { try? FileManager.default.removeItem(at: new) }
        return Result {
            try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(new)
            if run?.isStopped == true { throw StudioImage.Failure("Stopped.") }
            guard let file = StudioStore.keep(new, as: name, in: folder) else { throw StudioImage.Failure("It couldn't be saved. Check that the disk isn't full.") }
            return StudioAsset(file: file, media: media, title: title, seconds: media == .picture || media == .model ? nil : length(new))
        }
    }

    // MARK: Sound

    func compose(_ text: String, in project: StudioProject) {
        let id = project.id, folder = folder(id)
        let base = changes(project) ? shown(in: project)?.script.map { file($0, in: id) } : nil
        problem = nil
        said(text, in: id)
        work(id, step: "Writing the sound") { run, step in
            let made = Studio.composed(text, base: base, project: project, folder: folder, run: run, step: step)
            return { project in
                if let asset = made.asset { project.assets.append(asset) }
                project.messages.append(StudioMessage(role: .agent, text: made.answer.text, problem: made.answer.problem, dollars: made.answer.dollars))
            }
        }
    }

    nonisolated static func composed(_ text: String, base: URL?, project: StudioProject, folder: URL, run: StudioRun, tool: String? = nil,
                                     step: @escaping (String) -> Void = { _ in }) -> (asset: StudioAsset?, answer: StudioMaker.Answer) {
        let before = base.flatMap { StudioStore.regular($0, most: 2_000_000) }.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let ask = (before.map { "The recipe now:\n\($0)\n\nWhat to change: " } ?? "") + text
        let plan = project.maker.plan(ask, instructions: StudioSound.instructions, schema: StudioSound.schema, model: project.model, handle: run, tool: tool)
        var answer = StudioMaker.Answer(dollars: plan.dollars, problem: plan.problem)
        guard let json = plan.json else { return (nil, answer) }
        do {
            guard let recipe = try? JSONDecoder().decode(StudioSound.Recipe.self, from: json) else { throw StudioSound.Failure("The answer wasn't a sound. Ask for it in another way.") }
            answer.text = String((recipe.answer ?? "").prefix(1000))
            step("Playing it into a file")
            var asset = try kept(ScheduledGitHub.line(recipe.name ?? text, limit: 60), media: .sound, as: "sound.wav", in: folder) {
                try StudioSound.write(StudioSound.play(recipe, stopped: { run.isStopped }), to: $0)
            }.get()
            asset.script = keep(recipe, as: "recipe.json", in: folder)
            return (asset, answer)
        } catch {
            answer.problem = error.localizedDescription
            return (nil, answer)
        }
    }

    /// What something was made from, as a file beside it.
    nonisolated static func keep<Value: Encodable>(_ value: Value, as name: String, in folder: URL) -> String? {
        let new = folder.appendingPathComponent("files/.new-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: new) }
        guard let json = try? JSONEncoder().encode(value), (try? json.write(to: new)) != nil else { return nil }
        return StudioStore.keep(new, as: name, in: folder)
    }

    func speak(_ text: String, voice: String?, pace: Double, in id: UUID) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy(id), !text.isEmpty else { return }
        problem = nil
        let folder = folder(id)
        work(id, step: "Reading it") { run, _ in
            let made = Studio.kept(ScheduledGitHub.line(text, limit: 60), media: .sound, as: "voice.wav", in: folder) { url in
                let done = DispatchSemaphore(value: 0)
                var wrong: Error?
                Task { @MainActor in
                    do { try await StudioSound.speak(text, voice: voice, pace: pace, to: url, run: run) } catch { wrong = error }
                    done.signal()
                }
                done.wait()
                if let wrong { throw wrong }
            }
            return { $0.take(made) }
        }
    }

    func trim(_ asset: StudioAsset, _ trim: StudioSound.Trim, in id: UUID) {
        guard !busy(id) else { return }
        problem = nil
        let from = file(asset.file, in: id), folder = folder(id)
        work(id, step: "Trimming it") { run, _ in
            let made = Studio.kept(asset.title, media: .sound, as: "sound.wav", in: folder) { try StudioSound.trimmed(from, trim, into: $0, stopped: { run.isStopped }) }
            return { $0.take(made) }
        }
    }

    // MARK: Films

    /// A new cut from your words, then the film of it.
    func plan(_ text: String, in project: StudioProject) {
        let id = project.id, folder = folder(id), things = project.things
        guard things.contains(where: { $0.media != .sound }) else { return problem = "Add some pictures or clips first." }
        problem = nil
        said(text, in: id)
        work(id, step: "Planning the film") { run, step in
            let made = Studio.planned(text, project: project, run: run)
            guard let cut = made.cut else { return { $0.messages.append(StudioMessage(role: .agent, text: "", problem: made.answer.problem, dollars: made.answer.dollars)) } }
            if cut.isSame(as: project.madeCut) { return { $0.messages.append(StudioMessage(role: .agent, text: made.answer.text, dollars: made.answer.dollars)) } }
            let film = Studio.filmed(cut, for: project, long: 1920, folder: folder, run: run, step: step)
            return { project in
                project.cut = cut
                project.messages.append(StudioMessage(role: .agent, text: made.answer.text, dollars: made.answer.dollars))
                project.take(film)
                if case .success = film { project.madeCut = cut }
            }
        }
    }

    nonisolated static func planned(_ text: String, project: StudioProject, run: StudioRun, tool: String? = nil) -> (cut: StudioCut?, answer: StudioMaker.Answer) {
        let things = project.things
        let plan = project.maker.plan(StudioFilm.message(text, things: things, cut: project.cut ?? StudioCut()), instructions: StudioFilm.instructions, schema: StudioFilm.schema,
                                      model: project.model, handle: run, tool: tool)
        var answer = StudioMaker.Answer(dollars: plan.dollars, problem: plan.problem)
        guard let json = plan.json else { return (nil, answer) }
        guard let read = StudioFilm.read(json, things: things) else {
            answer.problem = "The answer had no film in it. Ask for it in another way."
            return (nil, answer)
        }
        answer.text = read.answer
        return (read.cut, answer)
    }

    nonisolated static func filmed(_ cut: StudioCut, for project: StudioProject, long: Int, folder: URL, run: StudioRun, step: @escaping (String) -> Void) -> Result<StudioAsset, Error> {
        kept(project.name, media: .video, as: "film.mp4", in: folder) { url in
            try StudioFilm.write(cut, files: folder.appendingPathComponent("files"), size: project.shape.size(long), to: url, stopped: { run.isStopped }, progress: { step("Making the film, \(Int($0 * 100))%") })
        }.map { asset in
            var asset = asset
            asset.script = keep(cut, as: "cut.json", in: folder)
            return asset
        }
    }

    func film(_ id: UUID, long: Int = 1920) {
        guard !busy(id), let project = project(id), let cut = project.cut, !cut.clips.isEmpty else { return }
        problem = nil
        let folder = folder(id)
        work(id, step: "Making the film") { run, step in
            let film = Studio.filmed(cut, for: project, long: long, folder: folder, run: run, step: step)
            return { project in
                project.take(film)
                if case .success = film { project.madeCut = cut }
            }
        }
    }

    func goBack(toFilm asset: StudioAsset, in id: UUID) {
        guard !busy(id), let script = asset.script, let kept = StudioStore.regular(file(script, in: id), most: 4_000_000),
              let json = try? Data(contentsOf: kept), let cut = try? JSONDecoder().decode(StudioCut.self, from: json) else { return problem = "That film's pieces couldn't be read." }
        change(id) {
            $0.cut = cut
            $0.madeCut = cut
        }
    }

    // MARK: Scans

    func scan(_ id: UUID, detail: StudioScan.Detail) {
        guard !busy(id), let project = project(id) else { return }
        problem = nil
        let folder = folder(id)
        work(id, step: "Looking at the photos") { run, step in
            var facts: String?
            let made = Studio.kept(project.name, media: .model, as: "model.usdz", in: folder) { url in
                let done = DispatchSemaphore(value: 0)
                var wrong: Error?
                Task.detached {
                    do {
                        facts = try await StudioScan.build(folder.appendingPathComponent("photos"), detail: detail, to: url, started: { session in run.onStop { session.cancel() } },
                                                           progress: { step("Building the model, \(Int($0 * 100))%") })
                    } catch { wrong = error }
                    done.signal()
                }
                done.wait()
                if run.isStopped { throw StudioImage.Failure("Stopped.") }
                if let wrong { throw wrong }
            }.map { asset in
                var asset = asset
                asset.facts = facts
                return asset
            }
            return { $0.take(made) }
        }
    }
}

extension StudioProject {
    /// Adds what was made, or says what went wrong.
    @MainActor mutating func take(_ made: Result<StudioAsset, Error>) {
        switch made {
        case .success(let asset):
            assets.append(asset)
            date = Date()
        case .failure(let error):
            if error.localizedDescription != "Stopped." { Studio.shared.problem = error.localizedDescription }
        }
    }

    /// Puts something at the end of the film, or under it when it's a sound.
    mutating func include(_ asset: StudioAsset) {
        var now = cut ?? StudioCut()
        switch asset.media {
        case .sound: now.music = asset.file
        case .picture, .video:
            let motion: StudioClip.Motion = asset.media == .video ? .still : now.clips.count % 2 == 0 ? .closer : .away
            now.clips.append(StudioClip(file: asset.file, video: asset.media == .video, length: asset.media == .video ? min(max(asset.seconds ?? 4, 0.2), 120) : 4, motion: motion))
        case .model: return
        }
        cut = now
    }
}
#endif
