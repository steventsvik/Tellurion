#if os(macOS)
import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// The row under what's shown, for every workspace but the 3D one.
struct StudioTools: View {
    let project: StudioProject
    let asset: StudioAsset
    @ObservedObject var studio: Studio

    private var film: StudioAsset? { project.assets.last { $0.script != nil } }

    var body: some View {
        HStack(spacing: 8) {
            Text(asset.title).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(1).help(asset.facts ?? asset.title)
            Spacer(minLength: 8)
            if project.kind == .film {
                films
            } else {
                Menu("Use In") { StudioUse(project: project, asset: asset, studio: studio) }.menuStyle(.borderlessButton).fixedSize()
                Button("Save a Copy…") { StudioExport.save(studio.file(asset.file, in: project.id), named: asset.title) }.buttonStyle(TellurionButtonStyle())
            }
        }
        .font(Tellurion.font(.label)).tint(Tellurion.text)
        .padding(.horizontal, 14).frame(height: 42)
    }

    @ViewBuilder private var films: some View {
        let made = project.assets.filter { $0.script != nil }
        if asset.script == nil, let film {
            Button("Watch the Film") { studio.show(film, in: project.id) }.buttonStyle(TellurionButtonStyle())
        } else if asset.script != nil {
            if made.count > 1 {
                Menu("Films") {
                    ForEach(made.reversed()) { film in
                        Button(film.date.formatted(date: .abbreviated, time: .shortened)) { studio.show(film, in: project.id) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if asset.id != made.last?.id { Button("Go Back to This") { studio.goBack(to: asset, in: project.id) }.buttonStyle(TellurionButtonStyle()).help("Its pieces go back on the timeline") }
            Button("Save a Copy…") { StudioExport.save(studio.file(asset.file, in: project.id), named: project.name) }.buttonStyle(TellurionButtonStyle())
        }
        Menu("More") { Button("Make It at 4K") { studio.film(project.id, long: 3840) } }.menuStyle(.borderlessButton).fixedSize().disabled(project.cut?.clips.isEmpty ?? true)
        Button("Make Film") { studio.film(project.id) }
            .buttonStyle(TellurionButtonStyle(prominent: project.cut != project.madeCut)).disabled(project.cut?.clips.isEmpty ?? true)
            .help("Made on this Mac. Costs nothing.")
    }
}

/// Menu items that take something into another project.
struct StudioUse: View {
    let project: StudioProject
    let asset: StudioAsset
    let studio: Studio

    var body: some View {
        let kinds = StudioKind.allCases.filter { $0.takes.contains(asset.media) }
        Section("Use in a new") {
            ForEach(kinds) { kind in Button(kind.title) { studio.use(asset, from: project.id, in: nil, kind: kind) } }
        }
        let others = studio.projects.filter { $0.id != project.id && kinds.contains($0.kind) && !studio.busy($0.id) }.prefix(8)
        if !others.isEmpty {
            Section("Use in") { ForEach(others) { other in Button("\(other.name) (\(other.kind.title.lowercased()))") { studio.use(asset, from: project.id, in: other.id, kind: other.kind) } } }
        }
    }
}

/// Where a film or a scan starts: with your files.
struct StudioDrop: View {
    let project: StudioProject
    let studio: Studio

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: project.kind.symbol).font(.system(size: 30, weight: .light)).foregroundColor(Tellurion.gold)
            Text(project.kind == .film ? "Drop pictures, clips and music here" : "Drop photos or a video of the thing here")
                .font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            Text(project.kind == .film ? "Arrange them yourself, or say what the film should be." : StudioScan.advice(0))
                .font(Tellurion.font(.body)).foregroundColor(Tellurion.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("Choose Files…") { Self.choose(project, studio) }.buttonStyle(TellurionButtonStyle(prominent: true)).padding(.top, 4)
        }
        .frame(maxWidth: 420).padding(24)
    }

    static func choose(_ project: StudioProject, _ studio: Studio) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = project.kind == .scan
        panel.allowedContentTypes = project.kind == .scan ? [.image, .movie, .folder] : project.kind.takes.map { media in
            switch media {
            case .picture: return .image
            case .video: return .movie
            case .sound: return .audio
            case .model: return .usdz
            }
        }
        panel.prompt = "Add"
        if panel.runModal() == .OK { studio.bring(panel.urls, to: project.id) }
    }
}

/// A picture with what the sliders say done to it, small enough to keep up with them.
struct StudioAdjusted: View {
    let url: URL
    let adjust: StudioImage.Adjust
    @State private var base: (url: URL, image: CGImage)?
    @State private var made: CGImage?

