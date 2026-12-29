#if os(macOS)
import SwiftUI

/// The bottom of the sidebar, as one line: the orchestrator, what's listening, the models on
/// this Mac, anything that needs a look, and how much of each subscription is used. Each opens
/// what used to be a section of its own, so the list of tasks keeps the room.
struct SidebarStatusLine: View {
    let owner: TerminalController
    let palette: VerticalTabsPalette

    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var ports = PortsMonitor.shared
    @ObservedObject private var models = LocalModelsModel.shared
    @ObservedObject private var usage = UsageMonitor.shared
    @ObservedObject private var setup = SetupChecks.shared
    @ObservedObject private var housekeeping = Housekeeping.shared
    @State private var open: Item?

    private enum Item { case orchestrator, ports, models, usage }

    /// How much a notice says beside its dot, by the room the line has.
    enum Words: CaseIterable {
        /// What each is about: "9 stale processes", "Agent setup".
        case full
        /// "9 stale processes" and "Setup": the count is the one that needs its word.
        case staleFull
        /// "9 stale".
        case short
        /// The dot alone.
        case none

        func stale(_ count: Int) -> String? {
            switch self {
            case .full, .staleFull: return count == 1 ? "1 stale process" : "\(count) stale processes"
            case .short: return "\(count) stale"
            case .none: return nil
            }
        }

        var setup: String? {
            switch self {
            case .full: return "Agent setup"
            case .staleFull, .short: return "Setup"
            case .none: return nil
            }
        }
    }

    /// What the stale notice says when pointed at: what is stale, and where to look.
    static func staleHelp(count: Int, reclaimable: String?) -> String {
        (count == 1 ? "1 process left running in the background looks stale" : "\(count) processes left running in the background look stale")
            + " (dev servers, agents and the like that nothing has used for a while)"
            + (reclaimable.map { " · \($0)" } ?? "")
            + ". Open Background (⌃⌘K)"
    }

    var body: some View {
        // Laid over a line of fixed height, so nothing in it can make the sidebar wider than it
        // is; when the words don't fit, the notices go down to their dots.
        Color.clear
            .frame(height: 30)
            .overlay(alignment: .leading) {
                ViewThatFits(in: .horizontal) {
                    row(words: .full)
                    row(words: .staleFull)
                    row(words: .short)
                    row(words: .none)
                }
            }
            .clipped()
            .onAppear {
                ports.watch(true)
                models.watch(true)
            }
            .onDisappear {
                ports.watch(false)
                models.watch(false)
            }
    }

