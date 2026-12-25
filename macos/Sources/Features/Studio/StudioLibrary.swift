#if os(macOS)
import CryptoKit
import Foundation

/// Free (CC0) models, textures and skies from Poly Haven, for 3D scenes. Asked only when you open
/// the library; files come only from its two addresses, are never larger than was said, and are
/// checked against their sums. (The small pictures in the list are shown from a third of its own.)
enum StudioLibrary {
    enum Kind: String, CaseIterable, Identifiable {
        case models, textures, hdris

        var id: String { rawValue }
        var title: String { self == .models ? "Models" : self == .textures ? "Textures" : "Skies and light" }
    }

    struct Item: Identifiable, Equatable {
        var id: String
        var name: String
        var words: [String]
        var downloads: Int

        var thumbnail: URL? { URL(string: "https://cdn.polyhaven.com/asset_img/thumbs/\(id).png?width=200&height=200") }
        static let page = URL(string: "https://polyhaven.com")!
    }

    struct File: Equatable {
        var url: URL
        var md5: String
        var size: Int
        /// Where it goes under the thing's own folder.
        var path: String
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let hosts: Set<String> = ["api.polyhaven.com", "dl.polyhaven.org"]
    static let mostBytes = 400_000_000
    /// The most its lists may be, and the most files one thing may have.
    static let mostList = 60_000_000, mostFiles = 300

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 30
        settings.httpAdditionalHeaders = ["User-Agent": "Tellurion"]
        return URLSession(configuration: settings)
    }()

    /// One file on its way, into memory or onto the disk: let go once it's larger than it may be.
    private final class Fetch: NSObject, URLSessionDataDelegate {
        private let most: Int, file: FileHandle?
        private(set) var data = Data()
        private var count = 0, sum = Insecure.MD5(), problem: Error?
        private let lock = NSLock()
        private var waiting: CheckedContinuation<Void, Error>?, ended: Result<Void, Error>?
        /// Its MD5, once it's whole.
        var md5: String { sum.finalize().map { String(format: "%02x", $0) }.joined() }

        init(most: Int, file: FileHandle?) { (self.most, self.file) = (most, file) }

        func urlSession(_: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse, completionHandler answer: @escaping (URLSession.ResponseDisposition) -> Void) {
            if (response as? HTTPURLResponse)?.statusCode != 200 { problem = Failure("Poly Haven didn't answer. Try again in a while.") }
            if response.expectedContentLength > Int64(most) { problem = Failure("Poly Haven sent more than it said it would.") }
            answer(problem == nil ? .allow : .cancel)
        }

        func urlSession(_: URLSession, dataTask task: URLSessionDataTask, didReceive new: Data) {
            guard problem == nil else { return }
            count += new.count
            do {
                guard count <= most else { throw Failure("Poly Haven sent more than it said it would.") }
                sum.update(data: new)
                if let file { try file.write(contentsOf: new) } else { data.append(new) }
            } catch {
                problem = error
                task.cancel()
            }
        }

        func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
            let result: Result<Void, Error> = (problem ?? error).map { .failure($0) } ?? .success(())
            lock.withLock {
                ended = result
                defer { waiting = nil }
                return waiting
            }?.resume(with: result)
        }

