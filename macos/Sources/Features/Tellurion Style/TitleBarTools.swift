#if os(macOS)
import SwiftUI

/// The window's title bar tools: where to go (the jump box), what's waiting for review,
/// Mission Control, and every other tool by name. Static: nothing in it animates or ticks, since every tab's window has one.
struct TitleBarTools: View {
    /// `defaults write <bundle id> TellurionTitleBarTools -bool NO` takes them out.
    static let enabledKey = "TellurionTitleBarTools"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// How much of itself the title bar shows, by the room the window has. The tools keep their
    /// own width whatever the title bar offers, so in a small window they were drawn over the
    /// title and the window's buttons: they take less room there instead.
    enum Room: Equatable {
        /// The jump field with its words and shortcut.
        case full
        /// The jump field says "Jump to…".
        case short
        /// The jump field is its magnifying glass.
        case icon
        /// The magnifying glass and Tools. Review and Mission Control stay on the rail, in the
        /// jump box and in the search of Tools.
        case least

        /// The window's buttons and a few letters of its title need about 200 points; the rest
        /// is what the tools may take.
        static func fitting(windowWidth: CGFloat) -> Room {
            switch windowWidth {
            case 780...: return .full
            case 660..<780: return .short
            case 520..<660: return .icon
            default: return .least
            }
        }

        var fieldWidth: CGFloat? {
            switch self {
            case .full: return 250
            case .short: return 120
            case .icon, .least: return nil
            }
        }
    }

    weak var controller: BaseTerminalController?
    /// For a picture or a test: the room to draw for, in place of the window's.
    var fixedRoom: Room?
    @ObservedObject private var settings = TellurionSettings.shared
    @ObservedObject private var inbox = ReviewInbox.shared
    @AppStorage(VerticalTabs.condensedKey) private var condensed = false
    @State private var windowWidth: CGFloat = 0

    /// Before the window's width is known, everything shows: that is what a new window has room for.
    private var room: Room { fixedRoom ?? (windowWidth > 0 ? Room.fitting(windowWidth: windowWidth) : .full) }

    var body: some View {
        let room = room
        HStack(spacing: 6) {
            Button { controller?.toggleJump(nil) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .semibold))
                    if room == .full {
                        Text("Jump to a session, project or tool").font(Tellurion.font(.caption)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("⌃⌘J").font(Tellurion.mono(.micro)).opacity(0.75)
                    } else if room == .short {
                        Text("Jump to…").font(Tellurion.font(.caption)).lineLimit(1)
                        Spacer(minLength: 4)
                    }
                }
                .foregroundColor(Tellurion.muted)
                .padding(.horizontal, 8)
                .frame(width: room.fieldWidth, height: 22)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.text.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Jump to a session, project or tool (⌃⌘J)")
            .accessibilityLabel("Jump to a session, project or tool")
            if room != .least, settings.isOn(.review) {
                chip("Review", count: inbox.unseenCount, help: "Review changes (⌃⌘I)", action: ReviewInbox.toggle)
            }
            if room != .least, settings.isOn(.missionControl) {
                chip("Mission Control", count: 0, help: "Every agent at once (⌃⌘M)", action: MissionControl.toggle)
            }
            // Every tool, whether or not it has a place on the rail.
            if let controller { ToolsButton(owner: controller, condensed: $condensed, titleBar: true) }
        }
        // Its own width, whatever the title bar offers: squeezed, the button read "To…".
        .fixedSize()
        .padding(.trailing, 10)
        .frame(height: 28)
        .onAppear { windowWidth = controller?.window?.frame.width ?? 0 }
        // Only when the window is resized, and only when the width crosses into another form.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
            guard let window = note.object as? NSWindow, window === controller?.window else { return }
            if Room.fitting(windowWidth: window.frame.width) != Room.fitting(windowWidth: windowWidth) || windowWidth == 0 {
                windowWidth = window.frame.width
            }
        }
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
