#if os(macOS)
import AppKit
import SwiftUI

// MARK: - Window

/// A board window: the list of what's on the board, the board, and the panels a classic window
/// has (Visual Fix, command history, the command palette), and the board agent's bar at the
/// bottom. Boards have no code editor or Mission Control; an Agent Map tile shows where the
/// agents are working.
struct BoardWindowView: View {
    let controller: BoardController
    @ObservedObject var model: BoardModel
    @StateObject private var motion = WindowMotion()
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var visualFix = VisualFixPanel.shared
    @ObservedObject private var history = CommandBlocksPanel.shared
    @AppStorage(AgentAurora.enabledKey) private var aurora = false
    @ObservedObject private var reviewPane = ReviewPane.shared
    @ObservedObject private var pages = SidebarPages.shared
    @ObservedObject private var simulatorPane = SimulatorPane.shared
    /// Which of the two side panes was opened last on this board.
    @State private var simulatorIsNewer = false
    /// Whether the list was opened after the side panes: what gives way when both don't fit.
    @State private var listIsNewer = false
    @AppStorage(VisualFixPanel.widthKey) private var fixWidth: Double = VisualFixPanel.defaultWidth
    @AppStorage(ReviewPane.widthKey) private var reviewWidth: Double = ReviewPane.defaultWidth
    @AppStorage(SimulatorPane.widthKey) private var simulatorWidth: Double = SimulatorPane.defaultWidth

    /// The rail, its line, and the list.
    static let sidebarWidth: CGFloat = 252 + SidebarRail.width + 1

