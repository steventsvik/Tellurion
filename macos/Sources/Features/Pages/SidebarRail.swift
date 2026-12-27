#if os(macOS)
import SwiftUI

/// The narrow column down the sidebar's outer edge: the sessions, then each big tool as a page,
/// then History, every other tool and Settings at the foot. Still: nothing here moves or ticks.
struct SidebarRail: View {
    /// A window of tabs, or a board.
    let owner: BaseTerminalController
    @Binding var condensed: Bool
    @ObservedObject private var pages = SidebarPages.shared
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var review = ReviewInbox.shared

    static let width: CGFloat = 40

    var body: some View {
        VStack(spacing: 4) {
            // A page shows in one place: a board's own window, or the windows of tabs. The rail of
            // a window that isn't showing it marks nothing.
            let showing = pages.page != nil && (owner is BoardController ? pages.isShown(over: owner.window) : !pages.overBoard)
            // In a short window the pages scroll; the foot stays.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    RailButton(symbol: "square.stack.3d.up", help: owner is BoardController ? "Board: its terminals, notes and sketches" : "Sessions: your tabs and their terminals",
                               selected: !showing) { pages.close() }
                    ForEach(Array(SidebarPage.groups.enumerated()), id: \.offset) { _, group in
                        let shown = group.filter(SidebarPages.isOffered)
                        if !shown.isEmpty {
                            Rectangle().fill(Tellurion.lineStrong).frame(width: 16, height: 1).padding(.vertical, 4)
                            ForEach(shown) { page in
                                RailButton(symbol: page.symbol, help: "\(page.title): \(page.detail)",
                                           selected: showing && pages.page == page,
                                           marked: page == .inbox && settings.isOn(.review) && review.unseenCount > 0) {
                                    pages.toggle(page, over: owner.window)
                                }
                            }
                        }
                    }
                }
            }
            if SidebarPages.isOffered(.history) {
                RailButton(symbol: SidebarPage.history.symbol, help: "\(SidebarPage.history.title): \(SidebarPage.history.detail)",
                           selected: showing && pages.page == .history) { pages.toggle(.history, over: owner.window) }
            }
            ToolsButton(owner: owner, condensed: $condensed, rail: true)
            RailButton(symbol: "gearshape", help: "Tellurion Settings", selected: false, action: TellurionSettingsWindow.show)
        }
        .padding(.vertical, 8)
        .frame(width: Self.width)
    }
}

/// One of the rail's icons: grey, lit when it's where you are.
struct RailButton: View {
    let symbol: String
    let help: String
    let selected: Bool
    /// Something is waiting there.
    var marked = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(selected || hovering ? Tellurion.text : Tellurion.muted)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                    .fill(selected ? Tellurion.text.opacity(0.1) : hovering ? Tellurion.text.opacity(0.05) : .clear))
                .overlay(alignment: .topTrailing) {
                    if marked { Circle().fill(Tellurion.gold).frame(width: 6, height: 6).offset(x: -4, y: 4) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
#endif
