#if os(macOS)
import Foundation

/// What a Studio project makes. Each has its own workspace with only that job's tools.
enum StudioKind: String, Codable, CaseIterable, Identifiable {
    case scene, image, film, sound, scan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scene: return "3D scene"
        case .image: return "Picture"
        case .film: return "Film"
        case .sound: return "Sound"
        case .scan: return "3D scan"
        }
    }

    var detail: String {
        switch self {
        case .scene: return "Rooms, products and objects, built and rendered in Blender"
        case .image: return "Painted by Codex on your ChatGPT plan, or your own photo to change"
        case .film: return "Pictures and clips cut together, with words, music and movement"
        case .sound: return "Effects and small pieces of music, a voice reading, and trims"
        case .scan: return "Photos of a real thing, turned into a 3D model on this Mac"
        }
    }

    var symbol: String {
        switch self {
        case .scene: return "cube.transparent"
        case .image: return "photo"
        case .film: return "film"
        case .sound: return "waveform"
        case .scan: return "camera.viewfinder"
        }
    }

    var placeholder: String {
        switch self {
        case .scene: return "Describe the scene, or what to change"
        case .image: return "Describe the picture, or what to change"
        case .film: return "Describe the film, or what to change"
        case .sound: return "Describe the sound, or what to change"
        case .scan: return ""
        }
    }

    /// Things to start from, in an empty project.
    var starters: [String] {
        switch self {
        case .scene:
            return ["A small reading corner: an armchair, a floor lamp and a window with evening light",
                    "A matte black water bottle on a stone plinth, lit like a product photo",
                    "A cozy bedroom seen from the door, warm lamp light, wooden floor"]
        case .image:
            return ["A lighthouse on a cliff at dusk, painted in gouache",
                    "An app icon: a small brass telescope on deep blue, simple shapes",
                    "A quiet street in the rain at night, warm windows, seen from above"]
        case .sound:
            return ["A soft, friendly chime for when something is done",
                    "Rain on a window with a low, distant rumble, to loop",
                    "Twenty seconds of calm music: slow chords and a few high notes"]
        case .film, .scan: return []
        }
    }

    /// What can be brought into it.
    var takes: [StudioAsset.Media] {
        switch self {
        case .scene: return [.picture, .model]
        case .image: return [.picture]
        case .film: return [.picture, .video, .sound]
        case .sound: return [.sound]
        case .scan: return []
        }
    }
}

/// Something made in a project, or brought into it.
struct StudioAsset: Codable, Equatable, Identifiable {
    enum Media: String, Codable {
        case picture, video, sound, model

        /// What a file is, by its name.
        static func of(_ url: URL) -> Media? {
            switch url.pathExtension.lowercased() {
            case "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp": return .picture
            case "mov", "mp4", "m4v": return .video
            case "wav", "mp3", "m4a", "aif", "aiff", "caf", "flac", "aac": return .sound
            case "usdz": return .model
            default: return nil
            }
        }

        var symbol: String {
            switch self {
            case .picture: return "photo"
            case .video: return "film"
            case .sound: return "waveform"
            case .model: return "cube"
            }
        }
    }

    var id = UUID()
    /// Its name in the project's "files" folder.
    var file: String
    var media = Media.picture
    /// What was asked for, in a few words.
    var title: String
    var date = Date()
    /// How long a clip or a sound lasts.
    var seconds: Double?
    /// What it was made from: a scene's script, a sound's recipe or a film's cut. Nil for what was brought in.
    /// 3D: the camera, and whether it's a draft.
    var script: String?
    var camera: String?
    var draft: Bool?
    /// 3D: the model to turn around, and the scene's other cameras.
    var model: String?
    var cameras: [String]?
    var facts: String?
}

struct StudioMessage: Codable, Equatable, Identifiable {
    enum Role: String, Codable { case you, agent }

    var id = UUID()
    var role: Role
    var text: String
    var problem: String?
    var dollars: Double?
}

struct StudioProject: Codable, Equatable, Identifiable {
    enum Shape: String, Codable, CaseIterable, Identifiable {
        case wide = "16:9", tall = "9:16", square = "1:1", photo = "4:3"

        var id: String { rawValue }

        /// The size for a long side of `long`, in even numbers.
        func size(_ long: Int) -> (width: Int, height: Int) {
            let short: Int
            switch self {
            case .wide, .tall: short = long * 9 / 16
            case .square: short = long
            case .photo: short = long * 3 / 4
            }
            let even = short / 2 * 2
            return self == .tall ? (even, long) : (long, even)
        }
    }

    var id = UUID()
    var kind: StudioKind
    var name: String
    var date = Date()
    var messages: [StudioMessage] = []
    var assets: [StudioAsset] = []
    var shape = Shape.wide
    /// Who writes in it, its model, and its conversation there.
    var maker = StudioMaker.claude
    var model: String?
    var session: String?
    /// Library things added since the maker was last told.
    var added: [String] = []
    /// A film's pieces, and as they were when it was last made.
    var cut: StudioCut?
    var madeCut: StudioCut?

    /// What a film can be cut from: everything here that isn't a film it made.
    var things: [StudioFilm.Thing] {
        assets.filter { $0.script == nil && $0.media != .model }.map { StudioFilm.Thing(file: $0.file, media: $0.media, title: $0.title, seconds: $0.seconds) }
    }