    var body: some View {
        GeometryReader { geometry in
            // The list and the panels are drawn over the canvas's edges rather than beside it:
            // SwiftUI content laid out before the AppKit canvas doesn't show, content after it does.
            let panels = panelWidth(in: geometry.size.width)
            ZStack(alignment: .topLeading) {
                // A pane that gave way is closed, so Tools shows it as it is and one press
                // brings it back.
                Color.clear.frame(width: 0, height: 0)
                    .onAppear { close(panels.gaveWay) }
                    .onChange(of: panels.gaveWay) { close($0) }
                    .onAppear { if panels.cramped { makeRoom() } }
                    .onChange(of: panels.cramped) { if $0 { makeRoom() } }
                ZStack(alignment: .top) {
                    if aurora { AgentAurora(controller: controller) }
                    BoardCanvasRepresentable(controller: controller)
                    BoardToolbar(controller: controller, model: model)
                        // Wider than what's left for the board, it goes under the pane instead of
                        // making everything here wider than the window.
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                        // Under a page its buttons and their shortcuts (the zoom keys) rest.
                        .disabled(pages.isShown(over: controller.window))
                    VStack {
                        StudioDrawingPill(diagrams: controller.diagrams)
                        Spacer()
                    }
                    .padding(.top, 52)
                    if let wiring = model.wiring {
                        VStack {
                            OrchestratorWiringBanner(controller: controller, id: wiring)
                            Spacer()
                        }
                        .padding(.top, 52)
                    }
                    // Out of the way while drawing or placing things.
                    if model.surfaces.isEmpty && model.tool == .select && model.cards.isEmpty && model.sketches.isEmpty
                        && model.labels.isEmpty && model.ink.isEmpty {
                        BoardEmptyState(controller: controller)
                    }
                    // "Your app is live" when a localhost session starts listening.
                    if settings.isOn(.localhost) {
                        LocalhostToastLayer(controller: controller).padding(.top, 34)
                    }
                    BoardCornerOverlay(controller: controller)
                    VStack {
                        Spacer()
                        HStack {
                            BoardGitChip(controller: controller)
                            Spacer()
                        }
                        .padding(.leading, 14).padding(.bottom, 14)
                    }
                    HStack(alignment: .center) {
                        BoardToolPalette(controller: controller, model: model)
                        Spacer()
                        BoardSidePalette(controller: controller, model: model)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        BoardAssistantBar(controller: controller, assistant: controller.assistant, model: model)
                    }
                }
                .padding(.leading, model.showSidebar ? Self.sidebarWidth + 1 : 0)
                .padding(.trailing, panels.total)
                // As wide as the window whatever is on it, so the panes and pages end at its edge.
                .frame(width: geometry.size.width, alignment: .topLeading)
                if model.showSidebar {
                    HStack(spacing: 0) {
                        BoardSidebar(controller: controller, model: model)
                            .frame(width: Self.sidebarWidth)
                        Rectangle().fill(Tellurion.line).frame(width: 1)
                    }
                    .frame(maxHeight: .infinity)
                }
                if panels.total > 0 {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        if panels.history { CommandBlocksColumn(controller: controller) }
                        if panels.visualFix { VisualFixColumn(controller: controller, maxWidth: panels.maxVisualFix) }
                        // For the tile with the cursor, as in a tab.
                        if panels.review { ReviewPaneColumn(controller: controller, maxWidth: panels.maxReview) }
                        if panels.simulator { SimulatorPaneColumn(controller: controller, maxWidth: panels.maxSimulator) }
                    }
                    .padding(.top, 28)
                }
                // A page from the rail takes the board's side of the window, as it takes a terminal's.
                if let page = pages.page, pages.isShown(over: controller.window) {
                    // With the list hidden the page reaches the corner the window's buttons are in.
                    let buttons = !model.showSidebar && controller.window?.styleMask.contains(.fullScreen) != true
                    PageHost(page: page, owner: controller, barInset: buttons ? 70 : 0)
                        .padding(.leading, model.showSidebar ? Self.sidebarWidth + 1 : 0)
                        .transition(.opacity)
                }
                // ⌘P / ⌘⇧P over the whole window, for the tile with the cursor.
                BoardPaletteLayer(controller: controller, model: model)
                BoardRadialMenu(controller: controller, model: model)
                if model.showDocuments {
                    StudioDocumentsView(controller: controller, model: model, docs: controller.documents)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
                if model.showMissionMap {
                    MissionMapView(controller: controller, model: model)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
            // Never larger than the window, whatever a layer in it would like to be.
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .background(Tellurion.ink)
        .environment(\.tellurionMotion, motion.active && settings.motion == .full)
        .onAppear {
            motion.attach(controller.window)
            // What a classic window's sidebar starts: the ⌃⌘ shortcuts, setup, review and undo.
            VerticalTabsMenu.shared.installIfNeeded()
            TellurionLaunch.start()
            ReviewInbox.start()
            TurnCheckpoints.start()
            ProjectChecks.start()
            ArtexFixModel.start()
        }
        .onReceive(reviewPane.$visibleTabs.map { [id = ObjectIdentifier(controller)] in $0.contains(id) }.removeDuplicates().dropFirst()) { shown in
            if shown { simulatorIsNewer = false; listIsNewer = false }
        }
        .onReceive(simulatorPane.$visibleTabs.map { [id = ObjectIdentifier(controller)] in $0.contains(id) }.removeDuplicates().dropFirst()) { shown in
            if shown { simulatorIsNewer = true; listIsNewer = false }
        }
        .onReceive(history.$visibleTabs.map { [id = ObjectIdentifier(controller)] in $0.contains(id) }.removeDuplicates().dropFirst()) { shown in
            if shown { listIsNewer = false }
        }
        .onReceive(visualFix.$visibleTabs.map { [id = ObjectIdentifier(controller)] in $0.contains(id) }.removeDuplicates().dropFirst()) { shown in
            if shown { listIsNewer = false }
        }
        .onReceive(model.$showSidebar.removeDuplicates().dropFirst()) { shown in
            if shown { listIsNewer = true }
        }
        // The keyboard moved to a tile (picked in the list, or a new terminal): a page over the
        // board would hide where the typing goes, so it closes, as it does for a tab.
        .onReceive(model.$focused.dropFirst()) { focused in
            if focused?.value != nil { leavePage() }
        }
        .sheet(isPresented: $model.showComposer) {
            BoardComposer(controller: controller, isPresented: $model.showComposer)
        }
        .sheet(isPresented: $model.showAccounts) {
            BoardAccountsView(controller: controller, isPresented: $model.showAccounts)
        }
        .sheet(isPresented: $model.showOrchestratorComposer) {
            BoardOrchestratorComposer(controller: controller, isPresented: $model.showOrchestratorComposer)
        }
    }

    private func leavePage() {
        if pages.isShown(over: controller.window) { pages.close() }
    }

    /// The list and the side panes leave the board too little: the list closes, as it would
    /// to make room by hand. Opened after them, it stays, and they close. Either comes back
    /// with its own button.
    private func makeRoom() {
        guard listIsNewer else { return model.showSidebar = false }
        close(.review)
        close(.simulator)
        if history.isVisible(controller) { history.toggle(controller) }
        if visualFix.isVisible(controller) { visualFix.hide(controller) }
    }

    private enum GaveWay { case none, review, simulator }

    private func close(_ pane: GaveWay) {
        switch pane {
        case .none: break
        case .review: if reviewPane.isVisible(controller) { reviewPane.toggle(controller) }
        case .simulator: if simulatorPane.isVisible(controller) { simulatorPane.toggle(controller) }
        }
    }

    /// Which side panels are open on this board, and how wide they can be.
    private struct Panels {
        var visualFix: Bool
        var history: Bool
        var review: Bool
        var simulator: Bool
        /// The pane there was no room for beside the other.
        var gaveWay: GaveWay = .none
        /// The list is open and, with the panes, leaves the board under `leastBoard`.
        var cramped = false
        var total: CGFloat
        var maxVisualFix: CGFloat
        var maxReview: CGFloat
        var maxSimulator: CGFloat
    }

    /// The board keeps the width its toolbar needs (`paneRoom`).
    private func panelWidth(in total: CGFloat) -> Panels {
        let showFix = visualFix.isVisible(controller)
        let showHistory = history.isVisible(controller)
        var showReview = settings.isOn(.review) && reviewPane.isVisible(controller)
        var showSimulator = settings.isOn(.simulator) && simulatorPane.isVisible(controller)
        // What is left for the columns once the list, the board's own points and the history
        // column are taken. Each column gets what it asks for while there's room, then less,
        // down to a width it can still be read at; each adds its 5-point resize handle.
        var room = Self.paneRoom(window: total, list: model.showSidebar, history: showHistory)
        let maxFix = room
        // Both panes need more than is left: the one opened last stays and the other closes.
        // One pane always shows, at its least width if need be.
        var gaveWay = GaveWay.none
        if showReview, showSimulator, room < (Self.leastPane + 5) * 2 {
            gaveWay = simulatorIsNewer ? .review : .simulator
            if simulatorIsNewer { showReview = false } else { showSimulator = false }
        }
        var used: CGFloat = showHistory ? 400 : 0
        func take(_ wanted: Double, least: CGFloat) -> CGFloat {
            let width = max(least, min(CGFloat(wanted), room - 5))
            room = max(0, room - width - 5)
            used += width + 5
            return width
        }
        if showFix { _ = take(fixWidth, least: 0) }
        let review = showReview ? take(reviewWidth, least: Self.leastPane) : 0
        let simulator = showSimulator ? take(simulatorWidth, least: Self.leastPane) : 0
        let cramped = Self.cramped(window: total, list: model.showSidebar, panes: used)
        return Panels(visualFix: showFix, history: showHistory, review: showReview, simulator: showSimulator, gaveWay: gaveWay, cramped: cramped,
                      total: used, maxVisualFix: maxFix, maxReview: review, maxSimulator: simulator)
    }

    /// The least of the board that the list and the side panes leave showing between them: what
    /// its toolbar needs, a little over 400 points.
    static let leastBoard: CGFloat = 420
    /// The same with the list closed: the toolbar then also starts with the window's buttons and
    /// the one that shows the list.
    static let leastBoardAlone: CGFloat = 560

    /// What a `window` that wide has left for the review, simulator and Visual Fix columns.
    static func paneRoom(window: CGFloat, list: Bool, history: Bool) -> CGFloat {
        max(0, window - (list ? sidebarWidth + 1 + leastBoard : leastBoardAlone) - (history ? 400 : 0))
    }

    /// Whether the list and `panes` points of side panes leave a `window` that wide less
    /// board than that. The panes are sized to leave exactly that much, so a rounding error isn't less.
    static func cramped(window: CGFloat, list: Bool, panes: CGFloat) -> Bool {
        list && panes > 0 && window - (sidebarWidth + 1) - panes < leastBoard - 0.5
    }

    /// The narrowest a review or simulator column is drawn: the Review pane's own buttons just fit.
    static let leastPane: CGFloat = 255
}

/// The command palette over the board, for the tile with the cursor.
private struct BoardPaletteLayer: View {
    @ObservedObject var controller: BoardController
    @ObservedObject var model: BoardModel

    var body: some View {
        if let surface = controller.focusedSurface ?? model.focused?.value {
            TerminalCommandPaletteView(
                surfaceView: surface,
                isPresented: $controller.commandPaletteIsShowing,
                ghosttyConfig: controller.ghostty.config,
                updateViewModel: (NSApp.delegate as? AppDelegate)?.updateViewModel) { action in
                controller.performAction(action, on: surface)
            }
        }
    }
}

/// Bottom right: phone access, and update information, as in a classic window.
private struct BoardCornerOverlay: View {
    @ObservedObject var controller: BoardController
    @ObservedObject private var settings = TellurionSettings.shared

    var body: some View {
        let phone = settings.isOn(.phone)
        let update = controller.updateOverlayIsVisible
        if phone || update {
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    Spacer()
                    if phone { PhoneCornerBadge() }
                    if update, let appDelegate = NSApp.delegate as? AppDelegate {
                        UpdatePill(model: appDelegate.updateViewModel)
                    }
                }
                .padding(.bottom, 9)
                .padding(.trailing, 9)
            }
        }
    }
}

// MARK: - Toolbar

private struct BoardToolbar: View {
    let controller: BoardController
    /// Not observed: the model publishes on every agent event, pan and tile move, and the
    /// toolbar would be laid out again for each. It follows the few things it shows.
    let model: BoardModel
    @State private var showSidebar = true
    @State private var hasTiles = false
    @State private var anyPaused = false
    @State private var showGroup = false
    @State private var zoom = 100

