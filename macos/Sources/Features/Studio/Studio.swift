#if os(macOS)
import AppKit
import SwiftUI

/// The Creation Studio: its projects, the one that's open, and the work under way in each.
@MainActor
final class Studio: ObservableObject {
    static let shared = Studio()

    @Published private(set) var projects: [StudioProject] = []
    @Published var open: UUID?
    /// What each project is doing, in a few words.
    @Published private(set) var steps: [UUID: String] = [:]
    @Published var problem: String?
    /// The asset being looked at, for each project; the newest when there's none.
    @Published private var chosen: [UUID: UUID] = [:]
    /// Where Blender is. Looked for when the Studio is shown.
    @Published private(set) var blender: URL?
    @Published private(set) var looked = false

    /// Projects whose next message makes something new, in place of changing what's shown.
    @Published var anew: Set<UUID> = []

    private var runs: [UUID: StudioRun] = [:]
    private var loaded = false
    let root: URL

    private var quitting: NSObjectProtocol?

    init(root: URL = StudioStore.root) {
        self.root = root
        // Blender could go on for an hour with nobody to hand its picture to.
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.turnedOff() }
        }
    }

    deinit { if let quitting { NotificationCenter.default.removeObserver(quitting) } }

    func start() {
        Task {
            blender = await Task.detached { StudioBlender.find() }.value
            looked = true
        }
        guard !loaded else { return }
        loaded = true
        projects = StudioStore.load(root: root)
        for project in projects where runs[project.id] == nil { StudioStore.tidy(project.id, root: root) }
    }

    /// Switched off: nothing goes on in the background.
    func turnedOff() {
        for run in runs.values { run.stop() }
        for task in bringing.values { task.cancel() }
    }

    func folder(_ id: UUID) -> URL { StudioStore.folder(id, root: root) }
    func file(_ name: String, in id: UUID) -> URL { folder(id).appendingPathComponent("files").appendingPathComponent(name) }
    func project(_ id: UUID?) -> StudioProject? { projects.first { $0.id == id } }
    func busy(_ id: UUID) -> Bool { steps[id] != nil }

    // MARK: Projects

    @discardableResult
    func make(_ kind: StudioKind) -> UUID {
        var project = StudioProject(kind: kind, name: "New \(kind.title.prefix(1) == "3" ? kind.title : kind.title.lowercased())")
        if kind == .image { project.maker = .codex }
        projects.insert(project, at: 0)
        problem = StudioStore.save(project, root: root) ? nil : "The project couldn't be saved. Check that the disk isn't full."
        open = project.id
        return project.id
    }

    func change(_ id: UUID, _ edit: (inout StudioProject) -> Void) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        edit(&projects[index])
        if !StudioStore.save(projects[index], root: root) { problem = "The project couldn't be saved. Check that the disk isn't full." }
    }

    /// Into the Trash, where it can be taken out again.
    func delete(_ id: UUID) {
        stop(id)
        for (thing, task) in bringing where thing.project == id { task.cancel() }
        do {
            try FileManager.default.trashItem(at: folder(id), resultingItemURL: nil)
            projects.removeAll { $0.id == id }
            if open == id { open = nil }
        } catch {
            problem = "The project couldn't be moved to the Trash: \(error.localizedDescription)"
        }
    }

    func shown(in project: StudioProject) -> StudioAsset? {
        if let asset = project.assets.first(where: { $0.id == chosen[project.id] }) { return asset }
        // A film's own films before the pieces that were brought in.
        guard project.kind == .film else { return project.assets.last }
        let first = project.cut?.clips.first?.file
        return project.assets.last { $0.script != nil } ?? project.assets.first { $0.file == first } ?? project.assets.last
    }

    func show(_ asset: StudioAsset?, in id: UUID) { chosen[id] = asset?.id }

    /// Goes back to the version an asset was drawn from: the next change starts there.
    func goBack(to asset: StudioAsset, in id: UUID) {
        if project(id)?.kind == .film { return goBack(toFilm: asset, in: id) }
        guard !busy(id), let script = asset.script, let kept = StudioStore.regular(file(script, in: id)), let text = try? Data(contentsOf: kept) else { return }
        do {
            try StudioStore.own(folder(id).appendingPathComponent("work", isDirectory: true))
            try text.write(to: folder(id).appendingPathComponent("work/scene.py"), options: .atomic)
            change(id) { project in
                project.added.append("note: the user went back to an earlier version of scene.py, so read it again before changing it")
                project.messages.append(StudioMessage(role: .you, text: "Go back to “\(asset.title)”."))
                var again = asset
                again.id = UUID()
                again.date = Date()
                project.assets.append(again)
            }
            chosen[id] = nil
        } catch {
            problem = "The earlier version couldn't be brought back: \(error.localizedDescription)"
        }
    }

    // MARK: Library

    @Published private(set) var adding: Set<String> = []

    private struct Thing: Hashable { var project: UUID, item: String }
    /// The downloads under way.
    private var bringing: [Thing: Task<Void, Never>] = [:]

    func add(_ item: StudioLibrary.Item, kind: StudioLibrary.Kind, to id: UUID) {
        guard adding.insert(item.id).inserted else { return }
        let library = folder(id).appendingPathComponent("work/library", isDirectory: true)
        let thing = Thing(project: id, item: item.id)
        bringing[thing] = Task {
            defer {
                adding.remove(item.id)
                bringing[thing] = nil
                sweep(id)
            }
            do {
                let note = try await StudioLibrary.add(item, kind: kind, to: library)
                change(id) { if !$0.added.contains(note) { $0.added.append(note) } }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    /// Something still going when its project went to the Trash may have made its folder again.
    private func sweep(_ id: UUID) {
        guard project(id) == nil, !FileManager.default.fileExists(atPath: folder(id).appendingPathComponent("project.json").path) else { return }
        try? FileManager.default.removeItem(at: folder(id))
    }

    func add(_ files: [URL], to id: UUID) {
        let library = folder(id).appendingPathComponent("work/library", isDirectory: true)
        Task {
            for file in files {
                do {
                    let note = try await Task.detached { try StudioLibrary.add(file, to: library) }.value
                    change(id) { $0.added.append(note) }
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    /// What's in a project's library, by name.
    func library(_ id: UUID) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder(id).appendingPathComponent("work/library").path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    // MARK: Making

    func stop(_ id: UUID) { runs[id]?.stop() }

    func send(_ text: String, to id: UUID) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy(id), let project = project(id) else { return }
        switch project.kind {
        case .scene: break
        case .image: return paint(text, in: project)
        case .sound: return compose(text, in: project)
        case .film: return plan(text, in: project)
        case .scan: return
        }
        guard let blender else { return problem = "Blender isn't on this Mac." }
        problem = nil
        let first = !project.messages.contains { $0.role == .agent && $0.problem == nil }
        said(text, in: id)
        let ask = Turn(project: project, folder: folder(id), blender: blender, text: StudioScene.message(text, added: project.added), title: text, first: first)
        work(id, step: "Thinking") { run, step in
            let made = ask.go(run, step: step)
            return { project in
                if made.told { project.added.removeAll { ask.project.added.contains($0) } }
                project.session = made.answer.session ?? project.session
                if let asset = made.asset { project.assets.append(asset) }
                project.messages.append(StudioMessage(role: .agent, text: made.answer.text, problem: made.answer.problem, dollars: made.answer.dollars))
            }
        }
    }

    /// Your message, in the talk; the first one names the project.
    func said(_ text: String, in id: UUID) {
        change(id) {
            if $0.messages.isEmpty, $0.name.hasPrefix("New ") { $0.name = StudioProject.name(for: text) }
            $0.messages.append(StudioMessage(role: .you, text: text))
            $0.date = Date()
        }
    }

    /// Draws a version again: from another camera, in full quality, or turning around.
    func draw(_ asset: StudioAsset, in id: UUID, mode: StudioBlender.Mode, camera: String? = nil, long: Int = 1920) {
        guard !busy(id), let project = project(id), let blender, let script = asset.script else { return }
        let camera = camera ?? asset.camera
        if mode == .draft, let drawn = project.assets.first(where: { $0.script == script && $0.camera == camera && $0.draft == true }) { return show(drawn, in: id) }
        problem = nil
        let size = project.shape.size(mode == .final ? long : mode == .spin ? 960 : 1280)
        let folder = folder(id)
        let from = file(script, in: id)
        work(id, step: mode == .final ? "Rendering. The first time, Blender prepares your graphics chip for a few minutes" : mode == .spin ? "Turning it around" : "Drawing it") { run, _ in
            var made: StudioAsset?, opened: URL?, wrong: String?
            func drawn() {
                let info = StudioBlender.run(.init(mode: mode, script: from, camera: camera, width: size.width, height: size.height), folder: folder, blender: blender, handle: run)
                let out = folder.appendingPathComponent("out")
                wrong = info.error
                guard wrong == nil else { return }
                switch mode {
                case .blend:
                    // Named after the project's file, and never over one you may have open.
                    opened = StudioStore.keep(out.appendingPathComponent("scene.blend"), as: "scene.blend", in: folder).map { folder.appendingPathComponent("files/\($0)") }
                    if opened == nil { wrong = "Blender's file couldn't be saved." }
                case .spin:
                    let frames = (0..<96).compactMap { StudioStore.regular(out.appendingPathComponent(String(format: "frames/%04d.png", $0))) }
                    let film = folder.appendingPathComponent("out/spin.mp4")
                    do {
                        try StudioMovie.write(frames, perSecond: 24, to: film)
                        if let name = StudioStore.keep(film, as: "spin.mp4", in: folder) {
                            made = StudioAsset(file: name, media: .video, title: "Turnaround", script: script, camera: camera, cameras: asset.cameras, facts: asset.facts)
                        }
                    } catch { wrong = "The film couldn't be made: \(error.localizedDescription)" }
                case .draft, .final:
                    if let name = StudioStore.keep(out.appendingPathComponent("picture.png"), as: mode == .final ? "render.png" : "draft.png", in: folder) {
                        made = StudioAsset(file: name, title: asset.title, script: script, camera: info.camera ?? camera, draft: mode == .draft, model: asset.model, cameras: asset.cameras, facts: asset.facts)
                    } else { wrong = "The picture couldn't be saved." }
                }
            }
            drawn()
            if let opened { DispatchQueue.main.async { StudioBlender.open(opened, in: blender) } }
            return { [made, wrong] project in
                if let made { project.assets.append(made) }
                if let wrong, wrong != "Stopped." { Studio.shared.problem = wrong }
            }
        }
    }

    /// Runs `job` off the main thread, and applies what it returns to the project here.
    func work(_ id: UUID, step: String, _ job: @escaping (StudioRun, @escaping (String) -> Void) -> (inout StudioProject) -> Void) {
        let run = StudioRun()
        runs[id] = run
        steps[id] = step
        DispatchQueue.global(qos: .userInitiated).async {
            var last = ""
            let done = job(run) { step in
                guard step != last else { return }
                last = step
                DispatchQueue.main.async { if self.runs[id] === run { self.steps[id] = step } }
            }
            DispatchQueue.main.async {
                self.runs[id] = nil
                self.steps[id] = nil
                self.chosen[id] = nil
                self.change(id) { done(&$0) }
                self.sweep(id)
            }
        }
    }

    /// One message, to the picture it leads to.
    struct Turn {
        struct Made {
            var answer = StudioMaker.Answer()
            var asset: StudioAsset?
            /// Whether the maker got the message, with what was added.
            var told = false
        }

        let project: StudioProject
        let folder: URL
        let blender: URL
        let text: String
        let title: String
        let first: Bool
        /// In place of the maker's own program, for tests.
        var tool: String?
        /// Runs Blender; another in tests.
        var render: (StudioBlender.Job, URL, URL, StudioRun) -> StudioBlender.Info = { StudioBlender.run($0, folder: $1, blender: $2, handle: $3) }
        static let repairs = 2

        func go(_ run: StudioRun, step: @escaping (String) -> Void) -> Made {
            var made = Made()
            let work = folder.appendingPathComponent("work", isDirectory: true)
            let script = work.appendingPathComponent("scene.py")
            do { try StudioStore.own(work) } catch {
                made.answer.problem = "The project's folder is full or can't be written."
                return made
            }
            let before = StudioStore.regular(script).flatMap { try? Data(contentsOf: $0) }
            func ask(_ text: String, pictures: [URL] = []) -> StudioMaker.Answer {
                // One message has one budget, however often the maker is asked again for it.
                let left = StudioMaker.cap - (made.answer.dollars ?? 0)
                guard left >= StudioMaker.least else {
                    return StudioMaker.Answer(session: made.answer.session, dollars: made.answer.dollars, problem: "This message reached its limit of $\(Int(StudioMaker.cap)). Send another to go on.")
                }
                var answer = project.maker.ask(text, instructions: StudioScene.instructions, session: made.answer.session ?? project.session, model: project.model,
                                               pictures: pictures, budget: left, folder: work, handle: run, tool: tool)
                // The costs of one message are one sum.
                if let dollars = answer.dollars { answer.dollars = dollars + (made.answer.dollars ?? 0) } else { answer.dollars = made.answer.dollars }
                answer.session = answer.session ?? made.answer.session
                return answer
            }
            step(first ? "Building the scene. This takes a minute or two" : "Changing the scene")
            made.answer = ask(text)
            made.told = made.answer.problem == nil
            var drawn: Data?, looked = !first
            for attempt in 0... {
                guard made.answer.problem == nil else { return made }
                guard let now = StudioStore.regular(script, most: 4_000_000).flatMap({ try? Data(contentsOf: $0) }) else { return made }
                // Only a question, or nothing to change.
                if now == drawn || (drawn == nil && now == before) { return made }
                drawn = now
                step(looked ? "Drawing it" : "Drawing a first look")
                let result = draw(now, run)
                if run.isStopped { made.answer.problem = "Stopped."; return made }
                if let error = result.error {
                    guard attempt < Self.repairs else {
                        made.answer.problem = "The scene couldn't be drawn, and trying to fix it didn't help. Ask for it in another way. (\(ScheduledGitHub.line(error, limit: 200)))"
                        return made
                    }
                    step("Fixing a mistake")
                    made.answer = ask(StudioScene.repair(error))
                    continue
                }
                made.asset = result.asset
                guard !looked, let picture = result.asset.map({ folder.appendingPathComponent("files").appendingPathComponent($0.file) }) else { return made }
                // One look at its own first picture: a scene written blind is often framed badly.
                looked = true
                let shown = work.appendingPathComponent("picture.png")
                try? FileManager.default.removeItem(at: shown)
                try? FileManager.default.copyItem(at: picture, to: shown)
                step("Looking it over")
                let first = made.answer
                made.answer = ask(StudioScene.look, pictures: project.maker == .codex ? [shown] : [])
                if made.answer.problem != nil, !run.isStopped { made.answer = StudioMaker.Answer(text: first.text, session: made.answer.session, dollars: made.answer.dollars) }
            }
            return made
        }

        private func draw(_ script: Data, _ run: StudioRun) -> (asset: StudioAsset?, error: String?) {
            let files = folder.appendingPathComponent("files", isDirectory: true), out = folder.appendingPathComponent("out", isDirectory: true)
            let new = files.appendingPathComponent(".new.py")
            guard (try? script.write(to: new, options: .atomic)) != nil, let name = StudioStore.keep(new, as: "scene.py", in: folder) else { return (nil, "The project's folder is full or can't be written.") }
            try? FileManager.default.removeItem(at: new)
            let size = project.shape.size(1280)
            let info = render(.init(mode: .draft, script: files.appendingPathComponent(name), width: size.width, height: size.height), folder, blender, run)
            if let error = info.error { return (nil, error) }
            guard let picture = StudioStore.keep(out.appendingPathComponent("picture.png"), as: "draft.png", in: folder) else { return (nil, "Blender drew nothing.") }
            let model = StudioStore.keep(out.appendingPathComponent("scene.usdz"), as: "model.usdz", in: folder)
            return (StudioAsset(file: picture, title: ScheduledGitHub.line(title, limit: 90), script: name, camera: info.camera, draft: true, model: model,
                                cameras: info.cameras?.prefix(12).map { ScheduledGitHub.line($0, limit: 40) }, facts: StudioScene.facts(info)), nil)
        }
    }
}
#endif
