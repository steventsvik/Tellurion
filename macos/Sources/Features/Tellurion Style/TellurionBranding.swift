#if os(macOS)
import AppKit
import Combine
import SwiftUI

// Branding motion around the terminal. All of it is drawn over the terminal without
// taking clicks or keystrokes, and it's stepped like pixel art rather than smooth.

// MARK: - Terminal frame

/// Corner brackets around the terminal: they breathe cyan while an agent in the tab works
/// and pulse amber when one needs you.
struct TerminalFrameOverlay: View {
    let controller: TerminalController

    private enum Mode: Equatable { case idle, working, waiting }
    @State private var mode: Mode = .idle
    @Environment(\.tellurionMotion) private var motion

    var body: some View {
        Group {
            switch mode {
            // Core Animation layers: the pulse and the breath cost nothing per frame.
            case .idle:
                FrameLights(color: Tellurion.bronze.opacity(0.55))
            case .waiting:
                FrameLights(color: Tellurion.warn, length: 20, pulse: motion)
            case .working:
                FrameLights(color: Tellurion.core.opacity(0.8), breathe: motion)
            }
        }
        .allowsHitTesting(false)
        .onReceive(VerticalTabsTicker.shared.publisher) { update() }
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsAgents.didChange)) { _ in update() }
        .onAppear(perform: update)
    }

    private func update() {
        let infos = controller.surfaceTree.compactMap { VerticalTabsAgents.shared.info(for: $0) }
        let next: Mode = infos.contains { $0.activity == .needsPermission || $0.activity == .needsInput } ? .waiting
            : infos.contains { $0.activity == .working } ? .working : .idle
        if next != mode { mode = next }
    }
}

// MARK: - New tab splash

/// When a tab opens, the sigil assembles pixel by pixel over the terminal with the
/// wordmark, then fades. About a second and a half; it never takes input.
struct NewTabSplash: View {
    @State private var start = Date()
    @State private var visible = true
    @Environment(\.tellurionMotion) private var motion

    private static let duration: TimeInterval = 1.5
    /// The logo's pixels in a fixed shuffled order, so they appear scattered. Worked out
    /// while the splash shows, not each time the window's view is made again.
    private static func scattered() -> [(x: Int, y: Int, c: Character)] {
        var pixels: [(x: Int, y: Int, c: Character)] = []
        for (y, row) in TellurionSigil.rows.enumerated() {
            for (x, c) in row.enumerated() where c != "." { pixels.append((x, y, c)) }
        }
        var generator = SeededGenerator(seed: 0xE7)
        pixels.shuffle(using: &generator)
        return pixels
    }

    var body: some View {
        if visible {
            let order = Self.scattered()
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !motion)) { context in
                // The timeline can tick a moment before `start` is reset on appear.
                let t = max(0, context.date.timeIntervalSince(start))
                let build = min(1, t / 0.75)
                let fade = t > 1.05 ? max(0, 1 - (t - 1.05) / 0.45) : 1
                VStack(spacing: 12) {
                    HStack(alignment: .bottom, spacing: 14) {
                        Canvas { gc, _ in
                            let px: CGFloat = 3
                            let count = Int(Double(order.count) * build)
                            for pixel in order.prefix(count) {
                                gc.fill(Path(CGRect(x: CGFloat(pixel.x) * px, y: CGFloat(pixel.y) * px, width: px, height: px)),
                                        with: .color(TellurionSigil.colors[pixel.c] ?? Tellurion.bronze))
                            }
                        }
                        .frame(width: 96, height: 93)
                        .shadow(color: Tellurion.core.opacity(build >= 1 ? 0.6 : 0), radius: 10)
                        // The release, assembled the way the logo is, a beat behind it.
                        PixelNumerals(text: TellurionRelease.name, pixel: 4, built: min(1, max(0, (t - 0.25) / 0.6)))
                            .shadow(color: Tellurion.gold.opacity(t > 0.85 ? 0.55 : 0), radius: 8)
                            .padding(.bottom, 10)
                    }
                    Text(String("TELLURION".prefix(Int(9 * min(1, max(0, (t - 0.3) / 0.5))))))
                        .font(Tellurion.font(.label))
                        .kerning(4.5)
                        .foregroundColor(Tellurion.gold)
                        .frame(height: 16)
                }
                .padding(28)
                .background(Tellurion.ink.opacity(0.82))
                .overlay(Rectangle().strokeBorder(Tellurion.line, lineWidth: 1))
                .opacity(fade)
            }
            .allowsHitTesting(false)
            .onAppear {
                start = Date()
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) { visible = false }
            }
        }
    }
}

// MARK: - The release's mark

