#if os(macOS)
import AppKit
import SwiftUI

/// A film's pieces in order, with the sound under them. Drag to reorder; click one to change it.
struct StudioTimeline: View {
    let project: StudioProject
    @ObservedObject var studio: Studio
    @Binding var piece: UUID?

    /// The music's volume while its slider moves: each step of it would write the project again.
    @State private var volume: Double?

    private var cut: StudioCut { project.cut ?? StudioCut() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if cut.clips.isEmpty {
                Text("The film's pieces go here, in order.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).frame(height: 62)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 3) { ForEach(cut.clips) { clip in tile(clip) } }
                }
                .frame(height: 62)
            }
            HStack(spacing: 10) {
                Text(length).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
                Menu {
                    Button("None") { set { $0.music = nil } }
                    ForEach(project.things.filter { $0.media == .sound }, id: \.file) { sound in Button(sound.title) { set { $0.music = sound.file } } }
                } label: { Label(music, systemImage: "music.note") }
                    .menuStyle(.borderlessButton).fixedSize()
                if cut.music != nil {
                    Slider(value: Binding(get: { volume ?? cut.musicVolume }, set: { volume = $0 }), in: 0...1).controlSize(.mini).tint(Tellurion.gold).frame(width: 90).help("How loud the music is").accessibilityLabel("Music volume")
                        .task(id: volume) {
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            if !Task.isCancelled { keepVolume() }
                        }
                        .onDisappear(perform: keepVolume)
                }
                Spacer(minLength: 8)
                Menu {
                    ForEach([0, 0.25, 0.5, 1, 2], id: \.self) { fade in Button(Self.fade(fade)) { set { $0.fade = fade } } }
                } label: { Text(Self.fade(cut.fade)) }
                    .menuStyle(.borderlessButton).fixedSize().help("How each piece turns into the next")
                Menu {
                    ForEach(StudioProject.Shape.allCases) { shape in Button(shape.rawValue) { studio.change(project.id) { $0.shape = shape; $0.madeCut = nil } } }
                } label: { Text(project.shape.rawValue) }
                    .menuStyle(.borderlessButton).fixedSize().help("The film's shape")
            }
            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).tint(Tellurion.text)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func fade(_ seconds: Double) -> String {
        seconds == 0 ? "Quick cuts" : "Melt over \(seconds.formatted()) s"
    }

    private var length: String {
        let seconds = Int(cut.length.rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var music: String { project.assets.first { $0.file == cut.music }?.title ?? "No music" }

    private func set(_ edit: @escaping (inout StudioCut) -> Void) {
        studio.change(project.id) {
            var cut = $0.cut ?? StudioCut()
            edit(&cut)
            $0.cut = cut
        }
    }

    private func keepVolume() {
        guard let volume else { return }
        self.volume = nil
        if volume != cut.musicVolume { set { $0.musicVolume = volume } }
    }

    private func tile(_ clip: StudioClip) -> some View {
        let picked = piece == clip.id
        return Button {
            piece = clip.id
            studio.show(project.assets.first { $0.file == clip.file }, in: project.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                StudioPicture(url: studio.file(clip.file, in: project.id), longest: 260).frame(width: min(max(clip.length * 24, 60), 240), height: 58).background(Tellurion.panel)
                HStack(spacing: 4) {
                    if clip.video { Image(systemName: "film") }
                    if !clip.words.isEmpty { Image(systemName: "textformat") }
                    Text(String(format: "%.1f s", clip.length))
                }
                .font(Tellurion.font(.micro, weight: .semibold)).foregroundColor(Tellurion.text).padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.small, style: .continuous).fill(Tellurion.ink.opacity(0.8))).padding(4)
            }
            .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).stroke(picked ? Tellurion.gold : Tellurion.line, lineWidth: picked ? 2 : 1))
        }
        .buttonStyle(.plain)
        .draggable(clip.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return false }
            set { $0.move(id, to: clip.id) }
            return true
        }
        .contextMenu {
            Button("Move Left") { set { $0.move(clip.id, by: -1) } }
            Button("Move Right") { set { $0.move(clip.id, by: 1) } }
            Button("Once More") { set { $0.again(clip.id) } }
            Divider()
            Button("Take Out") { set { $0.clips.removeAll { $0.id == clip.id } } }
        }
        .accessibilityLabel(project.assets.first { $0.file == clip.file }?.title ?? clip.file).accessibilityAddTraits(picked ? .isSelected : [])
    }
}

extension StudioCut {
    /// Puts a piece where another one is.
    mutating func move(_ id: UUID, to other: UUID) {
        guard id != other, let from = clips.firstIndex(where: { $0.id == id }), let to = clips.firstIndex(where: { $0.id == other }) else { return }
        clips.insert(clips.remove(at: from), at: to)
    }

