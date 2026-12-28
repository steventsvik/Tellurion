#if os(macOS)
import AppKit
import OSLog

/// One terminal on a board: where it sits, and what to start in it again after a relaunch.
struct BoardTile: Codable, Identifiable, Equatable {
    /// The pane's surface id; a restored tile keeps it.
    let id: UUID
    var frame: CGRect
    var cwd: String?
    /// The agent that ran in it (`VerticalTabAgentKind` raw value), if any.
    var agent: String?
    /// The agent's session id, for `claude --resume` and `codex resume`.
    var session: String?
    /// The command the tile was opened with, kept for the record. A restored tile never
    /// types it: see `AgentCLI.resumeCommand`.
    var command: String?
    /// The name given to the tile (by a tool, or by renaming it).
    var title: String?
    /// The account profiles its agents use (provider → profile id; see BoardAccounts).
    var accounts: [String: UUID]?

    /// The agent and session to save for a tile, from what its agent has reported so far. Until
    /// it has, right after a launch or while it starts again, the saved ones are kept: a save
    /// with nothing in them would leave nothing to resume. An agent that quit leaves neither.
    /// `awaited` is a session it has named whose file isn't there yet: after `/clear` that's a
    /// new one, and the one before it must not come back.
    static func resume(reported kind: VerticalTabAgentKind?, session: String?, awaited: String? = nil, quit: Bool,
                       old: BoardTile?) -> (agent: String?, session: String?) {
        if quit { return (nil, nil) }
        guard let kind, kind != .unknown else { return (old?.agent, old?.session) }
        if let session { return (kind.rawValue, session) }
        // The agent is known before its session is.
        guard let old, old.agent == kind.rawValue, awaited == nil || awaited == old.session else { return (kind.rawValue, nil) }
        return (kind.rawValue, old.session)
    }

    /// `accounts` by provider, leaving out any this build doesn't know.
    var chosenAccounts: [BoardAccount.Provider: UUID] {
        Dictionary(uniqueKeysWithValues: (accounts ?? [:]).compactMap { key, value in
            BoardAccount.Provider(rawValue: key).map { ($0, value) }
        })
    }

    /// `chosenAccounts` the way it's saved, by the provider's name; nil for none.
    static func savedAccounts(_ chosen: [BoardAccount.Provider: UUID]?) -> [String: UUID]? {
        chosen.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }
    }
}

/// A board: its tiles, where you were looking, and its window. Saved as versioned JSON in
/// ~/.ghostty-extreme/boards/<id>.json on every change.
struct BoardWorkspace: Codable, Identifiable, Equatable {
    struct Camera: Codable, Equatable {
        /// The top-left corner of the visible part of the board, in board points.
        var origin: CGPoint
        var zoom: CGFloat
    }

    var version = BoardStore.currentVersion
    let id: UUID
    var name: String
    /// The folder new terminals and agents start in.
    var folder: String?
    var tiles: [BoardTile] = []
    var camera: Camera?
    var windowFrame: CGRect?
    /// Each project's color on this board (an index into BoardProjects.palette).
    var colors: [String: Int]?
    var sketches: [BoardSketch]?
    var cards: [BoardCard]?
    /// Leads and the tiles they run (see OrchestratorTeams).
    var teams: [OrchestratorTeam]?
    /// Groups you made (see BoardNamedGroups).
    var groups: [BoardGroupNode]?
    /// Big text on the board (see BoardLabels).
    var labels: [BoardLabelNode]?
    /// Ink drawn on the board (see BoardInk).
    var ink: [BoardInkStroke]?
    /// Tiles that left for classic windows with the switch to Classic, and where they were. Their
    /// ink, groups and wires stay with the board until they come back (see BoardController.releaseForClassic).
    var released: [BoardTile]?
    /// The layout the board keeps its terminals in (a `BoardLayout`), when it keeps one.
    var layout: String?
    /// The layout picked last, which Keep Arranged starts with.
    var lastLayout: String?
    /// Open when Tellurion last quit; reopened at launch.
    var open = true
    var updated = Date()

    init(name: String, folder: String?) {
        self.id = UUID()
        self.name = name
        self.folder = folder
    }