/// Which release this is, as it's shown beside the logo.
enum TellurionRelease {
    /// The app's own version, to its first two numbers ("2.2").
    static let name = name(of: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")

    /// "2.2.0" is shown as "2.2"; anything that isn't numbers and points as plain "2".
    static func name(of version: String) -> String {
        let parts = version.split(separator: ".").prefix(2)
        return parts.count == 2 && parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) ? parts.joined(separator: ".") : "2"
    }
}

/// Digits and a point as pixel art, five wide and seven tall, filled in a scattered order as
/// `built` goes from 0 to 1: the same way the splash assembles the logo.
struct PixelNumerals: View {
    let text: String
    var pixel: CGFloat = 4
    var built: Double = 1
    var color: Color = Tellurion.gold

    /// Five columns by seven rows; `#` is a lit pixel. The point is one column wide.
    static let glyphs: [Character: [String]] = [
        "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": ["####.", "....#", "....#", ".###.", "....#", "....#", "####."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": [".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", "..#..", "..#..", "..#.."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."],
        ".": [".", ".", ".", ".", ".", ".", "#"],
    ]

    /// Every lit pixel of `text`, in columns and rows, with a column between characters.
    static func pixels(of text: String) -> (lit: [(x: Int, y: Int)], columns: Int) {
        var lit: [(x: Int, y: Int)] = []
        var column = 0
        for character in text {
            guard let rows = glyphs[character] else { continue }
            if column > 0 { column += 1 }
            for (y, row) in rows.enumerated() {
                for (x, c) in row.enumerated() where c == "#" { lit.append((column + x, y)) }
            }
            column += rows.first?.count ?? 0
        }
        return (lit, column)
    }

    var body: some View {
        let drawing = Self.pixels(of: text)
        var generator = SeededGenerator(seed: 0x20)
        let order = drawing.lit.shuffled(using: &generator)
        let count = Int((Double(order.count) * min(1, max(0, built))).rounded())
        Canvas { gc, _ in
            for spot in order.prefix(count) {
                gc.fill(Path(CGRect(x: CGFloat(spot.x) * pixel, y: CGFloat(spot.y) * pixel, width: pixel, height: pixel)),
                        with: .color(color))
            }
        }
        .frame(width: CGFloat(drawing.columns) * pixel, height: 7 * pixel)
        .accessibilityLabel("Version \(text)")
    }
}

/// A small deterministic random generator (so the splash always assembles the same way).
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

// MARK: - Agent linked

/// When an agent starts in a pane: a cyan scan line sweeps down it and an
/// "AI LINKED" tag flashes in the corner.
struct AgentLinkSweep: View {
    let surfaceView: Ghostty.SurfaceView
    @State private var linkedAt: Date?
    @State private var kind: VerticalTabAgentKind?
    @State private var hadAgent = false
    @Environment(\.tellurionMotion) private var motion

    var body: some View {
        GeometryReader { geometry in
            if let linkedAt {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !motion)) { context in
                    let t = max(0, context.date.timeIntervalSince(linkedAt))
                    let sweep = min(1, t / 0.7)
                    // Step the band down in 16 moves, like a pixel scanline.
                    let y = (sweep * 16).rounded(.down) / 16 * geometry.size.height
                    let fade = t > 1.6 ? max(0, 1 - (t - 1.6) / 0.5) : 1
                    ZStack(alignment: .topLeading) {
                        if sweep < 1 {
                            Rectangle()
                                .fill(LinearGradient(colors: [Tellurion.core.opacity(0), Tellurion.core.opacity(0.22)],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(height: 36)
                                .overlay(alignment: .bottom) { Rectangle().fill(Tellurion.core).frame(height: 2) }
                                .offset(y: y - 36)
                        }
                        HStack(spacing: 7) {
                            PixelDot(color: Tellurion.core, blinking: true, size: 6, interval: 0.2)
                            Text("AI LINKED · \((kind?.displayName ?? "AGENT").uppercased())")
                                .font(Tellurion.font(.caption)).kerning(1.8)
                                .foregroundColor(Tellurion.core)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Tellurion.ink.opacity(0.9))
                        .overlay(Rectangle().strokeBorder(Tellurion.core.opacity(0.6), lineWidth: 1))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(10)
                    }
                    .opacity(fade)
                }
            }
        }
        .allowsHitTesting(false)
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsAgents.didChange)) { note in
            guard (note.object as? Ghostty.SurfaceView) === surfaceView else { return }
            let info = VerticalTabsAgents.shared.info(for: surfaceView)
            let has = info != nil && info?.kind != .hermes
            if has && !hadAgent {
                kind = info?.kind
                linkedAt = Date()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { linkedAt = nil }
            }
            hadAgent = has
        }
    }
}
#endif