    private struct Asked: Equatable { var url: URL, adjust: StudioImage.Adjust }

    var body: some View {
        ZStack {
            if let made {
                let size = CGSize(width: made.width, height: made.height)
                StudioChecks().aspectRatio(size, contentMode: .fit)
                Image(decorative: made, scale: 2).resizable().scaledToFit()
            }
        }
        .task(id: Asked(url: url, adjust: adjust)) {
            // A slider being pulled asks far more often than the screen draws: only the latest is made.
            if made != nil { try? await Task.sleep(nanoseconds: 16_000_000) }
            guard !Task.isCancelled else { return }
            if base?.url != url {
                let url = url
                guard let read = await Task.detached(operation: { StudioPicture.read(url, 1800) }).value, !Task.isCancelled else { return }
                base = (url, read)
            }
            guard let base, adjust.changes else { return made = base?.image }
            let adjust = adjust, image = base.image
            let done = await Task.detached { () -> CGImage? in
                let changed = StudioImage.adjusted(CIImage(cgImage: image), adjust)
                return StudioImage.context.createCGImage(changed, from: changed.extent)
            }.value
            if !Task.isCancelled { made = done }
        }
    }
}

/// Behind a picture you can see through.
private struct StudioChecks: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = 9
            for row in 0...Int(size.height / side) {
                for column in 0...Int(size.width / side) where (row + column) % 2 == 0 {
                    context.fill(Path(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)), with: .color(Tellurion.raised))
                }
            }
        }
        .background(Tellurion.panel).accessibilityHidden(true)
    }
}

/// A named slider, whose name puts it back.
struct StudioSlider: View {
    let title: String
    @Binding var value: Double
    var range = -1.0...1.0
    var usual = 0.0
    var says: (Double) -> String = { $0 == 0 ? "0" : String(format: "%+.0f", $0 * 100) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).foregroundColor(Tellurion.text)
                Spacer()
                Text(says(value)).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
            }
            .font(Tellurion.font(.label)).contentShape(Rectangle()).onTapGesture(count: 2) { value = usual }.help("Double-click to put it back")
            Slider(value: $value, in: range).controlSize(.small).tint(Tellurion.gold).accessibilityLabel(title)
        }
    }
}

struct StudioAdjustPanel: View {
    let project: StudioProject
    let asset: StudioAsset?
    let studio: Studio
    @Binding var adjust: StudioImage.Adjust

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let asset {
                    StudioSlider(title: "Light", value: $adjust.light)
                    StudioSlider(title: "Contrast", value: $adjust.contrast)
                    StudioSlider(title: "Color", value: $adjust.color)
                    StudioSlider(title: "Warmth", value: $adjust.warmth)
                    StudioSlider(title: "Sharpness", value: $adjust.sharpness)
                    HStack(spacing: 8) {
                        Button("Keep") {
                            let adjust = adjust
                            studio.retouch(asset, in: project.id, step: "Changing it") { StudioImage.adjusted($0, adjust) }
                        }
                        .buttonStyle(TellurionButtonStyle(prominent: adjust.changes)).disabled(!adjust.changes)
                        Button("Put Back") { adjust = .init() }.buttonStyle(TellurionButtonStyle()).disabled(!adjust.changes)
                    }
                    Divider().overlay(Tellurion.line)
                    Button("Take Out the Background") { studio.retouch(asset, in: project.id, step: "Finding what's in front") { try StudioImage.cutOut($0) } }.buttonStyle(TellurionButtonStyle())
                    Button("Make It Twice as Large") { studio.retouch(asset, in: project.id, step: "Enlarging it") { try StudioImage.enlarged($0) } }.buttonStyle(TellurionButtonStyle())
                    HStack(spacing: 6) {
                        Text("Crop to").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                        ForEach(StudioProject.Shape.allCases) { shape in
                            Button(shape.rawValue) { studio.retouch(asset, in: project.id, step: "Cropping it") { StudioImage.cropped($0, to: shape) } }.buttonStyle(TellurionButtonStyle())
                        }
                    }
                    Text("Done on this Mac, for nothing. Each change is a new picture; the one before stays.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Make a picture or open one, and change it here.").font(Tellurion.font(.body)).foregroundColor(Tellurion.muted)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
