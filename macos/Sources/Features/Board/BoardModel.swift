#if os(macOS)
import AppKit
import Combine
import GhosttyKit
import SwiftUI

/// What the board's views draw: where each tile is, which is on top, and the zoom.
final class BoardModel: ObservableObject {
    /// The tiles in the window's tree, in the order they were added.
    @Published var surfaces: [Ghostty.SurfaceView] = []
    /// Not published: they change on every step of a drag, and no SwiftUI view draws them. The
    /// tiles follow `framesDidChange` (see BoardTiles).
    var frames: [UUID: CGRect] = [:] { didSet { framesDidChange.send() } }
    let framesDidChange = PassthroughSubject<Void, Never>()
    /// Back to front.
    @Published var order: [UUID] = []
    /// The zoom once a pinch or zoom animation has settled (not every step of it).
    @Published var zoom: CGFloat = 1
    @Published var showComposer = false
    @Published var showOrchestratorComposer = false
    /// The Group composer, from the bar's Group chip (prefilled when editing a preset).
    @Published var showGroupComposer = false
    @Published var showMissionMap = false
    @Published var showDocuments = false
    @Published var showAccounts = false
    /// Which account profiles each tile's agents use (see BoardAccounts).
    @Published var tileAccounts: [UUID: [BoardAccount.Provider: UUID]] = [:]
    var groupComposerPreset: BoardPreset?
    @Published var showSidebar = true
    @Published var name = ""
    /// Bumped when an agent on this board changes, so the list and tiles refresh.
    @Published var agentTick = 0
    /// The tile with the cursor, or the last one that had it.
    @Published var focused: Weak<Ghostty.SurfaceView>?
    /// Names given to tiles, shown instead of the terminal's title.
    @Published var titles: [UUID: String] = [:]
    /// Each tile's project (see BoardProjects), and each project's color on this board.
    @Published var projects: [UUID: String] = [:]
    @Published var colors: [String: Int] = [:]
    /// Drawings on the board (see BoardSketch).
    @Published var sketches: [BoardSketch] = []
    /// Notes, checklists and kanban boards (see BoardCard).
    @Published var cards: [BoardCard] = []
    /// The sketch with the keyboard, if one has it.
    @Published var focusedSketch: UUID?
    /// Tiles whose processes are stopped (see PanePause).
    @Published var paused: Set<UUID> = []
    /// Orchestrators and what's wired to them (see OrchestratorTeams).
    @Published var teams: [OrchestratorTeam] = []
    /// Groups you made (see BoardNamedGroups).
    @Published var groups: [BoardGroupNode] = []
    /// Big text on the board, and ink drawn on it.
    @Published var labels: [BoardLabelNode] = []
    @Published var ink: [BoardInkStroke] = []
    /// Tiles that moved to classic windows with the switch to Classic, and where they were. Not on
    /// the board until they come back; their ink, groups and wires wait for them (see releaseForClassic).
    var released: [BoardTile] = []
    /// The tiles on the board and those away in windows: what ink, groups and wires may refer to.
    var tileIDs: Set<UUID> { Set(surfaces.map(\.id)).union(released.map(\.id)) }
    /// What a click on the board does (see BoardPalettes).
    @Published var tool: BoardTool = .select
    @Published var inkColor = UserDefaults.standard.integer(forKey: "BoardInkColor") {
        didSet { UserDefaults.standard.set(inkColor, forKey: "BoardInkColor") }
    }
    @Published var inkWidth: CGFloat = UserDefaults.standard.object(forKey: "BoardInkWidth") as? CGFloat ?? 2.5 {
        didSet { UserDefaults.standard.set(inkWidth, forKey: "BoardInkWidth") }
    }
    /// The radial menu: where it opened in the window (SwiftUI points) and on the board.
    @Published var radial: (window: CGPoint, board: CGPoint)?
    /// The orchestrator that clicks on tiles and groups wire to, while connecting.
    @Published var wiring: UUID?
    /// The next change to `frames` slides the tiles there instead of jumping.
    var animateNextLayout = false
    /// The layout the board keeps its terminals in as they open and close, if it keeps one.
    @Published var keptLayout: BoardLayout?
    /// The last layout picked that a board can keep: what Keep Arranged starts with.
    var lastLayout: BoardLayout?
    /// Where the view was left by the last fit to an arrangement, and how many such fits are
    /// on their way: while the view is still there, it shows everything (see `showsEverything`).
    var fittedCamera: (zoom: CGFloat, origin: CGPoint)?
    var fitsPending = 0

    /// The color of a tile's project, if it's in one.
    func color(of id: UUID) -> Int? { projects[id].flatMap { colors[$0] } }

    /// Every tile on the board: terminals and sketches.
    var nodeIDs: [UUID] { surfaces.map(\.id) + sketches.map(\.id) + cards.map(\.id) + labels.map(\.id) }

    var stacked: [Ghostty.SurfaceView] {
        surfaces.sorted { (order.firstIndex(of: $0.id) ?? -1) < (order.firstIndex(of: $1.id) ?? -1) }
    }
}
#endif
