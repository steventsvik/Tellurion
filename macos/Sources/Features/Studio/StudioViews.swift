#if os(macOS)
import AVKit
import AppKit
import SceneKit
import SwiftUI
import UniformTypeIdentifiers

enum StudioWindow {
    static let windowID = "creation-studio"

    static func show() {
        guard TellurionSettings.isOn(.studio) else { return }
        AgentToolWindows.show(id: windowID, title: "Creation Studio", size: NSSize(width: 1180, height: 780)) { page() }
    }

    static func page() -> some View { StudioView() }

    static func paletteOption() -> CommandOption? {
        guard TellurionSettings.isOn(.studio) else { return nil }
        return CommandOption(title: "Creation Studio", description: "Make 3D scenes by describing them", leadingIcon: "paintbrush.pointed") { show() }
    }
}

private struct StudioView: View {
    @ObservedObject private var studio = Studio.shared

    var body: some View {
        VStack(spacing: 0) {
            if let project = studio.project(studio.open) {
                StudioWorkspace(project: project, studio: studio).id(project.id)
            } else {
                ScrollView {
                    StudioHome(projects: studio.projects, picture: { project in project.assets.last { $0.media == .picture }.map { studio.file($0.file, in: project.id) } },
                               busy: studio.busy, make: { studio.make($0) }, open: { studio.open = $0 }, delete: { studio.delete($0) })
                        .frame(maxWidth: 820).padding(.horizontal, 24).padding(.vertical, 28).frame(maxWidth: .infinity)
                }
            }
            if let problem = studio.problem {
                HStack(spacing: 8) {
                    Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("OK") { studio.problem = nil }.buttonStyle(TellurionButtonStyle())
                }
                .padding(.horizontal, 16).padding(.vertical, 8).background(Tellurion.panel)
            }
        }
        .background(Tellurion.ink)
        .onAppear { studio.start() }
    }
}

// MARK: Home

/// "What do you want to make?", and what you made before.
struct StudioHome: View {
    let projects: [StudioProject]
    let picture: (StudioProject) -> URL?
    let busy: (UUID) -> Bool
    let make: (StudioKind) -> Void
    let open: (UUID) -> Void
    let delete: (UUID) -> Void
    @State private var leaving: StudioProject?

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("What do you want to make?").font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 400), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                ForEach(StudioKind.allCases) { kind in
                    Button { make(kind) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: kind.symbol).font(.system(size: 20, weight: .light)).foregroundColor(Tellurion.gold).frame(width: 26)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.title).font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                                Text(kind.detail).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14).frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !projects.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your projects").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                    ForEach(projects) { project in
                        Button { open(project.id) } label: { row(project) }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Move to Trash…") { leaving = project } }
                    }
                }
            }
        }
        .confirmationDialog("Move “\(leaving?.name ?? "")” to the Trash?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } })) {
            Button("Move to Trash", role: .destructive) { if let leaving { delete(leaving.id) } }
        } message: { Text("Everything made in it goes with it.") }
    }

    private func row(_ project: StudioProject) -> some View {
        HStack(spacing: 12) {
            StudioPicture(url: picture(project), longest: 160)
                .frame(width: 72, height: 44).background(Tellurion.panel)
                .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                Text("\(project.kind.title) · \(project.date.formatted(.relative(presentation: .named)))").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
            Spacer(minLength: 8)
            if busy(project.id) { Text("Working").font(Tellurion.font(.caption)).foregroundColor(Tellurion.gold) }
        }
        .padding(.vertical, 5).contentShape(Rectangle())
    }
}

// MARK: Workspace

/// A project: what was made in the middle, the talk beside it, and every version along the bottom.
struct StudioWorkspace: View {
    let project: StudioProject
    @ObservedObject var studio: Studio
    @State private var turning = false
    @State private var side = Side.talk

    enum Side: String, CaseIterable, Identifiable {
        case talk = "Make", library = "Library"
        var id: String { rawValue }
    }

