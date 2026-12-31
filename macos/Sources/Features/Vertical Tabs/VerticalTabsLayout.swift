#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Places the vertical tabs sidebar, the terminal content and the side panels in the
/// order the Layout window sets (by default the sidebar on the left).
struct VerticalTabsLayout<Content: View>: View {
    let controller: TerminalController
    @ObservedObject var ghostty: Ghostty.App
    @StateObject private var model: VerticalTabsModel
    @StateObject private var overlay = VerticalTabsOverlayState()
    @ObservedObject private var editorPanel = EditorPanel.shared
    @ObservedObject private var hermes = HermesSessions.shared
    @ObservedObject private var commandBlocks = CommandBlocksPanel.shared
    @ObservedObject private var visualFix = VisualFixPanel.shared
    @ObservedObject private var reviewPane = ReviewPane.shared
    @ObservedObject private var simulatorPane = SimulatorPane.shared
    @AppStorage(SimulatorPane.widthKey) private var simulatorWidth: Double = SimulatorPane.defaultWidth
    @AppStorage(ReviewPane.widthKey) private var reviewWidth: Double = ReviewPane.defaultWidth
    /// Pauses the chrome's animations while this window (tab) isn't on screen.
    @StateObject private var motion = WindowMotion()
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var design = DesignStore.shared
    @AppStorage(EditorPanel.widthKey) private var editorWidth: Double = EditorPanel.defaultWidth
    @AppStorage(VisualFixPanel.widthKey) private var visualFixWidth: Double = VisualFixPanel.defaultWidth
    @AppStorage(AgentAurora.enabledKey) private var aurora = false
    @AppStorage(VerticalTabs.visibleKey) private var visible: Bool = true
    @AppStorage(VerticalTabs.widthKey) private var width: Double = VerticalTabs.defaultWidth
    @ObservedObject private var layout = WindowLayout.shared
    @ObservedObject private var pages = SidebarPages.shared
    /// Where the sidebar is, so the hover card opens beside it on the terminal's side.
    @State private var sidebarFrame: CGRect = .zero
    private let content: Content

    init(controller: TerminalController, ghostty: Ghostty.App, @ViewBuilder content: () -> Content) {
        self.controller = controller
        self.ghostty = ghostty
        self._model = StateObject(wrappedValue: VerticalTabsModel(owner: controller))
        self.content = content()
    }

    /// The terminal never gets narrower than this to make room for side panels.
    private var minTerminalWidth: CGFloat { 320 }

    var body: some View {
        // Side panels have set widths; when the window is narrower than they need (macOS can
        // hand a window back smaller, e.g. from Stage Manager), the editor gives way so
        // nothing is pushed past the window's edge.
        GeometryReader { geometry in
            let limits = panelLimits(in: geometry.size.width)
            layout(maxEditorWidth: limits.editor, maxVisualFixWidth: limits.visualFix)
        }
        // "Status only" in Settings stops the decorative motion everywhere.
        .environment(\.tellurionMotion, motion.active && settings.motion == .full)
        .environment(\.tellurionOnScreen, motion.active || TestHooks.drawsHidden)
        .onAppear { motion.attach(controller.window) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in motion.attach(controller.window) }
    }

    /// The most room the editor and Visual Fix can each have. When both want more than the
    /// window has, they share it in proportion.
    private func panelLimits(in total: CGFloat) -> (editor: CGFloat, visualFix: CGFloat) {
        let sidebar = visible && ghostty.readiness == .ready ? CGFloat(width) + 1 + VerticalTabs.railWidth : 0
        let history: CGFloat = commandBlocks.isVisible(controller) ? 400 : 0
        let review: CGFloat = reviewPane.isVisible(controller) ? CGFloat(reviewWidth) + 1 : 0
        let simulator: CGFloat = simulatorPane.isVisible(controller) ? CGFloat(simulatorWidth) + 1 : 0
        let available = max(0, total - sidebar - history - review - simulator - minTerminalWidth - 2)
        let editor = editorPanel.isVisible(controller) ? CGFloat(editorWidth) : 0
        let fix = visualFix.isVisible(controller) ? CGFloat(visualFixWidth) : 0
        guard editor + fix > available, editor + fix > 0 else { return (max(240, available), max(360, available)) }
        let scale = available / (editor + fix)
        return (max(240, editor * scale), max(300, fix * scale))
    }

