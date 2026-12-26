#if os(macOS)
import AppKit
import SwiftUI

/// A scan's photos, and how fine the model should be.
struct StudioPhotosPanel: View {
    let project: StudioProject
    let studio: Studio
    let step: String?
    @State private var photos: [URL] = []
    @State private var detail = StudioScan.Detail.reduced

    private var folder: URL { studio.folder(project.id).appendingPathComponent("photos") }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(StudioScan.advice(photos.count)).font(Tellurion.font(.body)).foregroundColor(Tellurion.text).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Add Photos…") { StudioDrop.choose(project, studio) }.buttonStyle(TellurionButtonStyle()).disabled(step != nil)
                if !photos.isEmpty { Button("Show Them") { NSWorkspace.shared.open(folder) }.buttonStyle(TellurionButtonStyle()) }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 4)], spacing: 4) {
                    ForEach(photos, id: \.self) { photo in
                        StudioPicture(url: photo, longest: 140).frame(height: 48).frame(maxWidth: .infinity).background(Tellurion.raised)
                            .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.small, style: .continuous))
                    }
                }
            }
            if StudioScan.isSupported {
                Picker("Detail", selection: $detail) { ForEach(StudioScan.Detail.allCases) { Text($0.title).tag($0) } }.font(Tellurion.font(.label)).disabled(step != nil)
                if step != nil {
                    Button("Stop") { studio.stop(project.id) }.buttonStyle(TellurionButtonStyle())
                } else {
                    Button("Build the Model") { studio.scan(project.id, detail: detail) }
                        .buttonStyle(TellurionButtonStyle(prominent: photos.count >= StudioScan.least)).disabled(photos.count < StudioScan.least)
                }
                Text("Built on this Mac, for nothing. A quick look takes a minute or two; the best detail can take an hour.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This Mac's graphics chip can't build models from photos.").font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: step == nil) {
            let folder = folder
            photos = await Task.detached { StudioScan.list(folder) }.value
        }
    }
}
#endif
