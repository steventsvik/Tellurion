#if os(macOS)
import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Step 2: the examples

struct LabExamplesPage: View {
    @ObservedObject var lab: ModelLab
    /// The folder of the tab the lab was opened from, for "my sessions here".
    let folder: String?
    @State private var pasting = false
    @State private var pasted = ""
    @State private var prompt = ""
    @State private var answer = ""

    var body: some View {
        let dataset = lab.dataset
        let blank = lab.way == .scratch
        VStack(alignment: .leading, spacing: 18) {
            if blank { reading(dataset) }
            LabPanel {
                TellurionSectionLabel(blank ? "Examples, if it should answer questions" : "What should it learn?")
                Text(blank ? "Optional. With examples among its reading it learns the form of a question and an answer, and can be asked things afterwards. Without them it carries on whatever text you start."
                     : "Each example is something a person might ask, and the answer you'd want. The model picks up what your answers have in common: a tone, a format, a way of doing a task.")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Add a File…") { pickFile() }
                        .help("JSON lines with conversations or prompt and completion pairs, or a CSV whose first two columns are the prompt and the answer")
                    Button("Paste…") { pasting = true }
                    if let folder {
                        Button("From My Sessions Here") { lab.importSessions(project: folder) }
                            .help("What you asked Claude Code in this project, with what it answered. Tool output is left out. Everything stays on this Mac.")
                    }
                    if lab.importing { ProgressView().controlSize(.small) }
                    Spacer()
                    if !dataset.examples.isEmpty {
                        Button("Clear All…") { confirmClear() }
                    }
                }
                if let note = lab.importNote, !blank {
                    Text(note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !dataset.examples.isEmpty, !blank {
                LabPanel {
                    HStack(spacing: 12) {
                        LabFigure(value: "\(dataset.examples.count)", name: "Examples")
                        LabFigure(value: "\(LabDataset.split(dataset.examples).held.count)", name: "Held back to check")
                        LabFigure(value: LabFormat.count(dataset.tokens), name: "Tokens, about")
                        LabFigure(value: LabFormat.count(dataset.longestTokens), name: "Longest")
                    }
                    if let problem = dataset.problem {
                        Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(dataset.notes, id: \.self) { note in
                        Text(note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            LabPanel {
                TellurionSectionLabel("Add one by hand")
                TextField("What someone asks", text: $prompt, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                    .font(Tellurion.font(.label))
                TextField("The answer you'd want", text: $answer, axis: .vertical).lineLimit(2...8).textFieldStyle(.roundedBorder)
                    .font(Tellurion.font(.label))
                HStack {
                    Spacer()
                    Button("Add") {
                        lab.add(prompt: prompt, answer: answer)
                        prompt = ""
                        answer = ""
                    }
                    .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if !dataset.examples.isEmpty { list(dataset) }
            HStack {
                Spacer()
                Button("Next: Train") { lab.page = .train }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled((blank ? dataset.readingProblem : dataset.problem) != nil)
            }
        }
        .sheet(isPresented: $pasting) { pasteSheet }
    }

    // MARK: What a blank model reads

    private func reading(_ dataset: LabDataset) -> some View {
        LabPanel {
            TellurionSectionLabel("What should it read?")
            Text("A blank model learns by reading: point it at text files or a whole folder (notes, books, documents, code). The more the better; it has nothing else to go on. Everything stays on this Mac.")
                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Add Text or a Folder…") { pickText() }
                    .buttonStyle(TellurionButtonStyle(prominent: dataset.texts.isEmpty))
                    .help("Text files, or folders of them. Pictures, archives and other files that aren't text are passed over, and so are files that look like secrets (.env, keys).")
                if lab.importing { ProgressView().controlSize(.small) }
                Spacer()
            }
            if let note = lab.importNote {
                Text(note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(dataset.texts) { source in
                HStack(spacing: 10) {
                    Image(systemName: source.files == 1 ? "doc.text" : "folder").foregroundColor(Tellurion.muted).frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                        Text(source.path).font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Text("\(LabFormat.size(Int64(source.bytes))) · \(source.files) file\(source.files == 1 ? "" : "s")")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    Button {
                        lab.remove(source)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(Tellurion.dim)
                    }
                    .buttonStyle(.plain)
                    .help("Leave this out. The files aren't touched.")
                    .accessibilityLabel("Leave \(source.name) out")
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.ink.opacity(0.35)))
            }
            if !dataset.texts.isEmpty || !dataset.examples.isEmpty {
                HStack(spacing: 12) {
                    LabFigure(value: LabFormat.size(Int64(dataset.textBytes)), name: "Text")
                    LabFigure(value: "\(dataset.texts.reduce(0) { $0 + $1.files })", name: "Files")
                    LabFigure(value: "\(dataset.examples.count)", name: "Examples")
                    LabFigure(value: LabFormat.count(dataset.readingTokens), name: "Tokens, about")
                }
                if let problem = dataset.readingProblem {
                    Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(dataset.readingNotes, id: \.self) { note in
                    Text(note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                }
                if dataset.textBytes > LabTextReader.most {
                    Text("A run reads the first \(LabFormat.size(Int64(LabTextReader.most))) of it.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                }
            }
        }
    }

    private func pickText() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose text files, or folders of them, for the model to read"
        if panel.runModal() == .OK, !panel.urls.isEmpty { lab.importText(panel.urls) }
    }

    private func list(_ dataset: LabDataset) -> some View {
        LabPanel {
            TellurionSectionLabel(dataset.examples.count > 100 ? "The first 100" : "Your examples")
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(dataset.examples.prefix(100)) { example in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(example.prompt).font(Tellurion.font(.label)).foregroundColor(Tellurion.text).lineLimit(2)
                            Text(example.answer).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(3)
                        }
                        Spacer(minLength: 8)
                        Button {
                            lab.remove(example)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(Tellurion.dim)
                        }
                        .buttonStyle(.plain)
                        .help("Remove this example")
                        .accessibilityLabel("Remove this example")
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.ink.opacity(0.35)))
                }
            }
        }
    }

    private var pasteSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paste examples").font(Tellurion.font(.heading, weight: .semibold))
            Text("Put a blank line between examples: the first line is what's asked, the rest is the answer. Or one per line, as “asked => answer”. JSON lines work too.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $pasted)
                .font(Tellurion.font(.label))
                .frame(minHeight: 260)
                .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
            HStack {
                Spacer()
                Button("Cancel") { pasting = false }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    lab.importPasted(pasted)
                    pasted = ""
                    pasting = false
                }
                .buttonStyle(TellurionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .tellurionWindow()
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["jsonl", "json", "csv", "tsv", "txt"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Add"
        if panel.runModal() == .OK, let url = panel.url { lab.importFile(url) }
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "Remove all \(lab.dataset.examples.count) examples?"
        alert.informativeText = "Files they came from aren't touched. Runs already made keep the examples they trained on."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { lab.clearExamples() }
    }
}

// MARK: - Step 3: training

struct LabTrainPage: View {
    @ObservedObject var lab: ModelLab

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let run = lab.run, run.isActive || lab.runs.first?.id != run.id || run.step > 0 || run.state == .failed {
                progress(run)
            }
            if lab.run?.isActive != true { plan }
        }
    }

    // MARK: Before a run

    private var plan: some View {
        let settings = lab.settings
        return VStack(alignment: .leading, spacing: 18) {
            LabPanel {
                TellurionSectionLabel("How hard to train")
                HStack(spacing: 8) {
                    ForEach(LabPreset.allCases) { preset in presetCard(preset) }
                }
                Text(lab.way == .scratch ? lab.preset.scratchNote : lab.preset.note).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                if lab.preset == .custom { custom } else { summary(settings) }
            }
            LabPanel {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(lab.cannotStart ?? "Ready to train").font(Tellurion.font(.body, weight: .semibold))
                            .foregroundColor(lab.cannotStart == nil ? Tellurion.text : Tellurion.warn)
                        if let model = lab.model, lab.cannotStart == nil {
                            Text(lab.way == .scratch
                                 ? "A blank \(lab.blankSize.title.lowercased()) model of \((model.name as NSString).lastPathComponent)'s design, about \(LabFormat.count(lab.blankSize.parameters(of: model))) numbers, reading about \(LabFormat.count(lab.dataset.readingTokens)) tokens for \(settings.steps) steps. \(lab.fit(of: model).line). Everything stays on this Mac."
                                 : "\((model.name as NSString).lastPathComponent) on \(lab.dataset.examples.count) examples, \(settings.steps) steps. \(LabFit.of(modelBytes: model.bytes).line). Everything stays on this Mac.")
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("Start Training") { lab.start() }
                        .buttonStyle(TellurionButtonStyle(prominent: true))
                        .disabled(lab.cannotStart != nil)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func presetCard(_ preset: LabPreset) -> some View {
        let selected = lab.preset == preset
        return Button {
            // Your own starts from what the last preset worked out, not from nothing.
            if preset == .custom, lab.preset != .custom { lab.custom = lab.settings }
            lab.preset = preset
        } label: {
            Text(preset.title)
                .font(Tellurion.font(.label, weight: .semibold))
                .foregroundColor(selected ? Tellurion.text : Tellurion.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(selected ? Tellurion.raised : Tellurion.ink.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(selected ? Tellurion.gold.opacity(0.55) : .clear, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summary(_ settings: LabSettings) -> some View {
        HStack(spacing: 12) {
            LabFigure(value: "\(settings.steps)", name: "Steps")
            if lab.way == .scratch {
                LabFigure(value: "\(settings.length)", name: "Tokens a piece")
            } else {
                LabFigure(value: settings.layers < 0 ? "All" : "\(settings.layers)", name: "Layers learning")
                LabFigure(value: "\(settings.rank)", name: "Adapter size")
            }
            LabFigure(value: Self.rate(settings.rate), name: "Learning rate")
            LabFigure(value: "\(settings.batch)", name: "At a time")
        }
    }

    private var custom: some View {
        let blank = lab.way == .scratch
        return Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            row("Steps", "How many times it adjusts itself. More isn't always better: past a point it memorises.") {
                Stepper("\(lab.custom.steps)", value: $lab.custom.steps, in: 10...20_000, step: 50)
            }
            if !blank {
                row("Layers learning", "Counted from the model's last layer. Fewer is faster and uses less memory.") {
                    Stepper(lab.custom.layers < 0 ? "All" : "\(lab.custom.layers)", value: $lab.custom.layers, in: -1...256)
                }
                row("Adapter size", "How much is added to each layer. Bigger can learn more, and takes more memory.") {
                    Picker("", selection: $lab.custom.rank) {
                        ForEach([4, 8, 16, 32, 64], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .labelsHidden().frame(width: 90)
                }
            }
            row("Learning rate", blank ? "The biggest adjustment it makes; it starts smaller and ends smaller. Too high and the error jumps about."
                : "How big each adjustment is. Too high and it gets worse instead of better.") {
                Picker("", selection: $lab.custom.rate) {
                    ForEach(Self.rates(blank: blank, with: lab.custom.rate), id: \.self) { Text(Self.rate($0)).tag($0) }
                }
                .labelsHidden().frame(width: 110)
            }
            row("At a time", "Examples looked at per step. More is smoother and needs more memory.") {
                Stepper("\(lab.custom.batch)", value: $lab.custom.batch, in: 1...32)
            }
            row(blank ? "Tokens a piece" : "Longest example", blank ? "How much it reads in one go. Longer lets it follow a thought further, and needs more memory."
                : "In tokens. Longer ones are cut off here.") {
                Picker("", selection: $lab.custom.length) {
                    ForEach([256, 512, 1024, 2048, 4096], id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden().frame(width: 110)
            }
            if !blank {
                row("Learn from", "Answers only is right for nearly everything: the model isn't taught to repeat your questions.") {
                    Picker("", selection: $lab.custom.answersOnly) {
                        Text("Answers only").tag(true)
                        Text("Questions too").tag(false)
                    }
                    .labelsHidden().frame(width: 150)
                }
            }
        }
        .font(Tellurion.font(.label))
    }

    private func row<Control: View>(_ name: String, _ note: String, @ViewBuilder control: () -> Control) -> some View {
        GridRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(Tellurion.font(.label, weight: .semibold))
                Text(note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
            }
            control().gridColumnAlignment(.trailing)
        }
    }

    /// The learning rates on offer: a blank model takes bigger steps than one being taught.
    /// The one in use is always among them, so the picker never shows a blank.
    static func rates(blank: Bool, with current: Double) -> [Double] {
        let usual = blank ? [1e-4, 2e-4, 3e-4, 6e-4, 1e-3, 2e-3] : [1e-5, 2e-5, 5e-5, 1e-4, 2e-4, 5e-4]
        return usual.contains(current) ? usual : (usual + [current]).sorted()
    }

    static func rate(_ value: Double) -> String {
        let text = String(format: "%.0e", value)
        return text.replacingOccurrences(of: "e-0", with: "e-")
    }

    // MARK: A run

    private func progress(_ run: LabRun) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            LabPanel {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(run.name).font(Tellurion.font(.heading, weight: .semibold)).lineLimit(1)
                    Text(Self.status(of: run)).font(Tellurion.font(.label)).foregroundColor(ModelLabViewColors.color(of: run.state))
                    Spacer(minLength: 8)
                    controls(run)
                }
                ProgressView(value: run.fraction)
                    .tint(run.state == .paused ? Tellurion.warn : Tellurion.gold)
                    .accessibilityLabel("Training progress")
                    .accessibilityValue("\(Int(run.fraction * 100)) percent")
                HStack(spacing: 12) {
                    LabFigure(value: "\(run.step) / \(run.settings.steps)", name: "Step")
                    LabFigure(value: run.remaining.map(LabFormat.time) ?? (run.isActive ? "…" : LabFormat.time(run.seconds)),
                              name: run.isActive ? "Left" : "Took")
                    LabFigure(value: run.points.last.map { String(format: "%.3f", $0.loss) } ?? "–", name: "Error now")
                    LabFigure(value: run.tokensPerSecond > 0 ? LabFormat.count(Int(run.tokensPerSecond)) : "–", name: "Tokens a second")
                    LabFigure(value: run.memory > 0 ? String(format: "%.1f GB", run.memory) : "–", name: "Memory, at most")
                }
                if let problem = run.problem {
                    Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            LabPanel {
                TellurionSectionLabel("How wrong it is, step by step")
                if run.points.isEmpty {
                    Text(run.phase ?? "Waiting for the first steps").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    LabChart(run: run).frame(height: 240)
                    HStack(spacing: 16) {
                        legend(Tellurion.gold, run.scratch == nil ? "On what it's training on" : "On what it's reading")
                        legend(Tellurion.live, run.scratch == nil ? "On examples held back" : "On text held back")
                        Spacer()
                    }
                }
                if let verdict = run.verdict, !run.isActive || run.isMemorising {
                    Text(verdict).font(Tellurion.font(.label)).foregroundColor(run.isMemorising ? Tellurion.warn : Tellurion.text)
                        .fixedSize(horizontal: false, vertical: true)
                } else if run.isActive, !run.points.isEmpty {
                    Text("Lower is better. The line should fall and then level off; the dots are checks against examples it never trains on.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                }
                if run.trainable > 0, run.parameters > 0 {
                    Text(run.scratch == nil ? "Learning \(LabFormat.count(run.trainable)) new numbers beside the model's own; the model itself isn't changed."
                         : "A new model of \(LabFormat.count(run.parameters)) numbers, every one of them learned from nothing. It starts near \(String(format: "%.0f", run.checks.first?.loss ?? 12)): pure guessing.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                }
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
    }

    @ViewBuilder
    private func controls(_ run: LabRun) -> some View {
        switch run.state {
        case .running:
            Button("Pause") { lab.pause() }.help("Freezes it where it is and frees the processor; memory stays in use")
            Button("Stop") { lab.stop() }.help("Ends the run. What it learned up to its last checkpoint is kept.")
        case .paused:
            Button("Resume") { lab.resume() }.buttonStyle(TellurionButtonStyle(prominent: true))
            Button("Stop") { lab.stop() }
        case .starting:
            Button("Stop") { lab.stop() }
        case .stopped, .failed:
            if LabStore.checkpoint(of: run.id) != nil, run.saved < run.settings.steps, !lab.isTraining {
                Button("Carry On") { lab.carryOn() }.help("Picks up from its last checkpoint, at step \(run.saved)")
            }
            if run.hasResult { Button("Try It") { lab.page = .result } }
        case .done:
            Button("Try It") { lab.page = .result }.buttonStyle(TellurionButtonStyle(prominent: true))
        }
    }

    static func status(of run: LabRun) -> String {
        switch run.state {
        case .starting: return run.phase ?? "Starting"
        case .running: return "Training"
        case .paused: return "Paused"
        case .stopped: return "Stopped"
        case .done: return "Finished"
        case .failed: return "Didn't finish"
        }
    }
}

/// The colours of a run's states, shared by the rail and the pages.
enum ModelLabViewColors {
    static func color(of state: LabRun.State) -> Color {
        switch state {
        case .starting, .running: return Tellurion.live
        case .paused: return Tellurion.warn
        case .done: return Tellurion.gold
        case .stopped: return Tellurion.muted
        case .failed: return Tellurion.danger
        }
    }
}

/// A run's error over its steps. Drawn only when a new point arrives: nothing here animates
/// by itself.
struct LabChart: View {
    let run: LabRun

    var body: some View {
        Chart {
            ForEach(run.points) { point in
                LineMark(x: .value("Step", point.step), y: .value("Error", point.loss), series: .value("Kind", "train"))
                    .foregroundStyle(Tellurion.gold)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
            }
            ForEach(run.checks) { point in
                LineMark(x: .value("Step", point.step), y: .value("Error", point.loss), series: .value("Kind", "check"))
                    .foregroundStyle(Tellurion.live.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                PointMark(x: .value("Step", point.step), y: .value("Error", point.loss))
                    .foregroundStyle(Tellurion.live)
                    .symbolSize(28)
            }
        }
        .chartXScale(domain: 0...max(run.settings.steps, 1))
        .chartYScale(domain: 0...Self.top(run))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine().foregroundStyle(Tellurion.text.opacity(0.06))
                AxisValueLabel().font(Tellurion.font(.micro)).foregroundStyle(Tellurion.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Tellurion.text.opacity(0.06))
                AxisValueLabel().font(Tellurion.font(.micro)).foregroundStyle(Tellurion.dim)
            }
        }
        .accessibilityLabel("Error over training steps")
        .accessibilityValue(Self.spoken(run))
    }

    /// The top of the chart: the highest point, with a little room, so one early spike
    /// doesn't flatten everything after it into the floor.
    static func top(_ run: LabRun) -> Double {
        let values = (run.points + run.checks).map(\.loss).sorted()
        guard let highest = values.last else { return 1 }
        // The first check is before any training and is often far above the rest.
        let typical = values.count > 6 ? values[values.count * 9 / 10] : highest
        return max(min(highest, typical * 2.5) * 1.08, 0.01)
    }

    static func spoken(_ run: LabRun) -> String {
        guard let first = run.points.first, let last = run.points.last else { return "No steps yet" }
        return String(format: "From %.2f at step %d to %.2f at step %d", first.loss, first.step, last.loss, last.step)
    }
}

// MARK: - Step 4: trying it

struct LabResultPage: View {
    @ObservedObject var lab: ModelLab

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let run = lab.run, run.hasResult {
                LabPanel {
                    HStack(alignment: .firstTextBaseline) {
                        Text(run.name).font(Tellurion.font(.heading, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        if run.scratch?.raw != true {
                            Button("Chat in a Tab") { lab.chat() }
                                .help("Opens a terminal tab chatting with the trained model")
                        }
                        Button("Show Its Files") { lab.revealResult() }
                            .help(run.scratch == nil ? "The adapter: what it learned, to use with \((run.model as NSString).lastPathComponent) in any MLX tool"
                                  : "The model it made: a whole model in MLX's format, to use in any MLX tool")
                    }
                    if let verdict = run.verdict {
                        Text(verdict).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if run.scratch != nil {
                    Text("It's in the Model step's list too, as “Yours · \(run.name)”: choose it there to teach it examples, or to have it read more.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
                }
                LabPanel {
                    TellurionSectionLabel(run.scratch == nil ? "Ask both the same thing" : (run.scratch?.raw == true ? "Start it off" : "Ask it"))
                    HStack(spacing: 8) {
                        TextField(run.scratch == nil ? "Something like your examples, but not one of them"
                                  : (run.scratch?.raw == true ? "The first few words; it carries on from there" : "Something like your examples"), text: $lab.question)
                            .textFieldStyle(.roundedBorder).font(Tellurion.font(.label))
                            .onSubmit { lab.ask() }
                        if lab.answering != nil {
                            Button("Stop") { lab.stopAnswering() }
                        } else {
                            Button(run.scratch?.raw == true ? "Carry On" : "Ask") { lab.ask() }
                                .buttonStyle(TellurionButtonStyle(prominent: true))
                                .disabled(lab.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || lab.isTraining)
                        }
                    }
                    if lab.isTraining {
                        Text("A run is training; asking waits until it's done so the two don't fight over memory.")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                    }
                    if let problem = lab.answerProblem {
                        Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                    }
                    if run.scratch != nil {
                        answer("Yours", "Made from nothing, from what you gave it", lab.after, writing: lab.answering == "after", waiting: false)
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            answer("Before", (run.model as NSString).lastPathComponent, lab.before, writing: lab.answering == "before",
                                   waiting: false)
                            answer("After", "Trained on your examples", lab.after, writing: lab.answering == "after",
                                   waiting: lab.answering == "before")
                        }
                    }
                }
            } else {
                LabPanel {
                    Text("Nothing to try yet").font(Tellurion.font(.heading, weight: .semibold))
                    Text("When a run finishes, you ask the original model and the trained one the same question here and see the difference side by side.")
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Go to Train") { lab.page = .train }
                }
            }
        }
    }

    private func answer(_ title: String, _ note: String, _ text: String, writing: Bool, waiting: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title.uppercased()).font(Tellurion.font(.micro, weight: .semibold)).kerning(1.1)
                    .foregroundColor(title == "Before" ? Tellurion.muted : Tellurion.gold)
                Text(note).font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim).lineLimit(1)
                Spacer(minLength: 0)
                if writing { ProgressView().controlSize(.small) }
            }
            ScrollView {
                Text(text.isEmpty ? (writing ? "Loading the model…" : (waiting ? "Next" : " ")) : text)
                    .font(Tellurion.font(.label))
                    .foregroundColor(text.isEmpty ? Tellurion.dim : Tellurion.text)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
            }
            .frame(height: 220)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.ink.opacity(0.35)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(text.isEmpty ? "no answer yet" : text)")
    }
}
#endif