    var dollars: Double { messages.compactMap(\.dollars).reduce(0, +) }

    static func name(for text: String) -> String {
        let line = ScheduledGitHub.line(text, limit: 200)
        let words = line.split(separator: " ")
        var name = ""
        for word in words {
            guard name.count + word.count < 42 else { break }
            name += (name.isEmpty ? "" : " ") + word
            // "A reading corner: with an armchair" is about a reading corner.
            if name.count > 8, let end = name.last, ":,.;".contains(end) { break }
        }
        return name.isEmpty ? "Untitled" : name.trimmingCharacters(in: CharacterSet(charactersIn: ",.:;"))
    }
}

/// Projects on disk: `~/.ghostty-extreme/studio/<id>/` holds `project.json`, `files` (what was
/// made), `work` (what the maker may write in) and `out` (what Blender may write in).
enum StudioStore {
    static var root: URL { AgentTools.root.appendingPathComponent("studio", isDirectory: true) }
    private static let log = StoredFile.logger("Studio")

    static func folder(_ id: UUID, root: URL = StudioStore.root) -> URL { root.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true) }

    static func load(root: URL = StudioStore.root) -> [StudioProject] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder -> StudioProject? in
            let file = folder.appendingPathComponent("project.json")
            guard let id = UUID(uuidString: folder.lastPathComponent), FileManager.default.fileExists(atPath: file.path),
                  case .loaded(var project) = StoredFile.load(StudioProject.self, from: file, what: "a Studio project", log: log), project.id == id else { return nil }
            // Any program of yours can write that file: a name in it never leads out of the folder.
            project.assets.removeAll { ![$0.file, $0.script, $0.model].compactMap { $0 }.allSatisfy(isPlain) }
            return project
        }.sorted { $0.date > $1.date }
    }

    @discardableResult
    static func save(_ project: StudioProject, root: URL = StudioStore.root) -> Bool {
        let folder = folder(project.id, root: root)
        for part in ["files", "work"] {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(part, isDirectory: true), withIntermediateDirectories: true)
        }
        return StoredFile.write(json: project, to: folder.appendingPathComponent("project.json"), what: "a Studio project", log: log)
    }

    /// Whether `name` is a file's name and nothing more: no folder, and not a hidden file.
    static func isPlain(_ name: String) -> Bool { !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") }

    /// Takes away what a run that was cut short left half made. Only when nothing is under way.
    static func tidy(_ id: UUID, root: URL = StudioStore.root) {
        let files = folder(id, root: root).appendingPathComponent("files", isDirectory: true)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: files.path)) ?? [] where name.hasPrefix(".new") {
            try? FileManager.default.removeItem(at: files.appendingPathComponent(name))
        }
    }

    /// Makes sure `folder` is a folder itself. What a maker or a scene may write in could have
    /// been swapped for a link to a folder of yours: the link is taken away, never followed.
    static func own(_ folder: URL) throws {
        let type = (try? FileManager.default.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType
        if type == .typeDirectory { return }
        if type != nil { try FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// `url` if it's a plain file of a sensible size: what a maker or Blender left could be a
    /// link to something of yours.
    static func regular(_ url: URL, most: Int = 2_000_000_000) -> URL? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path), facts[.type] as? FileAttributeType == .typeRegular,
              let size = facts[.size] as? Int, size > 0, size <= most else { return nil }
        return url
    }

    /// Copies something made into the project's files under the next free number.
    static func keep(_ made: URL, as name: String, in folder: URL) -> String? {
        guard let made = regular(made) else { return nil }
        let files = folder.appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        // Copied beside them first, so a full disk never leaves half a file under a real name.
        let new = files.appendingPathComponent(".new-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: new) }
        guard (try? FileManager.default.copyItem(at: made, to: new)) != nil else { return nil }
        let kind = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        for number in 1..<100_000 {
            let name = String(format: "%03d-%@.%@", number, stem, kind)
            let to = files.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: to.path) { continue }
            return (try? FileManager.default.moveItem(at: new, to: to)) == nil ? nil : name
        }
        return nil
    }
}

/// A run you can stop: one program at a time, of however many a piece of work needs.
final class StudioRun: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    private var ending: (() -> Void)?
    let agent = HeadlessAgent.Run()

    var isStopped: Bool { lock.withLock { stopped } }

    /// What else to do when it's stopped, for work that isn't a program.
    func onStop(_ work: @escaping () -> Void) {
        let late = lock.withLock { () -> Bool in
            ending = work
            return stopped
        }
        if late { work() }
    }

    func stop() {
        let (running, ending) = lock.withLock { () -> (Process?, (() -> Void)?) in
            stopped = true
            return (process, self.ending)
        }
        agent.stop()
        ending?()
        if let running { Self.end(running) }
    }

    private static func end(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    }

    func run(_ process: Process, limit: TimeInterval) -> ProcessRunner.Output {
        let go = lock.withLock { () -> Bool in
            if !stopped { self.process = process }
            return !stopped
        }
        guard go else { return ProcessRunner.Output(status: 15, stdout: Data(), stderr: Data()) }
        defer { lock.withLock { self.process = nil } }
        // Stopped between the two: it has started by the time this looks.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [weak self] in if self?.isStopped == true { Self.end(process) } }
        return ProcessRunner.run(process, timeout: limit, maxOutput: 1_000_000)
    }
}
#endif
