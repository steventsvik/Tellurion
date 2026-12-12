#if os(macOS)
import AppKit
import SwiftUI

enum ModelLabWindow {
    static let windowID = "model-lab"

    static func show(folder: String?) {
        guard TellurionSettings.isOn(.modelLab) else { return }
        AgentToolWindows.show(id: windowID, title: "Model Lab", size: NSSize(width: 980, height: 720)) {
            ModelLabView(folder: folder)
        }
    }

    /// The command palette's entry.
    static func paletteOption(folder: String?) -> CommandOption? {
        guard TellurionSettings.isOn(.modelLab) else { return nil }
        return CommandOption(
            title: "Model Lab",
            description: "Teach an open model your own examples, or train one from nothing, on this Mac",
            leadingIcon: "flask"
        ) {
            show(folder: folder)
        }
    }
}

#if TELLURION_TEST_HOOKS
/// Test-only: one of the lab's pages drawn into a PNG without opening its window, for the
/// demo script's `labshot` line.
enum LabSnapshot {
    @MainActor
    static func write(page: ModelLab.Page, to path: String) -> Bool {
        let lab = ModelLab.shared
        let content = Group {
            switch page {
            case .model: LabModelPage(lab: lab)
            case .examples: LabExamplesPage(lab: lab, folder: nil)
            case .train: LabTrainPage(lab: lab)
            case .result: LabResultPage(lab: lab)
            }
        }
        .padding(20)
        .frame(width: 760)
        .background(Tellurion.ink)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }
}
#endif

/// The lab's surfaces: one shape and one edge for every panel in the window.
struct LabPanel<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel.opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.text.opacity(0.07), lineWidth: 1))
    }
}

/// A small figure with its name under it.
struct LabFigure: View {
    let value: String
    let name: String
    var color: Color = Tellurion.text

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(Tellurion.font(.title, weight: .semibold)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.7)
            Text(name.uppercased()).font(Tellurion.font(.micro)).kerning(1.1).foregroundColor(Tellurion.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name): \(value)")
    }
}

extension ModelLabWindow {
    /// The lab as a page in the terminal window.
    static func page(folder: String?) -> some View { ModelLabView(folder: folder) }
}

private struct ModelLabView: View {
    let folder: String?
    @ObservedObject private var lab = ModelLab.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TellurionWindowTitle(icon: nil, title: "Model Lab",
                                     subtitle: "Teach an open model your own examples, or train one from nothing, on this Mac", sigil: true)
                Spacer()
                environmentBadge
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            .padding(.bottom, 14)
            Divider()
            HStack(spacing: 0) {
                rail
                Divider()
                ScrollView {
                    page.padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 600)
        .onAppear { lab.open() }
    }

    @ViewBuilder
    private var page: some View {
        switch lab.page {
        case .model: LabModelPage(lab: lab)
        case .examples: LabExamplesPage(lab: lab, folder: folder)
        case .train: LabTrainPage(lab: lab)
        case .result: LabResultPage(lab: lab)
        }
    }

    @ViewBuilder
    private var environmentBadge: some View {
        switch lab.environment {
        case .ready(_, let mlx, _):
            Label("MLX \(mlx)", systemImage: "checkmark.circle.fill")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                .help("The lab's own Python is set up, in \(LabStore.environment.path)")
        case .settingUp(let line):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(line).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
        default: EmptyView()
        }
    }

    // MARK: The steps down the side