    mutating func move(_ id: UUID, by places: Int) {
        guard let from = clips.firstIndex(where: { $0.id == id }), clips.indices.contains(from + places) else { return }
        clips.insert(clips.remove(at: from), at: from + places)
    }

    mutating func again(_ id: UUID) {
        guard let from = clips.firstIndex(where: { $0.id == id }) else { return }
        var copy = clips[from]
        copy.id = UUID()
        clips.insert(copy, at: from + 1)
    }
}

/// The piece picked on the timeline, or everything there is to cut from.
struct StudioThingsPanel: View {
    let project: StudioProject
    @ObservedObject var studio: Studio
    @Binding var piece: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let clip = project.cut?.clips.first(where: { $0.id == piece }) {
                    HStack {
                        Text("This piece").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                        Spacer()
                        Button("Done") { piece = nil }.buttonStyle(TellurionButtonStyle())
                    }
                    StudioPieceEditor(clip: clip, longest: project.assets.first { $0.file == clip.file }?.seconds) { new in
                        studio.change(project.id) { project in
                            if let index = project.cut?.clips.firstIndex(where: { $0.id == new.id }) { project.cut?.clips[index] = new }
                        }
                    }
                    .id(clip.id)
                    Button("Take Out") {
                        studio.change(project.id) { $0.cut?.clips.removeAll { $0.id == clip.id } }
                        piece = nil
                    }
                    .buttonStyle(TellurionButtonStyle())
                } else {
                    list(project.assets.filter { $0.script == nil }, from: nil)
                    Button("Add Files…") { StudioDrop.choose(project, studio) }.buttonStyle(TellurionButtonStyle())
                    ForEach(studio.projects.filter { $0.id != project.id && $0.kind != .film }.prefix(20)) { other in
                        let made = other.assets.filter { project.kind.takes.contains($0.media) }
                        if !made.isEmpty {
                            Text("From “\(other.name)”").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted).lineLimit(1).padding(.top, 6)
                            list(Array(made.suffix(12).reversed()), from: other.id)
                        }
                    }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func list(_ assets: [StudioAsset], from other: UUID?) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(assets) { asset in
                Button {
                    if let other { studio.use(asset, from: other, in: project.id, kind: .film) } else { studio.change(project.id) { $0.include(asset) } }
                } label: {
                    HStack(spacing: 10) {
                        StudioPicture(url: asset.media == .sound ? nil : studio.file(asset.file, in: other ?? project.id), longest: 120, symbol: asset.media.symbol)
                            .frame(width: 54, height: 34).background(Tellurion.panel).clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.small, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(asset.title).font(Tellurion.font(.label)).foregroundColor(Tellurion.text).lineLimit(1)
                            if let seconds = asset.seconds { Text(String(format: "%.1f s", seconds)).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted) }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(asset.media == .sound ? "Play it under the film" : "Add it at the end")
                .accessibilityLabel("Add \(asset.title)")
            }
        }
    }
}

/// One piece's words, length and movement. Saved a moment after the last change.
private struct StudioPieceEditor: View {
    let longest: Double?
    let save: (StudioClip) -> Void
    @State private var clip: StudioClip
    @State private var saved: StudioClip

    init(clip: StudioClip, longest: Double?, save: @escaping (StudioClip) -> Void) {
        self.longest = longest
        self.save = save
        _clip = State(initialValue: clip)
        _saved = State(initialValue: clip)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Words over it").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                TextField("None", text: $clip.words, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
            }
            if clip.video, let longest {
                StudioSlider(title: "Starts at", value: $clip.start, range: 0...max(longest - 0.2, 0.01)) { String(format: "%.1f s", $0) }
                StudioSlider(title: "Lasts", value: $clip.length, range: 0.2...max(longest - clip.start, 0.21), usual: longest - clip.start) { String(format: "%.1f s", $0) }
                Toggle("Its own sound", isOn: $clip.sound).toggleStyle(.checkbox).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
            } else {
                StudioSlider(title: "Lasts", value: $clip.length, range: 0.5...20, usual: 4) { String(format: "%.1f s", $0) }
            }
            Picker("Movement", selection: $clip.motion) { ForEach(StudioClip.Motion.allCases) { Text($0.title).tag($0) } }.font(Tellurion.font(.label))
        }
        .onChange(of: clip.start) { start in if let longest { clip.length = min(clip.length, max(longest - start, 0.2)) } }
        .task(id: clip) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled { keep() }
        }
        .onDisappear(perform: keep)
    }

    private func keep() {
        guard clip != saved else { return }
        saved = clip
        save(clip)
    }
}
#endif
