#if os(macOS)
import Foundation

/// What a Studio project makes. Each has its own workspace with only that job's tools.
enum StudioKind: String, Codable, CaseIterable, Identifiable {
    case scene

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scene: return "3D scene"
        }
    }

    var detail: String {
        switch self {
        case .scene: return "Rooms, products and objects, built and rendered in Blender"
        }
    }

    var symbol: String {
        switch self {
        case .scene: return "cube.transparent"
        }
    }

    var placeholder: String {
        switch self {
        case .scene: return "Describe the scene, or what to change"
        }
    }

    /// Things to start from, in an empty project.
    var starters: [String] {
        switch self {
        case .scene:
            return ["A small reading corner: an armchair, a floor lamp and a window with evening light",
                    "A matte black water bottle on a stone plinth, lit like a product photo",
                    "A cozy bedroom seen from the door, warm lamp light, wooden floor"]
        }
    }
}

/// Something made in a project, or brought into it.
struct StudioAsset: Codable, Equatable, Identifiable {
    enum Media: String, Codable { case picture, video, sound, model }

    var id = UUID()
    /// Its name in the project's "files" folder.
    var file: String
    var media = Media.picture
    /// What was asked for, in a few words.
    var title: String
    var date = Date()
    /// 3D: the script it was drawn from, the camera, and whether it's a draft.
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
            guard UUID(uuidString: folder.lastPathComponent) != nil, FileManager.default.fileExists(atPath: file.path),
                  case .loaded(let project) = StoredFile.load(StudioProject.self, from: file, what: "a Studio project", log: log) else { return nil }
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
        let kind = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        for number in 1..<100_000 {
            let name = String(format: "%03d-%@.%@", number, stem, kind)
            let to = files.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: to.path) { continue }
            return (try? FileManager.default.copyItem(at: made, to: to)) == nil ? nil : name
        }
        return nil
    }
}

/// A run you can stop: one program at a time, of however many a piece of work needs.
final class StudioRun: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    let agent = HeadlessAgent.Run()

    var isStopped: Bool { lock.withLock { stopped } }

    func stop() {
        let running = lock.withLock { () -> Process? in
            stopped = true
            return process
        }
        agent.stop()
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
