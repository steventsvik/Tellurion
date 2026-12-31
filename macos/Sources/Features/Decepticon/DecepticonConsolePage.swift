#if os(macOS)
import AppKit
import SwiftUI

extension DecepticonWorkspaceView {
    // MARK: Console

    var console: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "apple.terminal")
                    .foregroundColor(Tellurion.gold)
                Text("Decepticon's CLI")
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                Text("This is your own terminal. What you type here is yours: Tellurion's form, limits and questions don't apply to it.")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Tellurion.panel)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let surface = model.console {
                DecepticonTerminal(surface: surface).id(ObjectIdentifier(surface))
            } else {
                VStack(spacing: 10) {
                    Text("No console open.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    Button("Open Console") { model.openConsole() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct DecepticonTerminal: NSViewRepresentable {
    let surface: Ghostty.SurfaceView

    func makeNSView(context: Context) -> SurfaceScrollView {
        let view = SurfaceScrollView(contentSize: .zero, surfaceView: surface)
        DispatchQueue.main.async { Ghostty.moveFocus(to: surface) }
        return view
    }

    func updateNSView(_ view: SurfaceScrollView, context: Context) {
        view.needsLayout = true
    }
}
#endif