    private var rail: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(ModelLab.Page.allCases.enumerated()), id: \.element) { index, page in
                step(index + 1, page)
            }
            if !lab.runs.isEmpty {
                TellurionSectionLabel("Runs").padding(.top, 18).padding(.horizontal, 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(lab.runs) { run in runRow(run) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .frame(width: 220, alignment: .topLeading)
    }

    private func step(_ number: Int, _ page: ModelLab.Page) -> some View {
        let selected = lab.page == page
        return Button {
            lab.page = page
        } label: {
            HStack(spacing: 10) {
                Text("\(number)")
                    .font(Tellurion.font(.caption, weight: .semibold))
                    .foregroundColor(selected ? Tellurion.ink : Tellurion.muted)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(selected ? Tellurion.gold : Tellurion.raised))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(of: page)).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(selected ? Tellurion.text : Tellurion.muted)
                    Text(summary(of: page)).font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(selected ? Tellurion.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Step \(number), \(title(of: page)): \(summary(of: page))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// A blank model reads; it isn't given examples of answers.
    private func title(of page: ModelLab.Page) -> String {
        page == .examples && lab.way == .scratch ? "Reading" : page.title
    }

    /// What's been decided on each step, in a few words.
    private func summary(of page: ModelLab.Page) -> String {
        switch page {
        case .model:
            guard let model = lab.model else { return "None chosen" }
            let name = (model.name as NSString).lastPathComponent
            return lab.way == .scratch ? "Blank · \(lab.blankSize.title) · \(name)" : name
        case .examples:
            if lab.way == .scratch {
                let tokens = lab.dataset.readingTokens
                return tokens == 0 ? "Nothing yet" : "About \(LabFormat.count(tokens)) tokens"
            }
            let count = lab.dataset.examples.count
            return count == 0 ? "None yet" : "\(count) example\(count == 1 ? "" : "s")"
        case .train:
            guard let run = lab.run, run.isActive else { return lab.preset.title }
            return run.state == .paused ? "Paused at \(run.step)" : "Step \(run.step) of \(run.settings.steps)"
        case .result:
            guard let run = lab.run, run.hasResult else { return "Nothing trained yet" }
            return run.name
        }
    }

    private func runRow(_ run: LabRun) -> some View {
        let selected = lab.run?.id == run.id
        return Button {
            lab.show(run.id)
        } label: {
            HStack(spacing: 8) {
                Circle().fill(Self.color(of: run.state)).frame(width: 6, height: 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(run.name).font(Tellurion.font(.label)).foregroundColor(selected ? Tellurion.text : Tellurion.muted).lineLimit(1)
                    Text(Self.line(of: run)).font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(selected ? Tellurion.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Show Its Files") { NSWorkspace.shared.activateFileViewerSelecting([LabStore.folder(of: run.id)]) }
            Button("Delete This Run…") { confirmDelete(run) }.disabled(run.isActive)
        }
    }

    private func confirmDelete(_ run: LabRun) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(run.name)”?"
        alert.informativeText = run.scratch == nil ? "What it learned is deleted with it. The base model and your examples stay."
            : "The model it made is deleted with it. What it read stays where it was."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { lab.delete(run.id) }
    }

    static func color(of state: LabRun.State) -> Color {
        switch state {
        case .starting, .running: return Tellurion.live
        case .paused: return Tellurion.warn
        case .done: return Tellurion.gold
        case .stopped: return Tellurion.muted
        case .failed: return Tellurion.danger
        }
    }

    static func line(of run: LabRun) -> String {
        let model = (run.model as NSString).lastPathComponent
        switch run.state {
        case .starting: return "Starting · \(model)"
        case .running: return "Training · \(Int(run.fraction * 100))%"
        case .paused: return "Paused · \(Int(run.fraction * 100))%"
        case .done: return "\(model) · \(LabFormat.time(run.seconds))"
        case .stopped: return "Stopped at step \(run.step)"
        case .failed: return "Didn't finish"
        }
    }
}

// MARK: - Step 1: the model

struct LabModelPage: View {
    @ObservedObject var lab: ModelLab
    @State private var open: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !lab.environment.isReady { setup }
            LabPanel {
                TellurionSectionLabel("On this Mac") {
                    if lab.lookingForModels { ProgressView().controlSize(.small) }
                    Button("Add a Folder…") { pickFolder() }
                        .help("A model already in MLX's format: a folder with config.json and .safetensors weights")
                }
                if lab.models.isEmpty, !lab.lookingForModels {
                    Text("No MLX models here yet. Download one below; the smallest takes under a minute.")
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
                ForEach(lab.models) { model in modelRow(model) }
            }
            // Straight under the model it's about, not below a list of others to download.
            if let model = lab.model { ways(for: model) }
            LabPanel {
                TellurionSectionLabel("Good ones to start with")
                ForEach(LabStarter.all) { starter in starterRow(starter) }
                if let problem = lab.downloadProblem {
                    Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                }
                Text("Downloaded from Hugging Face into its usual cache, where your other MLX tools find them too.")
                    .font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
            }
            if let model = lab.model { structure(of: model) }
            HStack {
                Spacer()
                Button(lab.way == .scratch ? "Next: Reading" : "Next: Examples") { lab.page = .examples }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(lab.model == nil)
            }
        }
    }

    // MARK: Setting up

    private var setup: some View {
        LabPanel {
            switch lab.environment {
            case .unknown:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for the lab's Python").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
            case .settingUp(let line):
                Text("Setting the lab up").font(Tellurion.font(.heading, weight: .semibold))
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(line).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
            case .failed(let message):
                Text("The lab isn't set up").font(Tellurion.font(.heading, weight: .semibold))
                Text(message).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                if LabEnvironment.isSupported {
                    Button("Try Again") { lab.setUp() }.buttonStyle(TellurionButtonStyle(prominent: true))
                }
            default:
                Text("Set the lab up").font(Tellurion.font(.heading, weight: .semibold))
                Text("Training runs on MLX, Apple's machine-learning library. The lab installs it into a Python of its own, about 400 MB in Tellurion's folder, so it can't disturb any Python you already use and is removed by deleting one folder. It takes a minute or two.")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                Button("Set Up") { lab.setUp() }.buttonStyle(TellurionButtonStyle(prominent: true))
            }
        }
    }

    // MARK: Models

    private func modelRow(_ model: LabModel) -> some View {
        let selected = lab.chosen == model.folder
        let fit = LabFit.of(modelBytes: model.bytes)
        return Button {
            lab.chosen = model.folder
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(selected ? Tellurion.gold : Tellurion.dim)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                    Text(Self.facts(of: model)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(fit.line).font(Tellurion.font(.caption))
                    .foregroundColor(fit == .comfortable ? Tellurion.muted : (fit == .tight ? Tellurion.warn : Tellurion.danger))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(selected ? Tellurion.raised : Tellurion.ink.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(selected ? Tellurion.gold.opacity(0.55) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.name), \(Self.facts(of: model)), \(fit.line)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func facts(of model: LabModel) -> String {
        var facts = [LabFormat.count(model.parameters) + " parameters", LabFormat.size(model.bytes)]
        if let bits = model.bits { facts.append("\(bits)-bit") }
        if let kind = model.kind { facts.append(kind) }
        return facts.joined(separator: " · ")
    }

    private func starterRow(_ starter: LabStarter) -> some View {
        let here = lab.isDownloaded(starter)
        let fit = LabFit.of(modelBytes: starter.bytes)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(starter.title).font(Tellurion.font(.body, weight: .semibold))
                Text(starter.note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            if lab.downloading == starter.repo {
                ProgressView(value: lab.downloaded).frame(width: 110)
                    .accessibilityLabel("Downloading \(starter.title)")
                Button("Cancel") { lab.cancelDownload() }
            } else if here {
                Label("Downloaded", systemImage: "checkmark").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            } else {
                Text(fit == .tooBig ? "Too big for this Mac" : LabFormat.size(starter.bytes))
                    .font(Tellurion.font(.caption)).foregroundColor(fit == .tooBig ? Tellurion.warn : Tellurion.muted)
                Button("Download") { lab.download(starter) }
                    .disabled(lab.downloading != nil || !lab.environment.isReady || fit == .tooBig)
                    .help(lab.environment.isReady ? "Download \(starter.repo)" : "Set the lab up first")
            }
        }
        .padding(.vertical, 3)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        panel.message = "Choose a model's folder (config.json and .safetensors weights, in MLX's format)"
        if panel.runModal() == .OK, let url = panel.url { lab.addModel(folder: url) }
    }

    // MARK: What to do with it

    private func ways(for model: LabModel) -> some View {
        LabPanel {
            TellurionSectionLabel("What to do with it")
            HStack(alignment: .top, spacing: 8) {
                ForEach(LabWay.allCases) { way in
                    choice(way.title, way.note, selected: lab.way == way) { lab.way = way }
                }
            }
            if lab.way == .scratch { sizes(for: model) }
        }
    }

    private func sizes(for model: LabModel) -> some View {
        let resizable = LabSize.canResize(model)
        let size = lab.blankSize
        let count = size.parameters(of: model)
        let fit = LabFit.of(blankParameters: count)
        return VStack(alignment: .leading, spacing: 12) {
            TellurionSectionLabel("How big")
            HStack(alignment: .top, spacing: 8) {
                ForEach(resizable ? LabSize.allCases : [.own]) { each in
                    choice(each.title, "About " + LabFormat.count(each.parameters(of: model)) + " numbers", selected: size == each) { lab.size = each }
                }
            }
            if !resizable {
                Text("This model's files don't say enough about its design to make it at another size.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
            }
            Text(size.note).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            Text(fit.line + ".").font(Tellurion.font(.caption))
                .foregroundColor(fit == .comfortable ? Tellurion.muted : (fit == .tight ? Tellurion.warn : Tellurion.danger))
            Text("It takes \((model.name as NSString).lastPathComponent)'s design and its way of splitting text into tokens, and nothing it learned. A model trained from nothing on a Mac learns the language and style of what it reads; it won't answer like one trained on the whole internet. To get a model that's useful for a task, Teach it is the way.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choice(_ title: String, _ note: String, selected: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(selected ? Tellurion.text : Tellurion.muted)
                Text(note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(selected ? Tellurion.raised : Tellurion.ink.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(selected ? Tellurion.gold.opacity(0.55) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). \(note)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: What's inside it

    private func structure(of model: LabModel) -> some View {
        let blocks = model.blocks
        let largest = max(blocks.map(\.total).max() ?? 1, 1)
        return LabPanel {
            TellurionSectionLabel("Inside \((model.name as NSString).lastPathComponent)")
            HStack(spacing: 12) {
                LabFigure(value: LabFormat.count(model.parameters), name: "Parameters")
                LabFigure(value: model.layers.map(String.init) ?? "–", name: "Layers")
                LabFigure(value: model.width.map(String.init) ?? "–", name: "Width")
                LabFigure(value: model.vocabulary.map { LabFormat.count($0) } ?? "–", name: "Vocabulary")
                LabFigure(value: model.bits.map { "\($0)-bit" } ?? "Full", name: "Weights")
            }
            Text("Read from the model's own files; its weights were never loaded. Text goes in at the top and comes out at the bottom.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                ForEach(blocks) { block in blockRow(block, largest: largest) }
            }
        }
    }

    private func blockRow(_ block: LabBlock, largest: Int) -> some View {
        let isOpen = open.contains(block.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if isOpen { open.remove(block.id) } else { open.insert(block.id) }
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundColor(Tellurion.dim)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                        Text(block.title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                        if block.times > 1 {
                            Text("× \(block.times)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.gold)
                        }
                        Spacer(minLength: 8)
                        Text(LabFormat.count(block.total)).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    }
                    Text(block.note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    // How much of the model this part is.
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Tellurion.text.opacity(0.06))
                            Capsule().fill(Tellurion.bronze.opacity(0.8))
                                .frame(width: max(3, geometry.size.width * CGFloat(block.total) / CGFloat(largest)))
                        }
                    }
                    .frame(height: 3)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(block.title)\(block.times > 1 ? ", repeated \(block.times) times" : ""), \(LabFormat.count(block.total)) numbers. \(block.note)")
            .accessibilityHint(isOpen ? "Hides its parts" : "Shows its parts")
            if isOpen {
                VStack(spacing: 4) {
                    ForEach(block.parts.prefix(60)) { part in
                        HStack(spacing: 10) {
                            Text(part.name).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(LabFormat.shape(part.shape)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                            Text(LabFormat.count(part.count)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                    if block.parts.count > 60 {
                        Text("and \(block.parts.count - 60) more").font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.ink.opacity(0.35)))
    }
}
#endif