    private func layout(maxEditorWidth: CGFloat, maxVisualFixWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(layout.order) { box in
                part(box, maxEditorWidth: maxEditorWidth, maxVisualFixWidth: maxVisualFixWidth)
            }
        }
        .coordinateSpace(name: verticalTabsSpace)
        .overlay {
            if visible && ghostty.readiness == .ready {
                VerticalTabsOverlayLayer(
                    state: overlay,
                    palette: VerticalTabsPalette(config: ghostty.config),
                    sidebarFrame: sidebarFrame,
                    sidebarOnLeft: layout.isLeftOfTerminal(.tabs))
                .id(design.revision)
            }
        }
        // A page takes everything but the sidebar. Only the window on screen builds it.
        .overlay {
            if let page = pages.page, !pages.overBoard, ghostty.readiness == .ready, motion.active || TestHooks.drawsHidden {
                GeometryReader { geometry in
                    let shown = visible && sidebarFrame.width > 0
                    let left = layout.isLeftOfTerminal(.tabs)
                    PageHost(page: page, owner: controller)
                        .id(design.revision)
                        .padding(.leading, shown && left ? sidebarFrame.maxX + 1 : 0)
                        .padding(.trailing, shown && !left ? max(0, geometry.size.width - sidebarFrame.minX + 1) : 0)
                }
                .transition(.opacity)
            }
        }
        .onChange(of: visible) { _ in overlay.dismissAll() }
        .onAppear {
            VerticalTabsMenu.shared.installIfNeeded()
            TellurionLaunch.start()
            ReviewInbox.start()
            TurnCheckpoints.start()
            ProjectChecks.start()
            ArtexFixModel.start()
            ClassicOrchestrators.start()
            VerticalTabsTestSupport.openTestTabsIfRequested(from: controller)
        }
    }

    @ViewBuilder
    private func part(_ box: LayoutBox, maxEditorWidth: CGFloat, maxVisualFixWidth: CGFloat) -> some View {
        switch box {
        case .tabs:
            if visible && ghostty.readiness == .ready {
                // The handle is on the side facing the terminal.
                let left = layout.isLeftOfTerminal(.tabs)
                let handle = ColumnResizeHandle(color: Tellurion.line, width: $width,
                                                range: VerticalTabs.widthRange, onTrailingEdge: left)
                if !left { handle }
                VerticalTabsSidebar(model: model, owner: controller, config: ghostty.config)
                    .id(design.revision)
                    .frame(width: width + VerticalTabs.railWidth)
                    .environmentObject(overlay)
                    .background(
                        GeometryReader { geometry in
                            Color.clear
                                .onAppear { sidebarFrame = geometry.frame(in: .named(verticalTabsSpace)) }
                                .onChange(of: geometry.frame(in: .named(verticalTabsSpace))) { sidebarFrame = $0 }
                        })
                if left { handle }
            }
        case .terminal:
            // A Hermes tab shows Hermes's own app over its (hidden, idle) terminal.
            ZStack {
                content
                if hermes.isHermes(controller) {
                    HermesSessionView(controller: controller)
                }
                // Light behind the terminal that follows the tab's agents.
                if aurora, !hermes.isHermes(controller) {
                    AgentAurora(controller: controller)
                }
                // "Your app is live" when a localhost session starts listening.
                LocalhostToastLayer(controller: controller)
                // Branding: pixel corner brackets (a traveling light while an agent works)
                // and the sigil assembling when the tab opens.
                Group {
                    TerminalFrameOverlay(controller: controller)
                    NewTabSplash()
                }
                .id(design.revision)
            }
        case .editor:
            // Each tab has its own editor.
            if editorPanel.isVisible(controller) {
                EditorPanelColumn(controller: controller, maxWidth: maxEditorWidth)
            }
        case .visualFix:
            // Point at the running app and have the agent change it.
            if visualFix.isVisible(controller) {
                VisualFixColumn(controller: controller, maxWidth: maxVisualFixWidth)
            }
        case .history:
            if commandBlocks.isVisible(controller) {
                CommandBlocksColumn(controller: controller)
            }
        case .review:
            // What the tab's agent changed, beside it.
            if reviewPane.isVisible(controller) {
                ReviewPaneColumn(controller: controller)
            }
        case .simulator:
            // The project's iOS Simulator, beside the agent that drives it.
            if simulatorPane.isVisible(controller) {
                SimulatorPaneColumn(controller: controller)
            }
        }
    }
}
#endif