        /// Until it's here. One that was called off can have ended before this.
        func finish() async throws {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                lock.withLock { () -> Result<Void, Error>? in
                    if ended == nil { waiting = done }
                    return ended
                }.map { done.resume(with: $0) }
            }
        }

        /// A redirect elsewhere isn't followed.
        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler done: @escaping (URLRequest?) -> Void) {
            done(StudioLibrary.isAllowed(request.url) ? request : nil)
        }
    }

    static func isAllowed(_ url: URL?) -> Bool { url?.scheme == "https" && hosts.contains(url?.host ?? "") }

    static func isID(_ id: String) -> Bool {
        (1...100).contains(id.count) && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_-".unicodeScalars.contains($0)) }
    }

    private static func fetch(_ url: URL, most: Int, into file: FileHandle? = nil, session: URLSession?) async throws -> Fetch {
        guard isAllowed(url) else { throw Failure("Poly Haven gave an address that isn't its own.") }
        let fetch = Fetch(most: most, file: file), task = (session ?? Self.session).dataTask(with: url)
        task.delegate = fetch
        try await withTaskCancellationHandler {
            task.resume()
            try await fetch.finish()
        } onCancel: { task.cancel() }
        return fetch
    }

    private static func get(_ url: URL, session: URLSession? = nil) async throws -> Data { try await fetch(url, most: mostList, session: session).data }

    // MARK: Looking

    @MainActor private static var kept: [Kind: [Item]] = [:]

    @MainActor static func all(_ kind: Kind) async throws -> [Item] {
        if let found = kept[kind] { return found }
        let data = try await get(URL(string: "https://api.polyhaven.com/assets?t=\(kind.rawValue)")!)
        let items = try await Task.detached { try read(data) }.value
        kept[kind] = items
        return items
    }

    static func read(_ data: Data) throws -> [Item] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { throw Failure("Poly Haven's list couldn't be read.") }
        return json.compactMap { id, facts in
            guard isID(id) else { return nil }
            let words = (facts["tags"] as? [String] ?? []) + (facts["categories"] as? [String] ?? [])
            return Item(id: id, name: ScheduledGitHub.line(facts["name"] as? String ?? id, limit: 60), words: words.map { $0.lowercased() },
                        downloads: (facts["download_count"] as? NSNumber)?.intValue ?? 0)
        }.sorted { ($0.downloads, $1.id) > ($1.downloads, $0.id) }
    }

    /// Those with every word of `text` in their name, tags or categories; a name first.
    static func matching(_ text: String, in items: [Item]) -> [Item] {
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return items }
        func named(_ item: Item) -> Bool { words.allSatisfy { item.name.lowercased().contains($0) } }
        let found = items.filter { item in words.allSatisfy { word in item.name.lowercased().contains(word) || item.words.contains { $0.hasPrefix(word) } } }
        return found.filter(named) + found.filter { !named($0) }
    }

    // MARK: Getting

    /// The files a thing is made of, at the smallest size that looks good.
    static func files(_ data: Data, kind: Kind, id: String) throws -> [File] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure("Poly Haven's answer couldn't be read.") }
        func at(_ keys: String...) -> [String: Any]? { keys.reduce(json as Any?) { ($0 as? [String: Any])?[$1] } as? [String: Any] }
        func file(_ facts: [String: Any]?, _ path: String) throws -> File? {
            guard let facts, let text = facts["url"] as? String, let url = URL(string: text), let md5 = facts["md5"] as? String,
                  let size = (facts["size"] as? NSNumber)?.doubleValue else { return nil }
            guard size >= 0, size <= Double(mostBytes) else { throw Failure("It's too large to bring in.") }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard isAllowed(url), !path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0.hasPrefix(".") }) else { throw Failure("Poly Haven's answer wasn't what was expected.") }
            return File(url: url, md5: md5, size: Int(size), path: path)
        }
        var files: [File] = []
        switch kind {
        case .hdris:
            if let sky = try file(at("hdri", "2k", "hdr") ?? at("hdri", "1k", "hdr"), "\(id).hdr") { files.append(sky) }
        case .textures:
            for (map, name) in [("Diffuse", "diff"), ("Rough", "rough"), ("nor_gl", "nor_gl")] {
                if let one = try file(at(map, "2k", "jpg") ?? at(map, "1k", "jpg"), "\(name).jpg") { files.append(one) }
            }
        case .models:
            guard let model = at("gltf", "1k", "gltf") ?? at("gltf", "2k", "gltf"), let main = try file(model, "\(id).gltf") else { break }
            files.append(main)
            for (path, facts) in model["include"] as? [String: Any] ?? [:] {
                if let one = try file(facts as? [String: Any], path) { files.append(one) }
            }
        }
        guard !files.isEmpty else { throw Failure("Poly Haven has no file of it that fits.") }
        guard files.count <= mostFiles, files.reduce(0, { $0 + $1.size }) <= mostBytes else { throw Failure("It's too large to bring in.") }
        return files
    }

    /// Downloads one into `library`, and says how the maker is told of it. `session` is its own except in tests.
    static func add(_ item: Item, kind: Kind, to library: URL, session: URLSession? = nil) async throws -> String {
        guard isID(item.id), let ask = URL(string: "https://api.polyhaven.com/files/\(item.id)") else { throw Failure("That isn't something from Poly Haven.") }
        let files = try files(try await get(ask, session: session), kind: kind, id: item.id)
        let folder = library.appendingPathComponent(item.id, isDirectory: true)
        for folder in [library.deletingLastPathComponent(), library] { try StudioStore.own(folder) }
        let made = library.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: made) }
        for file in files {
            try Task.checkCancellation()
            let to = made.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: to)
            let handle = try FileHandle(forWritingTo: to)
            defer { try? handle.close() }
            guard try await fetch(file.url, most: file.size, into: handle, session: session).md5 == file.md5.lowercased() else {
                throw Failure("\(item.name) didn't arrive whole. Try again.")
            }
        }
        // Its project may have gone to the Trash meanwhile.
        try Task.checkCancellation()
        if !FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.moveItem(at: made, to: folder) }
        return note(item.id, name: item.name, kind: kind)
    }

    static func note(_ id: String, name: String, kind: Kind) -> String {
        switch kind {
        case .models: return "\(name), a model: library/\(id)/\(id).gltf"
        case .textures: return "\(name), a texture set: library/\(id)/ (diff.jpg, rough.jpg, nor_gl.jpg)"
        case .hdris: return "\(name), a sky for light: library/\(id)/\(id).hdr"
        }
    }

    // MARK: Your own

    static let own = ["glb", "obj", "fbx", "usdz", "stl", "ply", "hdr", "exr", "jpg", "jpeg", "png"]

    /// Copies a file of yours in, and says how the maker is told of it.
    static func add(_ file: URL, to library: URL) throws -> String {
        let kind = file.pathExtension.lowercased()
        guard own.contains(kind) else { throw Failure("A scene can use \(own.joined(separator: ", ")) files.") }
        guard let from = StudioStore.regular(file.resolvingSymlinksInPath(), most: mostBytes) else { throw Failure("\(file.lastPathComponent) couldn't be read, or is too large.") }
        let stem = AgentWorktrees.slug(String(file.deletingPathExtension().lastPathComponent.prefix(40)), fallback: "file")
        for folder in [library.deletingLastPathComponent(), library] { try StudioStore.own(folder) }
        for number in 1...999 {
            let name = (number == 1 ? stem : "\(stem)-\(number)") + "." + kind
            let to = library.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: to.path) { continue }
            try FileManager.default.copyItem(at: from, to: to)
            return "\(ScheduledGitHub.line(file.lastPathComponent, limit: 60)), the user's own: library/\(name)"
        }
        throw Failure("There are too many files of that name.")
    }
}
#endif