    private var shown: StudioAsset? { studio.shown(in: project) }
    private var step: String? { studio.steps[project.id] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Tellurion.line)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    stage
                    if let shown { tools(shown) }
                    if project.assets.count > 1 {
                        Divider().overlay(Tellurion.line)
                        strip
                    }
                }
                Divider().overlay(Tellurion.line)
                VStack(spacing: 0) {
                    tabs
                    switch side {
                    case .talk:
                        StudioTalk(project: project, step: step, ready: studio.blender != nil || !studio.looked, send: { studio.send($0, to: project.id) },
                                   stop: { studio.stop(project.id) }, change: { studio.change(project.id, $0) })
                    case .library:
                        StudioLibraryPanel(project: project, studio: studio)
                    }
                }
                .frame(width: 330)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { studio.open = nil } label: {
                HStack(spacing: 5) { Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)); Text("Studio") }
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            StudioName(name: project.name) { name in studio.change(project.id) { $0.name = name } }
            Spacer(minLength: 8)
            if project.dollars >= 0.005 {
                Text(String(format: "$%.2f", project.dollars)).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
                    .help("What Claude Code says this project's messages cost at API prices")
            }
            Button("Show Files") { NSWorkspace.shared.open(studio.folder(project.id).appendingPathComponent("files")) }.buttonStyle(TellurionButtonStyle())
        }
        .padding(.horizontal, 14).frame(height: 44)
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Side.allCases) { item in
                Button { side = item } label: {
                    Text(item.rawValue).font(Tellurion.font(.label, weight: side == item ? .semibold : .medium))
                        .foregroundColor(side == item ? Tellurion.text : Tellurion.muted)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(side == item ? Tellurion.text.opacity(0.1) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(side == item ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private var stage: some View {
        ZStack {
            if let shown {
                if shown.media == .video {
                    StudioPlayer(url: studio.file(shown.file, in: project.id))
                } else if turning, let model = shown.model {
                    StudioModelView(url: studio.file(model, in: project.id))
                } else {
                    StudioPicture(url: studio.file(shown.file, in: project.id), longest: 2400, fit: true).padding(14)
                        .accessibilityLabel(shown.title).help(shown.facts ?? "")
                }
            } else {
                empty
            }
            if let step {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(step).font(Tellurion.font(.label)).foregroundColor(Tellurion.text).fixedSize(horizontal: false, vertical: true)
                        if shown != nil { Button("Stop") { studio.stop(project.id) }.buttonStyle(TellurionButtonStyle()) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
                    .padding(.bottom, 16).padding(.horizontal, 20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tellurion.ink)
        .dropDestination(for: URL.self) { urls, _ in
            studio.add(urls.filter(\.isFileURL), to: project.id)
            side = .library
            return true
        }
    }

    @ViewBuilder private var empty: some View {
        if studio.looked, studio.blender == nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("3D scenes are drawn by Blender").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                Text("It's free and isn't on this Mac yet. Put it in Applications and come back.").font(Tellurion.font(.body)).foregroundColor(Tellurion.muted)
                HStack(spacing: 8) {
                    Button("Get Blender") { NSWorkspace.shared.open(URL(string: "https://www.blender.org/download/")!) }.buttonStyle(TellurionButtonStyle(prominent: true))
                    Button("Look Again") { studio.start() }.buttonStyle(TellurionButtonStyle())
                }
            }
            .padding(24)
        } else if step == nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Start with one of these, or describe your own").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                ForEach(project.kind.starters, id: \.self) { text in
                    Button { studio.send(text, to: project.id) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.gold)
                            Text(text).font(Tellurion.font(.body)).foregroundColor(Tellurion.text).multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 460, alignment: .leading).padding(24)
        }
    }

    // MARK: What can be done with what's shown

    private func tools(_ asset: StudioAsset) -> some View {
        HStack(spacing: 8) {
            if asset.media == .picture, asset.model != nil {
                Picker("", selection: $turning) {
                    Text("Picture").tag(false)
                    Text("Turn Around").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Turn Around shows the shapes in 3D: drag to look from anywhere. Its light and materials are simpler than the picture's.")
            }
            if let cameras = asset.cameras, cameras.count > 1, asset.media == .picture, !turning {
                Menu {
                    ForEach(cameras, id: \.self) { name in Button(name) { studio.draw(asset, in: project.id, mode: .draft, camera: name) } }
                } label: { Label(asset.camera ?? "Camera", systemImage: "camera") }
                    .menuStyle(.borderlessButton).fixedSize().help("The scene's cameras")
            }
            Spacer(minLength: 8)
            if asset.script != nil, asset.script != project.assets.last(where: { $0.script != nil })?.script {
                Button("Go Back to This") { studio.goBack(to: asset, in: project.id) }.buttonStyle(TellurionButtonStyle())
                    .help("The next change starts from this version. The later ones stay.")
            }
            if asset.script != nil {
                Menu {
                    Button("Turnaround Film") { studio.draw(asset, in: project.id, mode: .spin) }
                    Button("Open in Blender") { studio.draw(asset, in: project.id, mode: .blend) }
                    Divider()
                    Button("Render at 4K") { studio.draw(asset, in: project.id, mode: .final, long: 3840) }
                    Button("Save a Copy…") { StudioExport.save(studio.file(asset.file, in: project.id), named: project.name) }
                } label: { Text("More") }
                    .menuStyle(.borderlessButton).fixedSize()
                Button("Render") { studio.draw(asset, in: project.id, mode: .final) }.buttonStyle(TellurionButtonStyle(prominent: asset.draft == true))
                    .help("Draws this view in full quality with ray tracing, on this Mac. Costs nothing.")
            }
        }
        .font(Tellurion.font(.label)).tint(Tellurion.text)
        .disabled(step != nil)
        .padding(.horizontal, 14).frame(height: 42)
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(project.assets) { asset in
                        Button { studio.show(asset, in: project.id) } label: {
                            ZStack(alignment: .bottomLeading) {
                                StudioPicture(url: asset.media == .picture ? studio.file(asset.file, in: project.id) : nil, longest: 220)
                                    .frame(width: 100, height: 58).background(Tellurion.panel)
                                if asset.draft != true {
                                    Text(asset.media == .video ? "Film" : "Render").font(Tellurion.font(.micro, weight: .semibold)).foregroundColor(Tellurion.text)
                                        .padding(.horizontal, 5).padding(.vertical, 2)
                                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.small, style: .continuous).fill(Tellurion.ink.opacity(0.8))).padding(4)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                                .stroke(asset.id == shown?.id ? Tellurion.gold : Tellurion.line, lineWidth: asset.id == shown?.id ? 2 : 1))
                        }
                        .buttonStyle(.plain).id(asset.id)
                        .help(asset.title + (asset.camera.map { " · \($0)" } ?? ""))
                        .accessibilityLabel(asset.title).accessibilityAddTraits(asset.id == shown?.id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
            }
            .frame(height: 78)
            .onAppear { if let last = project.assets.last { proxy.scrollTo(last.id, anchor: .trailing) } }
            .onChange(of: project.assets.count) { _ in if let last = project.assets.last { proxy.scrollTo(last.id, anchor: .trailing) } }
        }
    }
}

/// The project's name, edited in place.
private struct StudioName: View {
    let name: String
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        TextField("Name", text: $text).textFieldStyle(.plain).font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            .frame(maxWidth: 380).focused($typing)
            .onAppear { text = name }
            .onChange(of: name) { text = $0 }
            .onSubmit { done() }
            .onChange(of: typing) { if !$0 { done() } }
    }

    private func done() {
        let new = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        if new.isEmpty { text = name } else if new != name { save(new) }
    }
}

// MARK: The talk

struct StudioTalk: View {
    let project: StudioProject
    let step: String?
    let ready: Bool
    let send: (String) -> Void
    let stop: () -> Void
    let change: ((inout StudioProject) -> Void) -> Void
    @State private var text = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(project.messages) { message in row(message).id(message.id) }
                        if let step { Text(step + "…").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).id("step") }
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear { if let last = project.messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                .onChange(of: project.messages.count) { _ in if let last = project.messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            composer.padding(12)
        }
    }

    @ViewBuilder private func row(_ message: StudioMessage) -> some View {
        if message.role == .you {
            Text(message.text).font(Tellurion.font(.body)).foregroundColor(Tellurion.text).textSelection(.enabled)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if !message.text.isEmpty {
                    Text(message.text).font(Tellurion.font(.body)).foregroundColor(Tellurion.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if let problem = message.problem {
                    Text(problem).font(Tellurion.font(.label)).foregroundColor(problem == "Stopped." ? Tellurion.muted : Tellurion.warn)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(project.kind.placeholder, text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(1...7)
                .font(Tellurion.font(.body)).foregroundColor(Tellurion.text).onSubmit(go)
            HStack(spacing: 10) {
                Menu {
                    ForEach(StudioMaker.allCases) { maker in
                        if maker.models.isEmpty {
                            Button(maker.title) { pick(maker, nil) }
                        } else {
                            ForEach(maker.models, id: \.id) { model in Button("\(maker.title) · \(model.title)") { pick(maker, model.id) } }
                        }
                    }
                } label: { Text(maker) }
                    .menuStyle(.borderlessButton).fixedSize().help("Who builds it. Each message may cost up to $\(Int(StudioMaker.cap)) with Claude Code; most cost far less.")
                Menu {
                    ForEach(StudioProject.Shape.allCases) { shape in Button(shape.rawValue) { change { $0.shape = shape } } }
                } label: { Text(project.shape.rawValue) }
                    .menuStyle(.borderlessButton).fixedSize().help("The picture's shape, from the next one on")
                Spacer(minLength: 0)
                if step != nil {
                    Button("Stop", action: stop).buttonStyle(TellurionButtonStyle())
                } else {
                    Button("Make", action: go).buttonStyle(TellurionButtonStyle(prominent: !empty)).disabled(empty || !ready)
                }
            }
            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).tint(Tellurion.muted)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).stroke(Tellurion.line, lineWidth: 1))
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var maker: String {
        project.maker.models.first { $0.id == (project.model ?? "sonnet") }?.title ?? project.maker.title
    }

    /// Another maker starts its own conversation: it reads what's there instead.
    private func pick(_ maker: StudioMaker, _ model: String?) {
        change {
            if $0.maker != maker { $0.session = nil }
            $0.maker = maker
            $0.model = model
        }
    }

    private func go() {
        guard step == nil, ready, !empty else { return }
        send(text)
        text = ""
    }
}

// MARK: Library

private struct StudioLibraryPanel: View {
    let project: StudioProject
    @ObservedObject var studio: Studio
    @State private var kind = StudioLibrary.Kind.models
    @State private var search = ""
    @State private var items: [StudioLibrary.Item] = []
    @State private var problem: String?
    @State private var loading = false
    @State private var mine: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Search free \(kind.title.lowercased())", text: $search).textFieldStyle(.roundedBorder)
                Button("Add Yours…", action: choose).buttonStyle(TellurionButtonStyle())
            }
            Picker("", selection: $kind) { ForEach(StudioLibrary.Kind.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            if let problem {
                Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { load() }.buttonStyle(TellurionButtonStyle())
            } else if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 20)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 10) {
                    ForEach(StudioLibrary.matching(search, in: items).prefix(120)) { item in tile(item) }
                }
                .padding(.bottom, 10)
            }
            if !mine.isEmpty {
                Text("In this project: " + mine.joined(separator: ", ")).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(3)
            }
            HStack(spacing: 4) {
                Text("Free to use for anything (CC0), from").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                Link("Poly Haven", destination: StudioLibrary.Item.page).font(Tellurion.font(.caption))
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
        .task(id: kind) { load() }
        .task(id: project.added) { mine = studio.library(project.id) }
    }

    private func load() {
        problem = nil
        loading = true
        items = []
        let asked = kind
        Task {
            do {
                let found = try await StudioLibrary.all(asked)
                if asked == kind { items = found }
            } catch { if asked == kind { problem = error.localizedDescription } }
            if asked == kind { loading = false }
        }
    }

    private func tile(_ item: StudioLibrary.Item) -> some View {
        let has = mine.contains(item.id), adding = studio.adding.contains(item.id)
        return Button { studio.add(item, kind: kind, to: project.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: item.thumbnail) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                    .frame(maxWidth: .infinity).frame(height: 78).background(Tellurion.raised)
                    .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if adding { ProgressView().controlSize(.mini).padding(5) } else if has {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundColor(Tellurion.live).padding(5)
                        }
                    }
                Text(item.name).font(Tellurion.font(.caption)).foregroundColor(Tellurion.text).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(has || adding)
        .help(has ? "In this project. Ask for it by name." : "Bring \(item.name) into this project")
        .accessibilityLabel(has ? "\(item.name), added" : "Add \(item.name)")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = StudioLibrary.own.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Add"
        if panel.runModal() == .OK { studio.add(panel.urls, to: project.id) }
    }
}

// MARK: Pieces

enum StudioExport {
    @MainActor static func save(_ file: URL, named name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + "." + file.pathExtension
        panel.allowedContentTypes = [UTType(filenameExtension: file.pathExtension)].compactMap { $0 }
        guard panel.runModal() == .OK, let to = panel.url else { return }
        do {
            let data = try Data(contentsOf: file)
            try data.write(to: to, options: .atomic)
        } catch { Studio.shared.problem = "It couldn't be saved: \(error.localizedDescription)" }
    }
}

/// A picture from disk, read off the main thread at about the size it's shown.
struct StudioPicture: View {
    let url: URL?
    let longest: CGFloat
    var fit = false
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            } else if url == nil {
                Image(systemName: "photo").font(.system(size: 13)).foregroundColor(Tellurion.dim)
            }
        }
        .task(id: url) {
            guard let url else { return image = nil }
            let longest = longest
            image = await Task.detached { Self.read(url, longest) }.value
        }
    }

    static func read(_ url: URL, _ longest: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: longest] as [CFString: Any] as CFDictionary)
    }
}