    var body: some View {
        HStack(spacing: 6) {
            if !showSidebar {
                // Room for the window's buttons.
                Spacer().frame(width: 70)
                button("sidebar.left", "Show the list") { model.showSidebar = true }
            }
            // Home, the project and its boards, live agents and usage: all of it with room,
            // less of it without, and never nothing.
            BoardTopBar(controller: controller, model: model)
                .padding(.leading, 12)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                // One button for each thing you add: a terminal, agents, anything else.
                button("plus", "New terminal (⌘T)") { controller.addTile() }
                Menu {
                    Button { model.showComposer = true } label: { Label("Launch Agents…", systemImage: "sparkles") }
                    Button {
                        model.groupComposerPreset = nil
                        model.showGroupComposer = true
                    } label: { Label("New Group… (G)", systemImage: "square.grid.2x2") }
                    Button { controller.showPresetsMenu() } label: { Label("Presets…", systemImage: "square.stack") }
                    if TellurionSettings.isOn(.orchestrator) {
                        Divider()
                        Button { model.showOrchestratorComposer = true } label: {
                            Label("Orchestrator…", systemImage: BoardCard.Kind.orchestrator.symbol)
                        }
                    }
                    if hasTiles {
                        Divider()
                        if !anyPaused {
                            Button { controller.setPaused(true) } label: { Label("Pause All", systemImage: "pause") }
                        } else {
                            Button { controller.setPaused(false) } label: { Label("Resume All", systemImage: "play") }
                        }
                    }
                } label: {
                    menuLabel("sparkles")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(width: 26, height: 22)
                .help("Agents: launch several, start a group or a preset, add an orchestrator")
                .accessibilityLabel("Agents")
                .popover(isPresented: Binding(get: { showGroup }, set: { model.showGroupComposer = $0 }), arrowEdge: .bottom) {
                    BoardGroupComposer(controller: controller, preset: model.groupComposerPreset) {
                        model.showGroupComposer = false
                    }
                }
                Menu {
                    ForEach(BoardAddition.forToolbar) { addition in
                        if addition.startsGroup && addition != BoardAddition.forToolbar.first { Divider() }
                        Button { controller.add(addition) } label: { Label(addition.title, systemImage: addition.symbol) }
                    }
                } label: {
                    menuLabel("rectangle.stack.badge.plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(width: 26, height: 22)
                .help("Add a sketch, note, checklist, web page, picture, document or Agent Map")
                .accessibilityLabel("Add to the board")
                Menu {
                    let none = !hasTiles
                    if none { Text(BoardLayout.nothingToArrange) }
                    ForEach(BoardLayout.allCases) { layout in
                        Button { controller.autoLayout(layout) } label: {
                            Label("\(layout.title)  \(layout.keys)" + (model.keptLayout == layout ? "  ✓" : ""), systemImage: layout.symbol)
                        }
                        .help(layout.detail)
                        .disabled(none)
                    }
                    Divider()
                    Toggle(isOn: Binding(get: { model.keptLayout != nil }, set: { _ in controller.toggleKeptLayout() })) {
                        Label(BoardLayout.keepTitle, systemImage: "pin")
                    }
                    .help(BoardLayout.keepDetail)
                    .disabled(none && model.keptLayout == nil)
                    Divider()
                    Button { controller.arrangeByProject() } label: { Label("Arrange by Project", systemImage: "rectangle.3.group") }
                        .disabled(none)
                } label: {
                    menuLabel(model.keptLayout?.symbol ?? "square.grid.2x2", on: model.keptLayout != nil)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(width: 26, height: 22)
                .help(model.keptLayout.map { "Auto Layout: this board keeps its terminals in \($0.title). Pick another, or turn Keep Arranged off" }
                      ?? "Auto Layout: arrange the terminals in a grid, columns, rows or around a main one (⌥⌘1 to ⌥⌘6)")
                .accessibilityLabel("Auto Layout")
                divider
                button("minus.magnifyingglass", "Zoom out (⌥⌘-)") { controller.zoom(by: 1 / 1.4) }
                    .keyboardShortcut("-", modifiers: [.command, .option])
                Button { controller.zoomToActualSize() } label: {
                    Text("\(zoom)%")
                        .font(Tellurion.font(.caption, weight: .semibold)).monospacedDigit()
                        .foregroundColor(Tellurion.muted).frame(width: 42)
                }
                .buttonStyle(.plain)
                .help("Actual size (⌥⌘0)")
                .keyboardShortcut("0", modifiers: [.command, .option])
                button("plus.magnifyingglass", "Zoom in (⌥⌘=)") { controller.zoom(by: 1.4) }
                    .keyboardShortcut("=", modifiers: [.command, .option])
                button(BoardLayout.showEverythingSymbol, "Show everything: zoom out to the whole board (⌥⌘9)") { controller.fitAll() }
                    .keyboardShortcut("9", modifiers: [.command, .option])
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel.opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line))
            .padding(.trailing, 10)
        }
        .onReceive(model.$showSidebar.removeDuplicates()) { showSidebar = $0 }
        .onReceive(model.$surfaces.map { !$0.isEmpty }.removeDuplicates()) { hasTiles = $0 }
        .onReceive(model.$paused.map { !$0.isEmpty }.removeDuplicates()) { anyPaused = $0 }
        .onReceive(model.$showGroupComposer.removeDuplicates()) { showGroup = $0 }
        .onReceive(model.$zoom.map { Int(($0 * 100).rounded()) }.removeDuplicates()) { zoom = $0 }
    }

    private var divider: some View {
        Rectangle().fill(Tellurion.line).frame(width: 1, height: 16).padding(.horizontal, 3)
    }

    private func menuLabel(_ symbol: String, on: Bool = false) -> some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundColor(on ? .accentColor : Tellurion.text.opacity(0.85))
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundColor(Tellurion.text.opacity(0.85))
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct BoardEmptyState: View {
    let controller: BoardController

    var body: some View {
        VStack(spacing: 12) {
            Text("An empty board").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            Text("Add terminals and agents as tiles. Drag a tile by its title bar (it snaps beside others; hold ⌘ not to), resize it from its corner, pinch to zoom, and drag empty space to move around. Tiles in the same project share a color.")
                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 8) {
                Button("New terminal") { controller.addTile() }
                    .buttonStyle(TellurionButtonStyle())
                Button("New orchestrator…") { controller.model.showOrchestratorComposer = true }
                    .buttonStyle(TellurionButtonStyle())
                Button("Launch agents…") { controller.model.showComposer = true }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
            }
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - The list

/// Beside the board: what's on it, those that need you first. Click one to go to it.
private struct BoardSidebar: View {
    let controller: BoardController
    @ObservedObject var model: BoardModel
    @State private var name = ""
    @State private var condensed = false
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var localhost = LocalhostSessions.shared

    private struct Row: Identifiable {
        let surface: Ghostty.SurfaceView
        let info: VerticalTabAgentInfo?
        /// In a group or wired to an orchestrator: listed under it, with a line in its color.
        var wireColor: Color?
        /// The first of a group's or an orchestrator's: its name above the row.
        var heading: String?
        var headingSymbol = BoardCard.Kind.orchestrator.symbol
        var id: UUID { surface.id }
    }

    var body: some View {
        let rows = self.rows
        HStack(spacing: 0) {
            // The same rail as a window of tabs: the big tools as pages, History, Tools, Settings.
            SidebarRail(owner: controller, condensed: $condensed)
            Rectangle().fill(Tellurion.line).frame(width: 1)
            list(rows)
        }
        .background(Tellurion.panel)
        .onAppear { name = model.name }
    }

    /// Picking something in the list goes to it on the board: a page over the board closes.
    private func leavePage() {
        if SidebarPages.shared.isShown(over: controller.window) { SidebarPages.shared.close() }
    }

    private func list(_ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                Button { model.showSidebar = false } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 12)).foregroundColor(Tellurion.muted)
                }
                .buttonStyle(.plain).help("Hide the list").accessibilityLabel("Hide the list")
            }
            .frame(height: 28)
            .padding(.horizontal, 12).padding(.top, 6)

            TextField("Board name", text: $name, onCommit: { controller.rename(name) })
                .textFieldStyle(.plain)
                .font(Tellurion.font(.heading, weight: .semibold))
                .foregroundColor(Tellurion.text)
                .padding(.horizontal, 14)
            summary(rows).padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 10)

            // The classic sidebar's tools: as many icons as fit, and all of them under Tools.
            ViewThatFits(in: .horizontal) {
                toolRow(all: true)
                toolRow(all: false)
            }
            .padding(.horizontal, 12).padding(.bottom, 10)

            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let updates = (NSApp.delegate as? AppDelegate)?.updateViewModel {
                UpdateCard(model: updates)
            }
            ScrollView {
                // Agents waiting on you, on this board or anywhere else.
                NeedsYouSection(owner: controller)
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.cards) { card in
                        BoardSketchRow(title: card.title,
                                       count: card.kind == .orchestrator ? controller.orchestrator(card.id).map { controller.wiredAgents($0).count } ?? 0
                                           : card.items.count,
                                       focused: false, symbol: card.kind.symbol,
                                       empty: card.kind == .orchestrator ? "Nothing wired"
                                           : card.kind == .checklist || card.kind == .kanban ? "Empty" : card.kind.title)
                            .onTapGesture {
                                leavePage()
                                controller.raise(id: card.id)
                                controller.zoom(toNode: card.id)
                                controller.cardView(card.id)?.beginTyping()
                            }
                            .contextMenu {
                                Button("Rename…") { controller.promptCardTitle(card.id) }
                                Divider()
                                Button("Close \(card.kind.title)") { controller.removeCard(card.id) }
                            }
                    }
                    ForEach(model.sketches) { sketch in
                        BoardSketchRow(title: sketch.title, count: sketch.elements.count,
                                       focused: model.focusedSketch == sketch.id)
                            .onTapGesture {
                                leavePage()
                                controller.focusSketch(sketch.id)
                            }
                            .contextMenu {
                                Button("Send to Agent…") { controller.sendSketch(sketch.id) }
                                Button("Copy as Picture") { controller.copySketch(sketch.id) }
                                Button("Rename…") { controller.promptSketchTitle(sketch.id) }
                                Divider()
                                Button("Close Sketch") { controller.removeSketch(sketch.id) }
                            }
                    }
                    ForEach(rows) { row in
                        if let heading = row.heading {
                            HStack(spacing: 6) {
                                Image(systemName: row.headingSymbol).font(.system(size: 9.5, weight: .semibold))
                                Text(heading.uppercased()).font(Tellurion.font(.micro, weight: .bold)).tracking(0.6).lineLimit(1)
                            }
                            .foregroundColor(row.wireColor ?? Tellurion.muted)
                            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 2)
                        }
                        BoardSidebarRow(board: controller, surface: row.surface, info: row.info, name: model.titles[row.surface.id],
                                        color: model.color(of: row.surface.id).map(BoardProjects.color))
                            .padding(.leading, row.wireColor == nil ? 0 : 16)
                            .overlay(alignment: .leading) {
                                if let wire = row.wireColor {
                                    Rectangle().fill(wire.opacity(0.7)).frame(width: 2).padding(.leading, 6)
                                }
                            }
                            .onTapGesture {
                                leavePage()
                                controller.focusTile(row.surface)
                            }
                            .contextMenu { BoardTileContextMenu(surface: row.surface, board: controller) }
                    }
                }
                .padding(8)
                if model.cards.isEmpty && model.sketches.isEmpty && rows.isEmpty {
                    Text("Nothing on this board yet. Terminals, notes and sketches are listed here as you add them.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14).padding(.bottom, 10)
                }
                // Under the tiles, in the same scroll: a long list of ports can't push the
                // window's content taller than the window.
                sections
            }
        }
        .onChange(of: model.name) { name = $0 }
    }

    private func toolRow(all: Bool) -> some View {
        HStack(spacing: 4) {
            NewSessionMenu(owner: controller, compact: true)
            Spacer(minLength: 0)
            if all, settings.isOn(.localhost) { LocalhostHeaderButton() }
            if all, settings.isOn(.review) { ReviewHeaderButton() }
            ToolsButton(owner: controller, condensed: $condensed)
        }
    }

    /// What the classic sidebar shows below its tabs, each only when it has something.
    @ViewBuilder
    private var sections: some View {
        let palette = VerticalTabsPalette(config: controller.ghostty.config)
        if settings.isOn(.ports) { PortsSidebarSection(owner: controller) }
        if settings.isOn(.localModels) { LocalModelsSidebarSection(owner: controller) }
        // This board's localhost servers.
        let servers = localhost.sessions.filter { session in
            localhost.surface(for: session).map { controller.surfaceTree.contains($0) } ?? false
        }
        if settings.isOn(.localhost), !servers.isEmpty {
            Rectangle().fill(Tellurion.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TellurionSectionLabel("Localhost")
                    Spacer()
                    Button("Manage") { LocalhostManager.show() }
                        .buttonStyle(.plain).font(Tellurion.font(.caption)).foregroundColor(.accentColor)
                        .help("Localhost manager (⌃⌘L)")
                }
                .padding(.horizontal, 6)
                ForEach(servers) { session in
                    LocalhostTabCard(session: session, controller: controller, owner: controller,
                                     isSelected: localhost.surface(for: session) === model.focused?.value)
                        .onTapGesture { localhost.focus(session) }
                }
            }
            .padding(8)
        }
        SetupSidebarChip().padding(.horizontal, 8).padding(.bottom, 6)
        if settings.isOn(.background) { HousekeepingChip().padding(.horizontal, 8).padding(.bottom, 6) }
        if settings.isOn(.usage) {
            Rectangle().fill(Tellurion.line).frame(height: 1)
            UsagePanel(palette: palette)
        }
    }

    private var rows: [Row] {
        _ = model.agentTick
        // Those that need you first; within that, a project's tiles together.
        let index = Dictionary(model.surfaces.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func key(_ row: Row) -> (Int, Int, Int) {
            (rank(row.info), model.color(of: row.id) ?? .max, index[row.id] ?? 0)
        }
        let sorted = model.surfaces.map { Row(surface: $0, info: VerticalTabsAgents.shared.info(for: $0)) }
            .sorted { key($0) < key($1) }
        guard !model.teams.isEmpty || !model.groups.isEmpty else { return sorted }
        // Each group's tiles under its name, then each orchestrator's agents under its name,
        // after the rest (a tile once, under the first).
        let byID = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var placed = Set<UUID>()
        var wired: [Row] = []
        for group in model.groups {
            let tiles = group.tiles.filter { byID[$0] != nil && placed.insert($0).inserted }
            for (index, id) in tiles.enumerated() {
                guard var row = byID[id] else { continue }
                row.wireColor = Color(nsColor: group.nsColor)
                row.heading = index == 0 ? group.name : nil
                row.headingSymbol = "square.grid.2x2.fill"
                wired.append(row)
            }
        }
        for team in model.teams {
            let agents = controller.wiredAgents(team).filter { placed.insert($0.surface.id).inserted }
            for (index, agent) in agents.enumerated() {
                guard var row = byID[agent.surface.id] else { continue }
                row.wireColor = BoardProjects.color(team.color)
                row.heading = index == 0 ? controller.orchestratorName(team.id) : nil
                wired.append(row)
            }
        }
        return sorted.filter { !placed.contains($0.id) } + wired
    }

    private func rank(_ info: VerticalTabAgentInfo?) -> Int {
        switch info?.activity {
        case .needsPermission, .needsInput: return 0
        case .working: return 1
        case .failed: return 2
        case .done: return 3
        case .ready: return 4
        case .none: return 5
        }
    }

    private func summary(_ rows: [Row]) -> some View {
        let waiting = rows.filter { $0.info.map { AgentAlerts.isWaiting($0.activity) } ?? false }.count
        let working = rows.filter { $0.info?.activity == .working }.count
        let parts = [waiting > 0 ? "\(waiting) need you" : nil, working > 0 ? "\(working) working" : nil,
                     "\(rows.count) \(rows.count == 1 ? "terminal" : "terminals")"].compactMap { $0 }
        return Text(parts.joined(separator: " · ")).font(Tellurion.font(.caption)).foregroundColor(waiting > 0 ? Tellurion.warn : Tellurion.muted)
    }

    // MARK: Boards
}