    /// The board with its released tiles forgotten, as BoardController.forgetReleased does for
    /// an open one: ink anchored to them, their group memberships and team wires go, and so do
    /// groups left empty. For a board that isn't open when every classic terminal has come back.
    func forgettingReleased() -> BoardWorkspace {
        guard let gone = released, !gone.isEmpty else { return self }
        var workspace = self
        workspace.released = nil
        let present = Set(tiles.map(\.id))
        let nodes = present.union((sketches ?? []).map(\.id)).union((cards ?? []).map(\.id)).union((labels ?? []).map(\.id))
        workspace.ink = ink.map { strokes in strokes.filter { $0.anchor.map(nodes.contains) ?? true } }
        var groups = self.groups ?? []
        for index in groups.indices { groups[index].tiles.removeAll { !present.contains($0) } }
        groups.removeAll { $0.tiles.isEmpty }
        workspace.groups = groups.isEmpty ? nil : groups
        let groupIDs = Set(groups.map(\.id))
        workspace.teams = teams.map { teams in
            teams.map { team in
                var team = team
                team.members.removeAll { !present.contains($0.tile) }
                team.groups.removeAll { key in OrchestratorTeams.groupID(key).map { !groupIDs.contains($0) } ?? false }
                return team
            }
        }
        return workspace
    }
}

enum BoardStore {
    /// The boards' logger, shared by the board files that save things.
    static let log = StoredFile.logger("Board")

    static var folder: URL { AgentTools.root.appendingPathComponent("boards", isDirectory: true) }

    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    /// The newest board file this build writes and fully understands.
    static let currentVersion = 1

    /// A board as it came from its file. `readOnly`: the file is from a newer build, or has
    /// things this build doesn't know, so saving the board would lose them.
    struct Decoded: Equatable {
        var workspace: BoardWorkspace
        var readOnly: Bool
    }

