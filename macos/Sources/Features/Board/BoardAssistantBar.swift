#if os(macOS)
import AppKit
import SwiftUI

/// The bar at the bottom of a board: tell the board's agent what you want, @mention a tile to
/// talk to its agent directly, or hold Space to speak. Quick actions sit above it, and its
/// answer (and anything waiting for you to confirm) above those.
struct BoardAssistantBar: View {
    let controller: BoardController
    @ObservedObject var assistant: BoardAssistant
    @ObservedObject var model: BoardModel
    @StateObject private var dictation = OrchestratorDictation()
    @State private var text = ""
    @State private var expanded = false
    @State private var showReply = true
    @State private var hint = Self.hints.randomElement() ?? ""
    /// What was typed before dictation started; the words are added after it.
    @State private var spokenAfter: String?
    @AppStorage("BoardAssistantCollapsed") private var collapsed = false
    @AppStorage("BoardAssistantHintsOff") private var hintsOff = false

    static let hints = [
        "start 3 Claude agents, one per kanban card",
        "sketch the backend: API, queue, workers, Postgres",
        "make a kanban for this week's work",
        "set up a writer and a reviewer for the login page",
        "pause every agent",
        "show where the agents are working",
        "tidy the board by project",
    ]

    var body: some View {
        VStack(spacing: 9) {
            if collapsed {
                Spacer(minLength: 0)
                collapsedPill
            } else {
                if expanded {
                    conversation
                } else if showReply, let reply = latest {
                    replyBubble(reply)
                }
                if let pending = assistant.pending { confirmation(pending) }
                if !hintsOff, assistant.messages.isEmpty, !assistant.busy, assistant.pending == nil { hintView }
                chips
                inputBar
                handle
            }
        }
        // Never wider than the board: it shrinks (chips drop out) rather than widen the window.
        .frame(minWidth: 0, maxWidth: 680)
        .padding(.horizontal, 24)
        .padding(.bottom, collapsed ? 14 : 6)
        .background(focusShortcut)
        // The canvas keeps what it zooms to or reveals above the bar, whatever it's showing.
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { report(height: proxy.size.height) }
                .onChange(of: proxy.size.height) { report(height: $0) }
                .onChange(of: collapsed) { _ in report(height: proxy.size.height) }
        })
        .onAppear { assistant.lookUp() }
        .onChange(of: assistant.messages.count) { _ in showReply = true }
        .onDisappear {
            dictation.stop()
            controller.assistantBarHeight = 0
        }
    }

    /// The collapsed pill is small and in the middle: nothing worth keeping clear of.
    private func report(height: CGFloat) {
        controller.assistantBarHeight = collapsed ? 0 : height
    }

    // MARK: Parts

    /// ⌘L: type to the board's agent.
    private var focusShortcut: some View {
        Button("") { focusField() }
            .keyboardShortcut("l", modifiers: .command)
            .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func focusField() {
        if collapsed { collapsed = false }
        DispatchQueue.main.async {
            guard let field = controller.assistantField else { return }
            field.window?.makeFirstResponder(field)
        }
    }

    private var collapsedPill: some View {
        Button(action: focusField) {
            HStack(spacing: 8) {
                OrchestratorOrb(busy: assistant.busy, listening: dictation.listening).frame(width: 18, height: 18)
                Text("Ask the board").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                Text("⌘L").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Tellurion.panel.opacity(0.96)))
            .overlay(Capsule().strokeBorder(Tellurion.lineStrong))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Show the board's agent (⌘L)")
    }

    private var handle: some View {
        Button { collapsed = true; expanded = false } label: {
            Capsule().fill(Tellurion.lineStrong).frame(width: 46, height: 5)
                .frame(width: 80, height: 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Hide the board's agent (⌘L shows it)")
        .accessibilityLabel("Hide the board's agent")
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            OrchestratorOrb(busy: assistant.busy, listening: dictation.listening)
                .frame(width: 30, height: 30)
                .help(assistant.engine.map { "The board's agent runs \($0.title)" } ?? "")
            OrchestratorCommandField(text: $text, placeholder: placeholder, controller: controller,
                                onSubmit: submit, onRecall: recall, onHold: { $0 ? startDictation() : dictation.stop() })
                .frame(height: 22)
            if dictation.listening {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 6, height: 6)
                    Text("listening").font(Tellurion.font(.caption, weight: .medium)).foregroundColor(.red)
                    BoardWaveform(levels: dictation.levels).frame(width: 56, height: 18)
                }
                .transition(.opacity)
            }
            iconButton(expanded ? "chevron.down" : "chevron.up", expanded ? "Hide the conversation" : "Show the conversation") {
                expanded.toggle()
            }
            if assistant.busy {
                iconButton("stop.fill", "Stop", filled: true) { assistant.stop() }
            } else {
                iconButton("arrow.up", "Send (Return)", filled: !text.trimmingCharacters(in: .whitespaces).isEmpty) { submit() }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            iconButton(dictation.listening ? "mic.fill" : "mic", dictation.listening ? "Stop listening" : "Speak (or hold Space)",
                       tint: dictation.listening ? Tellurion.core : nil) {
                if dictation.listening { dictation.stop() } else { startDictation() }
            }
        }
        .padding(.leading, 10).padding(.trailing, 8)
        .frame(height: 50)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous).fill(Tellurion.panel.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.sheet, style: .continuous)
            .strokeBorder(dictation.listening ? Tellurion.core.opacity(0.7) : Tellurion.lineStrong, lineWidth: dictation.listening ? 1.5 : 1))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private var placeholder: String {
        if dictation.listening { return "Listening…" }
        if assistant.engines?.isEmpty == true { return "@ to direct an agent · install Claude Code or Codex to ask the board" }
        return "Ask the board · hold Space to speak · @ to direct an agent"
    }

    private func iconButton(_ symbol: String, _ help: String, filled: Bool = false, tint: Color? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                .foregroundColor(filled ? Tellurion.ink : (tint ?? Tellurion.muted))
                .frame(width: 30, height: 30)
                .background(Circle().fill(filled ? Tellurion.gold : Tellurion.raised))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            chipRow(full: true)
            chipRow(full: false)
            EmptyView()
        }
    }

    private func chipRow(full: Bool) -> some View {
        HStack(spacing: 7) {
            chip("New terminal", 0) { controller.addTile() }
            chip("Spawn 4", 1) { controller.spawnFour() }
            chip("Group", 3) {
                model.groupComposerPreset = nil
                model.showGroupComposer = true
            }
            .popover(isPresented: $model.showGroupComposer, arrowEdge: .bottom) {
                BoardGroupComposer(controller: controller, preset: model.groupComposerPreset) {
                    model.showGroupComposer = false
                }
            }
            presetsChip
            chip("Orchestrator", 6) { model.showOrchestratorComposer = true }
            if full { chip("Sketch", 2) { controller.addSketch() } }
            if !model.surfaces.isEmpty {
                if model.paused.isEmpty {
                    chip("Pause all", 4) { controller.setPaused(true) }
                } else {
                    chip("Resume all", 4) { controller.setPaused(false) }
                }
            }
            if full { chip("Agent Map", 5) { controller.showAgentMap() } }
        }
        .fixedSize()
    }

    /// Saved groups to start again: spawn one, edit it in the composer, or delete it.
    private var presetsChip: some View {
        chip("Presets", 8) { controller.showPresetsMenu() }
    }

    private func chip(_ title: String, _ color: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Tellurion.panel.opacity(0.95)))
                .overlay(Capsule().strokeBorder(BoardProjects.color(color).opacity(0.75), lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var hintView: some View {
        HStack(spacing: 6) {
            Button {
                text = hint
                focusField()
            } label: {
                (Text("Try ").foregroundColor(Tellurion.muted) + Text("“\(hint)”").foregroundColor(Tellurion.text).bold())
                    .font(Tellurion.font(.label))
            }
            .buttonStyle(.plain)
            .help("Use this")
            Button { hintsOff = true } label: {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundColor(Tellurion.dim)
            }
            .buttonStyle(.plain)
            .help("Don't show suggestions")
            .accessibilityLabel("Don't show suggestions")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Capsule().fill(Tellurion.panel.opacity(0.9)))
        .overlay(Capsule().strokeBorder(Tellurion.line))
    }

    /// The answer to show: what it's working on, or its last reply.
    private var latest: BoardAssistant.Message? {
        if assistant.busy { return nil }
        return assistant.messages.last { $0.role != .user || !$0.done.isEmpty }
    }

    private func replyBubble(_ message: BoardAssistant.Message) -> some View {
        HStack(alignment: .top, spacing: 10) {
            messageBody(message)
            Spacer(minLength: 0)
            Button { showReply = false } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(Tellurion.dim)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .help("Hide")
            .accessibilityLabel("Hide the answer")
        }
        .padding(12)
        .frame(maxWidth: 560, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line))
    }

    @ViewBuilder
    private func messageBody(_ message: BoardAssistant.Message) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !message.text.isEmpty {
                Text(message.text).font(Tellurion.font(.body, weight: message.role == .user ? .semibold : .regular))
                    .foregroundColor(message.role == .error ? Tellurion.danger : Tellurion.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(message.done.enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "checkmark").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            }
        }
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Board agent").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                if let engines = assistant.engines, engines.count > 1 {
                    Picker("", selection: Binding(get: { assistant.engine ?? .claude }, set: { assistant.engine = $0 })) {
                        ForEach(engines) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .help("Which agent answers")
                } else if let engine = assistant.engine {
                    Text(engine.title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                }
                Spacer()
                Button("New Conversation") { assistant.reset() }
                    .buttonStyle(TellurionButtonStyle())
                    .disabled(assistant.messages.isEmpty && !assistant.busy)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if assistant.messages.isEmpty {
                            Text("Ask for agents, cards, sketches or a whole workflow, and the board sets it up. Start with @ and a tile's name to talk to its agent instead.")
                                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                        }
                        ForEach(assistant.messages) { message in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: message.role == .user ? "person.fill" : "sparkle")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(message.role == .user ? Tellurion.muted : Tellurion.core)
                                    .frame(width: 14, height: 16)
                                messageBody(message)
                            }
                            .id(message.id)
                        }
                        if assistant.busy {
                            Text("Working on it…").font(Tellurion.font(.label)).foregroundColor(Tellurion.dim).id("busy")
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 300)
                .onAppear { proxy.scrollTo(assistant.messages.last?.id) }
                .onChange(of: assistant.messages.count) { _ in
                    withAnimation(Motion.quick) { proxy.scrollTo(assistant.messages.last?.id, anchor: .bottom) }
                }
            }
        }
        .frame(maxWidth: 620)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel.opacity(0.98)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line))
    }

    private func confirmation(_ pending: BoardAssistant.Pending) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pending.lines.count == 1 ? "Is this OK?" : "Are these OK?")
                .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
            ForEach(Array(pending.lines.enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "arrow.turn.down.right").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { assistant.cancel() }
                    .buttonStyle(TellurionButtonStyle())
                Button("Do It") { assistant.confirm() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
            }
        }
        .padding(12)
        .frame(maxWidth: 560, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel.opacity(0.98)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.warn.opacity(0.6)))
    }

    // MARK: Doing

    private func submit() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !assistant.busy else { return }
        dictation.cancel()
        text = ""
        assistant.send(message)
        hint = Self.hints.randomElement() ?? hint
    }

    /// ↑ in an empty bar: what you last asked.
    private func recall() {
        guard text.isEmpty, let last = assistant.messages.last(where: { $0.role == .user }) else { return }
        text = last.text
    }

    private func startDictation() {
        guard !dictation.listening else { return }
        spokenAfter = text
        var written = text
        dictation.start(update: { words in
            // The last words arrive after stopping; they don't replace what was typed since.
            guard dictation.listening || text == written else { return }
            let before = spokenAfter ?? ""
            text = before.isEmpty ? words : before + " " + words
            written = text
        }, failed: { reason in
            assistant.record(reason)
            showReply = true
        })
    }
}

// MARK: - The waveform

/// The microphone's loudness while dictating: thin bars, newest on the right.
struct BoardWaveform: View {
    let levels: [CGFloat]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule().fill(Color.red.opacity(0.85))
                    .frame(width: 1.5, height: max(2, levels[index] * 18))
            }
        }
        .animation(.linear(duration: 0.05), value: levels)
    }
}

extension BoardController {
    /// The board's fields edit with their own editor (see BoardFieldEditor), so a picture
    /// pasted into an orchestrator's command attaches to it.
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        (client as? BoardAssistantTextField)?.editor
    }
}
#endif
