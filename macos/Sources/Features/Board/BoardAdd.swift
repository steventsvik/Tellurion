#if os(macOS)
import AppKit
import SwiftUI

/// Everything that can be put on a board, in one list: the toolbar's Add menu and the board's
/// right-click menu are both drawn from it, so they offer the same things under the same
/// names, and a feature switched off in Settings is missing from both.
enum BoardAddition: CaseIterable, Identifiable {
    case terminal, agent, sketch, note, checklist, kanban, label, web, image, media, document, map, orchestrator

    var id: Self { self }

    var title: String {
        switch self {
        case .terminal: return "Terminal"
        case .agent: return "Agent…"
        case .sketch: return "Sketch"
        case .note: return "Note"
        case .checklist: return "Checklist"
        case .kanban: return "Kanban"
        case .label: return "Text Label"
        case .web: return "Web Page"
        case .image: return "Image…"
        case .media: return "Video or Music…"
        case .document: return "Document…"
        case .map: return "Agent Map"
        case .orchestrator: return "Orchestrator…"
        }
    }

    var symbol: String {
        switch self {
        case .terminal: return "terminal"
        case .agent: return "sparkle"
        case .sketch: return "scribble.variable"
        case .note: return BoardCard.Kind.note.symbol
        case .checklist: return BoardCard.Kind.checklist.symbol
        case .kanban: return BoardCard.Kind.kanban.symbol
        case .label: return "textformat"
        case .web: return "globe"
        case .image: return "photo"
        case .media: return BoardCard.Kind.media.symbol
        case .document: return BoardCard.Kind.document.symbol
        case .map: return BoardCard.Kind.map.symbol
        case .orchestrator: return BoardCard.Kind.orchestrator.symbol
        }
    }

    /// Off when its feature is turned off in Settings.
    var isOffered: Bool {
        switch self {
        case .label: return TellurionSettings.isOn(.ink)
        case .web: return TellurionSettings.isOn(.webTiles)
        case .media: return TellurionSettings.isOn(.media)
        case .document: return TellurionSettings.isOn(.documents)
        case .orchestrator: return TellurionSettings.isOn(.orchestrator)
        default: return true
        }
    }

    /// Where a new group starts in a menu.
    var startsGroup: Bool { self == .sketch || self == .web || self == .map }

    /// Goes where you clicked. A document and an orchestrator open a panel first, wherever
    /// that was, so a right-click lists them apart from what it places.
    var isPlaced: Bool { self != .document && self != .orchestrator }

    /// What the toolbar's Add menu lists: a terminal and agents have buttons of their own
    /// beside it, and a label needs a place to go.
    static var forToolbar: [BoardAddition] {
        allCases.filter { $0.isOffered && $0 != .terminal && $0 != .agent && $0 != .label }
    }

    /// What a right-click on the board offers, at the place clicked.
    static var forCanvas: [BoardAddition] { allCases.filter(\.isOffered) }
}

extension BoardController {
    /// Puts one on the board: at `point` (a place on the board) when there is one, else where
    /// there's room in view.
    func add(_ addition: BoardAddition, at point: CGPoint? = nil) {
        guard addition.isOffered else { return }
        switch addition {
        case .terminal:
            if let point {
                addTile(frame: freeSpot(size: Self.tileSize, near: nil, around: point))
            } else {
                addTile()
            }
        case .agent: startAgent(at: point)
        case .sketch: addSketch(at: point)
        case .note: addCard(.note, at: point)
        case .checklist: addCard(.checklist, at: point)
        case .kanban: addCard(.kanban, at: point)
        case .label: addLabel(at: point ?? centerInView)
        case .web: addWebTile(at: point ?? centerInView)
        case .image: chooseImage(at: point)
        case .media: chooseMedia(at: point)
        case .document: showDocuments()
        case .map:
            // At the place clicked when the board has no map yet; else to the one it has.
            if let point, !model.cards.contains(where: { $0.kind == .map }) {
                let folder = mapFolder(near: nil)
                let id = addCard(.map, at: point)
                if let folder { updateCard(id) { $0.folder = folder; $0.title = BoardProjects.name(folder) } }
            } else {
                showAgentMap()
            }
        case .orchestrator: model.showOrchestratorComposer = true
        }
    }

    /// The middle of what's in view, on the board.
    var centerInView: CGPoint {
        canvas.map { CGPoint(x: $0.documentVisibleRect.midX, y: $0.documentVisibleRect.midY) } ?? .zero
    }

    /// Starts an agent in a new terminal. With one agent installed it's that one; with several
    /// you pick, since the board has no way to know which you meant.
    func startAgent(at point: CGPoint?) {
        DispatchQueue.global(qos: .userInitiated).async {
            let installed = AgentCLI.installed()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, let view = window.contentView else { return }
                if installed.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = "No agent found"
                    alert.informativeText = "Tellurion looked for Claude Code, Codex and the other agents it knows on your PATH and found none. Install one, then try again."
                    alert.beginSheetModal(for: window)
                } else if installed.count == 1 {
                    self.startAgent(installed[0], at: point)
                } else {
                    let menu = NSMenu()
                    menu.addItem(Self.menuHeader("Start which agent?"))
                    for agent in installed {
                        menu.addItem(ClosureMenuItem(agent.kind.displayName, image: nil) { [weak self] in self?.startAgent(agent, at: point) })
                    }
                    menu.popUp(positioning: nil, at: view.convert(window.mouseLocationOutsideOfEventStream, from: nil), in: view)
                }
            }
        }
    }

    private func startAgent(_ agent: AgentCLI, at point: CGPoint?) {
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = workspace.folder
        let frame = point.map { freeSpot(size: Self.tileSize, near: nil, around: $0) }
        addTile(config: config, command: agent.binary + "\n", frame: frame)
    }

    static func menuHeader(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
#endif
