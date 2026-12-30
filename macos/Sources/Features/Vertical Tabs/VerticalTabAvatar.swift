#if os(macOS)
import AppKit
import Combine
import SwiftUI

// MARK: - Icon with status

/// A pane's icon: the agent's pixel sprite in a small framed tile (a chip for a model on
/// this Mac), with a status badge over the bottom-right corner.
struct VerticalTabAvatar: View {
    let agent: VerticalTabAgentKind?
    var mood: AgentMood = .idle
    let badge: VerticalTabBadge
    let palette: VerticalTabsPalette
    var size: CGFloat = 22
    /// Running on a model on this Mac: a chip instead of the agent's critter.
    var local = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if local {
                    LocalModelSprite(pixel: size >= 22 ? 2 : 1.5)
                } else {
                    MoodSprite(kind: agent, mood: mood, pixel: size >= 22 ? 2 : 1.5)
                }
            }
                .frame(width: size, height: size)
                .background(Tellurion.ink.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
            switch badge {
            case .none:
                EmptyView()
            case .working:
                PixelSpinner(color: Tellurion.gold, pixel: size >= 22 ? 3 : 2.5)
                    .padding(2)
                    .background(Circle().fill(Tellurion.ink))
                    .offset(x: 5, y: 5)
            default:
                // Waiting on you blinks fast; finished or failed stays lit.
                let urgent = badge == .permission || badge == .input || badge == .bell
                PixelDot(color: badge.color(palette), blinking: urgent, size: size >= 22 ? 7 : 5,
                         interval: urgent ? 0.3 : 0.5)
                    .padding(2)
                    .background(Tellurion.ink)
                    .offset(x: 3, y: 3)
            }
        }
        .frame(width: size, height: size)
        .help(badge.helpText)
    }
}
#endif
