#if os(macOS)
import AVFoundation
import AppKit
import SwiftUI

/// Plays one sound. Its clock runs only while it does.
@MainActor
final class StudioListener: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing = false
    /// How far along it is, 0 to 1.
    @Published private(set) var at = 0.0
    private var player: AVAudioPlayer?
    private var clock: Timer?
    private var end = 1.0

    func toggle(_ url: URL, from: Double, to: Double) {
        if playing { return stop() }
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        self.player = player
        player.delegate = self
        end = to
        // From where it was stopped, when that's inside the part.
        player.currentTime = player.duration * (at > from && at < to - 0.01 ? at : from)
        player.play()
        playing = true
        let clock = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    func seek(_ part: Double) {
        at = min(max(part, 0), 1)
        if let player, playing { player.currentTime = player.duration * at }
    }

    func stop() {
        clock?.invalidate()
        clock = nil
        player?.stop()
        player = nil
        playing = false
    }

    private func tick() {
        guard let player, player.duration > 0 else { return stop() }
        at = player.currentTime / player.duration
        if at >= end || !player.isPlaying {
            stop()
            at = 0
        }
    }
}

/// A sound's shape, to play, and to trim by its two edges.
struct StudioWave: View {
    let url: URL
    let seconds: Double
    let title: String
    @Binding var trim: StudioSound.Trim
    let trimming: Bool
    @StateObject private var listener = StudioListener()
    @State private var shape: [Float] = []
    @State private var pulling: Bool?

    var body: some View {
        VStack(spacing: 18) {
            GeometryReader { box in
                ZStack(alignment: .topLeading) {
                    StudioBars(shape: shape, kept: trimming ? trim.from...max(trim.from, trim.to) : nil).equatable()
                    Rectangle().fill(Tellurion.text).frame(width: 1.5).offset(x: box.size.width * listener.at).opacity(listener.at > 0 ? 1 : 0)
                    if trimming {
                        edge(trim.from, box.size)
                        edge(trim.to, box.size)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { pull($0, box.size.width) }.onEnded { _ in pulling = nil })
            }
            .frame(height: 180)
            HStack(spacing: 12) {
                Button { listener.toggle(url, from: trim.from, to: trim.to) } label: {
                    Image(systemName: listener.playing ? "stop.fill" : "play.fill").font(.system(size: 14)).foregroundColor(Tellurion.text)
                        .frame(width: 38, height: 38).background(Circle().fill(Tellurion.raised)).contentShape(Circle())
                }
                .buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).accessibilityLabel(listener.playing ? "Stop" : "Play")
                Text(String(format: "%.1f s of %.1f s", listener.at * seconds, seconds)).font(Tellurion.mono(.label)).foregroundColor(Tellurion.muted)
            }
        }
        .padding(.horizontal, 36).frame(maxWidth: 900)
        .task(id: url) {
            let url = url, reading = Task.detached { StudioSound.shape(url) }
            shape = await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
        }
        .onDisappear { listener.stop() }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    private func edge(_ part: Double, _ size: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Tellurion.text).frame(width: 4, height: size.height).offset(x: size.width * part - 2)
    }

    /// The nearer edge follows the pointer when trimming; otherwise it's where to play from.
    private func pull(_ drag: DragGesture.Value, _ width: CGFloat) {
        let part = min(max(drag.location.x / max(width, 1), 0), 1)
        guard trimming else { return listener.seek(part) }
        let start = pulling ?? (abs(part - trim.from) < abs(part - trim.to))
        pulling = start
        if start { trim.from = min(part, trim.to - 0.01) } else { trim.to = max(part, trim.from + 0.01) }
    }
}

/// The sound's bars, apart from the line that moves over them, so that playing doesn't draw them
/// thirty times a second.
private struct StudioBars: View, Equatable {
    let shape: [Float]
    /// The part that stays, when trimming.
    let kept: ClosedRange<Double>?

    var body: some View {
        Canvas { context, size in
            guard !shape.isEmpty else { return }
            let step = size.width / CGFloat(shape.count)
            for (index, loud) in shape.enumerated() {
                let part = Double(index) / Double(shape.count), height = max(CGFloat(loud) * size.height, 2)
                let bar = Path(roundedRect: CGRect(x: CGFloat(index) * step, y: (size.height - height) / 2, width: max(step * 0.6, 1), height: height), cornerRadius: 1)
                context.fill(bar, with: .color(kept?.contains(part) == false ? Tellurion.dim.opacity(0.4) : Tellurion.gold))
            }
        }
    }
}

struct StudioTrimPanel: View {
    let project: StudioProject
    let asset: StudioAsset?
    let studio: Studio
    @Binding var trim: StudioSound.Trim

    private var longest: Double { min(max((asset?.seconds ?? 1) * (trim.to - trim.from) / 2, 0.05), 10) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let asset {
                Text("Drag the two edges of the sound to what should stay.").font(Tellurion.font(.body)).foregroundColor(Tellurion.text).fixedSize(horizontal: false, vertical: true)
                Text(String(format: "%.2f s to %.2f s", trim.from * (asset.seconds ?? 0), trim.to * (asset.seconds ?? 0))).font(Tellurion.mono(.label)).foregroundColor(Tellurion.muted)
                StudioSlider(title: "Fade in", value: $trim.fadeIn, range: 0...longest) { String(format: "%.2f s", $0) }
                StudioSlider(title: "Fade out", value: $trim.fadeOut, range: 0...longest) { String(format: "%.2f s", $0) }
                Toggle("As loud as it goes", isOn: $trim.level).toggleStyle(.checkbox).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                HStack(spacing: 8) {
                    Button("Keep") { studio.trim(asset, trim, in: project.id) }.buttonStyle(TellurionButtonStyle(prominent: trim.changes)).disabled(!trim.changes)
                    Button("Put Back") { trim = .init() }.buttonStyle(TellurionButtonStyle()).disabled(!trim.changes)
                }
            } else {
                Text("Make a sound or open one, and trim it here.").font(Tellurion.font(.body)).foregroundColor(Tellurion.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StudioVoicePanel: View {
    let project: StudioProject
    let studio: Studio
    @State private var text = ""
    @State private var voices: [StudioSound.Voice] = []
    @State private var voice: String?
    @State private var pace = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What should be read?").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            TextEditor(text: $text).font(Tellurion.font(.body)).scrollContentBackground(.hidden).padding(8).frame(minHeight: 120, maxHeight: 220)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised)).accessibilityLabel("What should be read")
            Picker("Voice", selection: $voice) { ForEach(voices) { Text($0.name).tag(Optional($0.id)) } }.font(Tellurion.font(.label))
            StudioSlider(title: "Pace", value: $pace, range: 0.5...1.5, usual: 1) { String(format: "%.0f%%", $0 * 100) }
            Button("Read It") { studio.speak(text, voice: voice, pace: pace, in: project.id) }
                .buttonStyle(TellurionButtonStyle(prominent: !empty)).disabled(empty)
            if !voices.isEmpty, !voices.contains(where: \.better) {
                Text("Your Mac has far better voices to download, for nothing: System Settings, Accessibility, Read & Speak, System Voice, and then Manage Voices.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .task {
            voices = await Task.detached { StudioSound.voices() }.value
            voice = voice ?? voices.first?.id
        }
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
#endif