private struct StudioPlayer: NSViewRepresentable {
    let url: URL

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context _: Context) {
        if (view.player?.currentItem?.asset as? AVURLAsset)?.url != url { view.player = AVPlayer(url: url) }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator _: ()) { view.player?.pause() }
}

/// The scene's shapes, to turn by hand. Drawn only while something moves.
struct StudioModelView: NSViewRepresentable {
    let url: URL

    func makeNSView(context _: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = NSColor(Tellurion.panel)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.rendersContinuously = false
        view.antialiasingMode = .multisampling4X
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        let url = url
        Task {
            let scene = await Task.detached { Self.scene(url) }.value
            guard context.coordinator.url == url else { return }
            view.scene = scene
            view.pointOfView = scene?.rootNode.childNode(withName: Self.eye, recursively: false)
            view.defaultCameraController.target = scene.map(Self.middle) ?? SCNVector3Zero
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator { var url: URL? }

    private static let eye = "studio-eye"

    /// The model with a camera that sees all of it, from the front and a little above.
    static func scene(_ url: URL) -> SCNScene? {
        guard let scene = try? SCNScene(url: url) else { return nil }
        let (low, high) = scene.rootNode.boundingBox
        let reach = max(hypot(hypot(high.x - low.x, high.y - low.y), high.z - low.z) / 2, 0.01)
        let camera = SCNCamera()
        camera.automaticallyAdjustsZRange = true
        camera.fieldOfView = 40
        let node = SCNNode()
        node.name = eye
        node.camera = camera
        let to = middle(scene)
        node.position = SCNVector3(to.x + reach * 1.2, to.y + reach * 1.1, to.z + reach * 2.4)
        node.look(at: to)
        scene.rootNode.addChildNode(node)
        return scene
    }

    static func middle(_ scene: SCNScene) -> SCNVector3 {
        let (low, high) = scene.rootNode.boundingBox
        return SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
    }
}
#endif