    private func row(words: Words) -> some View {
        let devPorts = ports.devEntries.filter { $0.sessionID == nil || !settings.isOn(.localhost) }.count
        return HStack(spacing: 2) {
            if settings.isOn(.orchestrator) {
                item(.orchestrator, symbol: "point.3.connected.trianglepath.dotted", count: nil,
                     help: "Manager: one message for this project's agents") {
                    OrchestratorSidebarSection(owner: owner, embedded: true)
                }
            }
            if settings.isOn(.ports), devPorts > 0 || ports.conflict != nil {
                item(.ports, symbol: "dot.radiowaves.left.and.right", count: devPorts, alert: ports.conflict != nil,
                     help: devPorts == 1 ? "1 dev server is listening" : "\(devPorts) dev servers are listening") {
                    PortsSidebarSection(owner: owner, embedded: true)
                }
            }
            if settings.isOn(.localModels), !models.models.isEmpty {
                item(.models, symbol: "cpu", count: models.models.count,
                     help: models.models.count == 1 ? "1 model on this Mac" : "\(models.models.count) models on this Mac") {
                    LocalModelsSidebarSection(owner: owner, embedded: true)
                }
            }
            notices(words: words)
            Spacer(minLength: 4)
            if settings.isOn(.usage), !usage.entries.isEmpty { usageButton }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
    }

    // MARK: Items

    private func item<Content: View>(_ item: Item, symbol: String, count: Int?, alert: Bool = false, help: String,
                                     @ViewBuilder content: @escaping () -> Content) -> some View {
        StatusLineButton(active: open == item, help: help) {
            open = open == item ? nil : item
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
            if let count {
                Text("\(count)").font(Tellurion.font(.caption)).monospacedDigit()
            }
            if alert { PixelDot(color: Tellurion.warn, size: 4) }
        }
        .popover(isPresented: Binding(get: { open == item }, set: { if !$0, open == item { open = nil } }),
                 arrowEdge: .top) {
            content()
                .padding(.vertical, 10)
                .frame(width: 300)
                .background(Tellurion.ink)
        }
    }

    /// Only when there's something to look at: things gone stale, or agent status not set up.
    @ViewBuilder
    private func notices(words: Words) -> some View {
        if settings.isOn(.background), housekeeping.staleCount > 0 {
            let stale = housekeeping.staleCount
            StatusLineButton(help: Self.staleHelp(count: stale, reclaimable: housekeeping.reclaimable > 0 ? Housekeeping.bytes(housekeeping.reclaimable) : nil),
                             action: HousekeepingWindow.show) {
                PixelDot(color: Tellurion.warn, size: 5)
                if let text = words.stale(stale) { Text(text).font(Tellurion.font(.caption)) }
            }
        }
        if setup.showLivePass {
            StatusLineButton(help: "Agent status works: a test event arrived", action: SetupCheckWindow.show) {
                PixelDot(color: Tellurion.live, size: 5)
                if words != .none { Text("Status works").font(Tellurion.font(.caption)) }
            }
        } else if let first = setup.problems.first {
            let count = setup.problems.count
            StatusLineButton(help: (count == 1 ? first.title : "Agent status: \(count) things to fix") + ". Open Setup Check",
                             action: SetupCheckWindow.show) {
                PixelDot(color: Tellurion.danger, size: 5)
                if let text = words.setup { Text(text).font(Tellurion.font(.caption)) }
            }
        }
    }

    /// Each subscription as its mark and the fullest of its limits.
    private var usageButton: some View {
        StatusLineButton(active: open == .usage, help: usageHelp) {
            open = open == .usage ? nil : .usage
        } label: {
            ForEach(usage.entries) { entry in
                HStack(spacing: 3) {
                    AgentSprite(kind: entry.agent, pixel: 1).frame(width: 14, height: 11)
                    let used = Self.fullest(entry)
                    Text(used.map { "\(Int($0.rounded()))%" } ?? "–")
                        .font(Tellurion.font(.caption)).monospacedDigit()
                        .foregroundColor(Self.color(used))
                }
            }
        }
        .popover(isPresented: Binding(get: { open == .usage }, set: { if !$0, open == .usage { open = nil } }),
                 arrowEdge: .top) {
            UsagePanel(palette: palette)
                .frame(width: 300)
                .background(Tellurion.ink)
        }
    }

    private var usageHelp: String {
        usage.entries.map { entry in
            entry.windows.isEmpty ? "\(entry.name): no usage yet"
                : "\(entry.name): " + entry.windows.map { "\($0.label) \(Int($0.usedPercent.rounded()))%" }.joined(separator: ", ")
        }.joined(separator: "\n")
    }

    /// The most used of a subscription's limits that hasn't reset yet.
    static func fullest(_ entry: UsageEntry, now: Date = Date()) -> Double? {
        entry.windows.map { window -> Double in
            if let resetsAt = window.resetsAt, resetsAt <= now { return 0 }
            return min(max(window.usedPercent, 0), 100)
        }.max()
    }

    private static func color(_ used: Double?) -> Color {
        guard let used else { return Tellurion.dim }
        return used >= 90 ? Tellurion.danger : used >= 70 ? Tellurion.warn : Tellurion.muted
    }
}

/// A borderless button in the status line: grey until hovered or open.
private struct StatusLineButton<Label: View>: View {
    var active = false
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4, content: label)
                .foregroundColor(active || hovering ? Tellurion.text : Tellurion.muted)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                    .fill(active || hovering ? Tellurion.text.opacity(0.07) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .fixedSize()
    }
}
#endif