/// A sketch in the list beside the board.
private struct BoardSketchRow: View {
    let title: String
    let count: Int
    let focused: Bool
    var symbol = "scribble.variable"
    var empty = "Empty"
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .foregroundColor(Tellurion.muted).frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                Text(count == 0 ? empty : count == 1 ? "1 item" : "\(count) items")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
            .fill(hovering || focused ? Tellurion.raised : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

private struct BoardSidebarRow: View {
    let board: BoardController
    @ObservedObject var surface: Ghostty.SurfaceView
    let info: VerticalTabAgentInfo?
    /// The name given to the tile, if any.
    let name: String?
    /// Its project's color.
    let color: Color?
    @State private var hovering = false
    @State private var showGit = false
    @State private var trackedPwd: String?
    @ObservedObject private var inbox = ReviewInbox.shared
    @ObservedObject private var git = VerticalTabsGit.shared
    @ObservedObject private var settings = TellurionSettings.shared

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Group {
                if let info {
                    VerticalTabAgentLogo(kind: info.kind, tint: Tellurion.text)
                } else {
                    Image(systemName: "terminal").font(.system(size: 11)).foregroundColor(Tellurion.muted)
                }
            }
            .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(BoardTileTitle.title(surface, info, name: name))
                    .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                if let task = info?.detail ?? info?.task, !task.isEmpty {
                    Text(task).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(2)
                } else if let pwd = surface.pwd, (pwd as NSString).abbreviatingWithTildeInPath != surface.title {
                    Text((pwd as NSString).abbreviatingWithTildeInPath).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if let info { AgentStatusPill(activity: info.activity) }
                    Spacer(minLength: 0)
                    if inbox.item(for: surface)?.stage == .ready { ReviewPaneChip(surface: surface) }
                }
                // Answer a permission prompt without going to the tile.
                if info?.activity == .needsPermission, let prompt = AgentPermissions.prompt(on: surface) {
                    AgentPermissionButtons(surface: surface, prompt: prompt, compact: true).padding(.top, 3)
                }
                // A review loop it's in, and messages waiting to be typed into it.
                AgentMessagesLine(surface: surface, compact: true)
                AgentConflictLine(surface: surface, compact: true)
                branch
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .padding(.leading, color == nil ? 0 : 3)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(hovering ? Tellurion.raised : .clear))
        .overlay(alignment: .leading) {
            if let color { RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3).padding(.vertical, 7) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onAppear { track(surface.pwd) }
        .onChange(of: surface.pwd) { track($0) }
        .onDisappear { git.untrack(trackedPwd); trackedPwd = nil }
    }

    /// The tile's branch; clicking it opens the Git panel, as on a classic tab.
    @ViewBuilder
    private var branch: some View {
        if let pwd = surface.pwd, let info = git.info(for: pwd) {
            let label = HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 9, weight: .semibold))
                Text(info.branch).lineLimit(1).truncationMode(.middle)
                AheadBehindLabel(info: info)
            }
            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            if settings.isOn(.git), let root = git.root(for: pwd) {
                Button { showGit = true } label: { label.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help("Branches, stashes, commits and pull request")
                    .popover(isPresented: $showGit, arrowEdge: .trailing) {
                        GitPanelView(controller: board, pwd: pwd, root: root) { showGit = false }
                    }
            } else {
                label
            }
        }
    }

    private func track(_ pwd: String?) {
        guard pwd != trackedPwd else { return }
        git.untrack(trackedPwd)
        git.track(pwd)
        trackedPwd = pwd
    }
}