    /// Reads a board file's contents. A card of a kind this build doesn't know is left out and
    /// a group with an unknown role shows as General, rather than the whole board failing to
    /// load; either makes the board read-only, as does a newer `version`.
    static func decode(_ data: Data) throws -> Decoded {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var data = data
        var readOnly = false
        if var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var changed = false
            if let cards = object["cards"] as? [[String: Any]] {
                let known = cards.filter { ($0["kind"] as? String).flatMap(BoardCard.Kind.init(rawValue:)) != nil }
                if known.count != cards.count {
                    object["cards"] = known
                    changed = true
                }
            }
            if var groups = object["groups"] as? [[String: Any]] {
                for index in groups.indices where (groups[index]["role"] as? String).flatMap(BoardRole.init(rawValue:)) == nil {
                    groups[index]["role"] = BoardRole.general.rawValue
                    object["groups"] = groups
                    changed = true
                }
            }
            if changed {
                data = try JSONSerialization.data(withJSONObject: object)
                readOnly = true
            }
        }
        let workspace = try decoder.decode(BoardWorkspace.self, from: data)
        return Decoded(workspace: workspace, readOnly: readOnly || workspace.version > currentVersion)
    }

    private static let lock = NSLock()
    private static var readOnlyBoards: Set<UUID> = []
    /// Files already logged as unreadable, by name and size, so listing the boards again
    /// doesn't log them again.
    private static var reported: Set<String> = []

    /// Whether the board is never saved: its file has more in it than this build understands.
    static func isReadOnly(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return readOnlyBoards.contains(id)
    }

    /// Every saved board, most recently changed first. A file that can't be decoded is
    /// logged and left where it is.
    ///
    /// The list is asked for often (the board list, the menu bar, the home page), and a board
    /// with sketches is a large file, so a file is only read again when its size or date changed.
    static func all() -> [BoardWorkspace] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        // Before the folder is read: a save that lands in between is then found in its file.
        lock.lock()
        let unwritten = pending.mapValues(\.board)
        lock.unlock()
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.pathExtension == "json" }
        var boards = Array(unwritten.values)
        var kept: [String: Loaded] = [:]
        for file in files where unwritten[file.lastPathComponent] == nil {
            let values = try? file.resourceValues(forKeys: Set(keys))
            let stamp = stamp(values)
            lock.lock()
            let before = loaded[file.lastPathComponent]
            lock.unlock()
            if let before, before.stamp == stamp, values != nil {
                kept[file.lastPathComponent] = before
                boards.append(before.board)
            } else if let board = load(file) {
                kept[file.lastPathComponent] = Loaded(stamp: stamp, board: board)
                boards.append(board)
            }
        }
        lock.lock()
        // Only what's on disk now is remembered, so deleted boards don't stay in memory.
        loaded = kept.merging(loaded.filter { unwritten[$0.key] != nil }) { a, _ in a }
        lock.unlock()
        return boards.sorted { $0.updated > $1.updated }
    }

    private struct Loaded {
        let stamp: String
        let board: BoardWorkspace
    }
    private static var loaded: [String: Loaded] = [:]

    private static func stamp(_ values: URLResourceValues?) -> String {
        "\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0):\(values?.fileSize ?? -1)"
    }

    private static func load(_ file: URL) -> BoardWorkspace? {
        do {
            let data = try Data(contentsOf: file)
            let decoded = try decode(data)
            guard decoded.workspace.version >= 1 else { return nil }
            lock.lock()
            var isNew = false
            if decoded.readOnly {
                isNew = readOnlyBoards.insert(decoded.workspace.id).inserted
            } else {
                readOnlyBoards.remove(decoded.workspace.id)
            }
            lock.unlock()
            if isNew {
                log.error("Board \(file.lastPathComponent, privacy: .public) has things from a newer Tellurion (version \(decoded.workspace.version)); it opens but isn't saved here")
            }
            return decoded.workspace
        } catch {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            lock.lock()
            let isNew = reported.insert("\(file.lastPathComponent):\(size)").inserted
            lock.unlock()
            if isNew {
                log.error("Couldn't load board \(file.lastPathComponent, privacy: .public): \(StoredFile.summary(of: error), privacy: .public)")
            }
            return nil
        }
    }

    /// Boards handed to `save` that aren't in their files yet, by file name. `all` lists these
    /// rather than the older files. The number tells a save from a later one of the same board.
    private static var pending: [String: (number: Int, board: BoardWorkspace)] = [:]
    private static var saves = 0
    /// Encodes and writes, one save after another, so an older one never lands on a newer one.
    private static let writer = DispatchQueue(label: "com.steventsvik.ghostty-extreme.boards", qos: .utility)

    /// Saves a board, encoding and writing it off the main thread. `wait` returns only once it's
    /// on disk: for quitting and closing, after which there may be no app left to write it.
    /// `failed` is called on the main thread when it couldn't be written.
    static func save(_ workspace: BoardWorkspace, wait: Bool = false, failed: (() -> Void)? = nil) {
        // A board from a newer build keeps its file as that build wrote it.
        guard !isReadOnly(workspace.id) else { return }
        let name = file(workspace.id).lastPathComponent
        lock.lock()
        saves += 1
        let number = saves
        pending[name] = (number, workspace)
        lock.unlock()
        let work = { write(number, name) { if let failed { DispatchQueue.main.async(execute: failed) } } }
        if wait { writer.sync(execute: work) } else { writer.async(execute: work) }
    }

    /// On `writer`. A save that a later one replaced, or whose board was deleted, is skipped.
    private static func write(_ number: Int, _ name: String, failed: () -> Void) {
        lock.lock()
        let save = pending[name]
        lock.unlock()
        guard let save, save.number == number else { return }
        let encoder = StoredFile.encoder
        encoder.dateEncodingStrategy = .iso8601
        let url = folder.appendingPathComponent(name)
        // If this fails the board stays open with its last saved state on disk; the next save tries again.
        let written = StoredFile.write(json: save.board, to: url, what: "board \(save.board.id.uuidString)", log: log, encoder: encoder)
        let values = written ? try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) : nil
        lock.lock()
        // What was written is what the file holds: listing the boards needn't decode it again.
        if let values { loaded[name] = Loaded(stamp: stamp(values), board: save.board) }
        if pending[name]?.number == number { pending[name] = nil }
        lock.unlock()
        if !written { failed() }
    }

    /// Returns once everything handed to `save` so far has been written.
    static func finishSaving() { writer.sync {} }

    /// Whether the board has a file (one deleted behind the app's back is written again).
    static func isSaved(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: file(id).path) }

    static func delete(_ id: UUID) {
        let file = file(id)
        lock.lock()
        pending[file.lastPathComponent] = nil
        lock.unlock()
        // After a save under way, which would bring the file back.
        writer.sync { try? FileManager.default.removeItem(at: file) }
    }

    /// "Board", or "Board 2" when that's taken.
    static func newName(_ base: String = "Board") -> String {
        uniqueName(base, taken: Set(all().map(\.name)))
    }

    /// `base`, or "base 2" (3, …) when that's taken.
    static func uniqueName(_ base: String, taken: Set<String>) -> String {
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}

/// When a change is saved: once things have been quiet for a moment, but never later than
/// `longest` after the first change waiting, however steadily more keep coming.
struct BoardSaveDelay {
    static let quiet: TimeInterval = 0.8
    static let longest: TimeInterval = 5

    /// When the oldest change waiting to be saved was made.
    private var since: TimeInterval?

    /// How long to wait after a change at `now` (any clock that only goes forward).
    mutating func delay(at now: TimeInterval) -> TimeInterval {
        let first = since ?? now
        since = first
        return min(Self.quiet, max(0, first + Self.longest - now))
    }

    mutating func saved() { since = nil }
}
#endif
