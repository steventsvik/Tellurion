#if os(macOS)
import SwiftUI

/// A paused terminal's badge, in place of its agent's status.
struct PausedPill: View {
    var body: some View {
        Label("Paused", systemImage: "pause.fill")
            .font(Tellurion.font(.caption, weight: .semibold))
            .foregroundColor(Tellurion.warn)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(Tellurion.warn.opacity(0.14)))
    }
}
#endif