// MARK: - Composer

/// Starts several agents (up to 12) in one folder at once, each in its own tile, with an
/// optional first task.
private struct BoardComposer: View {
    let controller: BoardController
    @Binding var isPresented: Bool
    @State private var folder: String = ""
    @State private var task = ""
    @State private var installed: [AgentCLI]?
    @State private var counts: [String: Int] = [:]
    @State private var shells = 0

    private static let limit = 12
    private var total: Int { counts.values.reduce(0, +) + shells }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Launch agents").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)

            VStack(alignment: .leading, spacing: 6) {
                TellurionSectionLabel("Folder")
                HStack {
                    Text(folder.isEmpty ? "Home" : (folder as NSString).abbreviatingWithTildeInPath)
                        .font(Tellurion.mono(.label)).foregroundColor(Tellurion.text).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…", action: chooseFolder)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                TellurionSectionLabel("Agents")
                if let installed {
                    if installed.isEmpty {
                        Text("No agent CLIs found on your PATH. Install Claude Code, Codex, Gemini or another, then try again.")
                            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    }
                    ForEach(installed) { agent in
                        countRow(agent.kind.displayName, kind: agent.kind, value: binding(agent.binary))
                    }
                    countRow("Shell", kind: nil, value: $shells)
                } else {
                    Text("Looking for agents…").font(Tellurion.font(.label)).foregroundColor(Tellurion.dim)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                TellurionSectionLabel("First task (optional)")
                TextEditor(text: $task)
                    .font(Tellurion.font(.label))
                    .frame(height: 70)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control).fill(Tellurion.raised))
                Text("Sent as the first message to Claude Code, Codex, Gemini and Qwen Code. Other agents start without it.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            }

            HStack {
                Text("\(total) of \(Self.limit)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button(total <= 1 ? "Launch" : "Launch \(total)") { launch() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(total == 0)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(Tellurion.panel)
        .onAppear {
            folder = controller.workspace.folder ?? controller.focusedSurface?.pwd ?? ""
            DispatchQueue.global(qos: .userInitiated).async {
                let found = AgentCLI.installed()
                DispatchQueue.main.async {
                    installed = found
                    if total == 0, let first = found.first { counts[first.binary] = 1 }
                }
            }
        }
    }

    private func binding(_ binary: String) -> Binding<Int> {
        Binding(get: { counts[binary] ?? 0 }, set: { counts[binary] = $0 })
    }

    private func countRow(_ title: String, kind: VerticalTabAgentKind?, value: Binding<Int>) -> some View {
        HStack(spacing: 10) {
            Group {
                if let kind {
                    VerticalTabAgentLogo(kind: kind, tint: Tellurion.text)
                } else {
                    Image(systemName: "terminal").font(.system(size: 11)).foregroundColor(Tellurion.muted)
                }
            }
            .frame(width: 16, height: 16)
            Text(title).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
            Spacer()
            Text("\(value.wrappedValue)").font(Tellurion.font(.label, weight: .semibold)).monospacedDigit()
                .foregroundColor(value.wrappedValue > 0 ? Tellurion.gold : Tellurion.dim).frame(width: 22)
            Stepper("", value: value, in: 0...max(value.wrappedValue, value.wrappedValue + Self.limit - total))
                .labelsHidden()
                .accessibilityLabel(title)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if !folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: folder) }
        if panel.runModal() == .OK, let url = panel.url {
            folder = url.path
            AgentTrust.chose(url.path)
        }
    }

    private func launch() {
        let prompt = task.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [(agent: AgentCLI?, command: String)] = []
        for agent in installed ?? [] {
            for _ in 0..<(counts[agent.binary] ?? 0) {
                lines.append((agent, agent.command(prompt: prompt.isEmpty ? nil : prompt)))
            }
        }
        for _ in 0..<shells { lines.append((nil, "")) }
        isPresented = false
        controller.launch(Array(lines.prefix(Self.limit)), folder: folder.isEmpty ? nil : folder)
    }
}
#endif
