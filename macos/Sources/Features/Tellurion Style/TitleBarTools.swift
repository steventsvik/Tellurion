#if os(macOS)
import SwiftUI

/// The window's title bar tools: where to go (the jump box), what's waiting for review,
/// Mission Control, and every other tool by name. Static: nothing in it animates or ticks, since every tab's window has one.
struct TitleBarTools: View {
    /// `defaults write <bundle id> TellurionTitleBarTools -bool NO` takes them out.
    static let enabledKey = "TellurionTitleBarTools"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    weak var controller: BaseTerminalController?
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var inbox = ReviewInbox.shared
    @AppStorage(VerticalTabs.condensedKey) private var condensed = false

    var body: some View {
        HStack(spacing: 6) {
            Button { controller?.toggleJump(nil) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .semibold))
                    Text("Jump to a session, project or tool").font(Tellurion.font(.caption)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("⌃⌘J").font(Tellurion.mono(.micro)).opacity(0.75)
                }
                .foregroundColor(Tellurion.muted)
                .padding(.horizontal, 8)
                .frame(width: 250, height: 22)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.text.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Jump to a session, project or tool (⌃⌘J)")
            .accessibilityLabel("Jump to a session, project or tool")
            if settings.isOn(.review) {
                chip("Review", count: inbox.unseenCount, help: "Review changes (⌃⌘I)", action: ReviewInbox.toggle)
            }
            if settings.isOn(.missionControl) {
                chip("Mission Control", count: 0, help: "Every agent at once (⌃⌘M)", action: MissionControl.toggle)
            }
            // Every tool, whether or not it has a place on the rail.
            if let controller { ToolsButton(owner: controller, condensed: $condensed, titleBar: true) }
        }
        // Its own width, whatever the title bar offers: squeezed, the button read "To…".
        .fixedSize()
        .padding(.trailing, 10)
        .frame(height: 28)
    }

    private func chip(_ title: String, count: Int, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(Tellurion.font(.caption, weight: .medium)).foregroundColor(Tellurion.muted).lineLimit(1)
                if count > 0 {
                    Text("\(count)").font(Tellurion.mono(.micro)).foregroundColor(Tellurion.ink)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Tellurion.gold))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(count > 0 ? "\(title), \(count) waiting" : title)
    }
}
#endif
