#if os(macOS)
import AppKit
import SwiftUI

/// The sessions waiting on the user, gathered at the top of the sidebar whichever tab or
/// project they are in: each says what it asks and can be answered or opened from here.
struct NeedsYouSection: View {
    let owner: BaseTerminalController

    @State private var items: [Item] = []
    @ObservedObject private var control = AgentControl.shared
    @ObservedObject private var setups = ProjectSetupApprovals.shared
    @ObservedObject private var decepticon = DecepticonNeeds.shared
    @ObservedObject private var settings = TellurionSettings.shared

    struct Item: Identifiable, Equatable {
        let id: ObjectIdentifier
        let agent: String
        let project: String
        let asks: String
        let permission: Bool
        let surface: Weak<Ghostty.SurfaceView>
        let controller: Weak<BaseTerminalController>

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.agent == rhs.agent && lhs.project == rhs.project
                && lhs.asks == rhs.asks && lhs.permission == rhs.permission
        }
    }

    var body: some View {
        // Only when it waits for an answer: a Decepticon that is merely running needs nothing.
        let decepticonCount = settings.isOn(.decepticon) ? decepticon.count : 0
        let count = items.count + control.notes.count + control.questions.count + setups.pending.count + decepticonCount
        VStack(alignment: .leading, spacing: 6) {
            if count > 0 {
                TellurionSectionLabel("Needs you") {
                    Text("\(count)").font(Tellurion.mono(.caption)).foregroundColor(Tellurion.gold)
                }
                .padding(.horizontal, 6)
                if decepticonCount > 0 {
                    Button {
                        DecepticonWorkspace.shared.trigger(page: .overview)
                        DecepticonWindow.show()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "shield.lefthalf.filled")
                                .foregroundColor(Tellurion.gold)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(decepticonCount == 1 ? "Decepticon asks before an action" : "Decepticon asks before \(decepticonCount) actions")
                                    .font(Tellurion.font(.label, weight: .semibold))
                                    .foregroundColor(Tellurion.text)
                                Text("Allow or deny it. Without an answer it is refused.")
                                    .font(Tellurion.font(.caption))
                                    .foregroundColor(Tellurion.muted)
                            }
                            Spacer()
                            Text("Open").font(Tellurion.font(.caption)).foregroundColor(Tellurion.gold)
                        }
                        .padding(10)
                        .tellurionPanel(fill: Tellurion.raised)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(items) { item in
                    NeedsYouCard(item: item)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                // A project's setup command, before it has ever run.
                ForEach(setups.pending) { ask in
                    ProjectSetupCard(ask: ask)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                // What agents asked with `tellurion ask`: pick an answer and they carry on.
                ForEach(control.questions) { question in
                    AgentQuestionCard(question: question)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                // What agents left for you with `tellurion note`.
                ForEach(control.notes) { note in
                    AgentNoteCard(note: note) { control.dismiss(note) }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, count == 0 ? 0 : 12)
        .animation(Motion.settle, value: items)
        .animation(Motion.settle, value: control.notes)
        .animation(Motion.settle, value: control.questions)
        .animation(Motion.settle, value: setups.pending)
        .onAppear(perform: update)
        .onReceive(VerticalTabsTicker.shared.publisher) {
            guard TestHooks.drawsHidden || owner.window?.occlusionState.contains(.visible) == true else { return }
            update()
        }
    }

    private func update() {
        let next = Self.waiting()
        if next != items { items = next }
    }

    /// Every open session whose agent waits for permission or for an answer, oldest first.
    static func waiting() -> [Item] {
        var found: [(Date, Item)] = []
        // Tabs and boards alike: an agent in a tile waits as one in a tab does.
        let controllers: [BaseTerminalController] = VerticalTabsProjects.openControllers + BoardController.all
        for controller in controllers {
            for surface in controller.surfaceTree {
                guard let info = VerticalTabsAgents.shared.info(for: surface),
                      info.activity == .needsPermission || info.activity == .needsInput else { continue }
                let folder = surface.pwd.map { ProjectPath.displayName(LocalhostProject(folder: $0).root) } ?? "Terminal"
                let asks = info.detail.flatMap { $0.isEmpty ? nil : $0 }
                    ?? (info.activity == .needsPermission ? "Asking for permission" : "Asking a question")
                found.append((info.since, Item(
                    id: ObjectIdentifier(surface), agent: info.name, project: folder, asks: asks,
                    permission: info.activity == .needsPermission,
                    surface: Weak(surface), controller: Weak(controller))))
            }
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

/// A question an agent asked, with its answers as buttons.
private struct AgentQuestionCard: View {
    let question: AgentQuestion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Tellurion.gold)
                Text(question.agent)
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                    .lineLimit(1)
                Text(question.project)
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Button {
                    AgentControl.shared.dismiss(question)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(Tellurion.muted)
                }
                .buttonStyle(.plain)
                .help("Dismiss without answering")
                .accessibilityLabel("Dismiss without answering")
            }
            Text(question.text)
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.text)
                .lineLimit(8)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(question.options, id: \.self) { option in
                    Button {
                        AgentControl.shared.answer(question, with: option)
                    } label: {
                        Text(option).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(TellurionButtonStyle())
                }
            }
        }
        .padding(10)
        .background(shape.fill(Tellurion.raised))
        .overlay(shape.strokeBorder(Tellurion.gold.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(question.agent) in \(question.project) asks: \(question.text)")
    }
}

/// A note an agent left: who, where, what it says, and a way to put it away.
private struct AgentNoteCard: View {
    let note: AgentNote
    let dismiss: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "note.text")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Tellurion.muted)
                Text(note.agent)
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                    .lineLimit(1)
                Text(note.project)
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            Text(note.text)
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.text.opacity(0.9))
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if note.surface.value != nil {
                    Button("Open", action: open).buttonStyle(TellurionButtonStyle()).help("Go to the session that left it")
                }
                Button("Dismiss", action: dismiss).buttonStyle(TellurionButtonStyle())
            }
        }
        .padding(10)
        .background(shape.fill(Tellurion.raised))
        .overlay(shape.strokeBorder(Tellurion.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note from \(note.agent) in \(note.project): \(note.text)")
    }

    private func open() {
        guard let surface = note.surface.value else { return }
        NotificationCenter.default.post(name: Ghostty.Notification.ghosttyPresentTerminal, object: surface)
    }
}

private struct NeedsYouCard: View {
    let item: NeedsYouSection.Item
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: item.permission ? "hand.raised.circle.fill" : "questionmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Tellurion.gold)
                Text(item.agent)
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                    .lineLimit(1)
                Text(item.project)
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            Text(item.asks)
                .font(item.permission ? Tellurion.mono(.caption) : Tellurion.font(.label))
                .foregroundColor(Tellurion.text.opacity(0.9))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if let surface = item.surface.value, let prompt = AgentPermissions.prompt(on: surface) {
                    AgentPermissionButtons(surface: surface, prompt: prompt, compact: true)
                }
                Spacer(minLength: 0)
                Button("Open", action: open)
                    .buttonStyle(TellurionButtonStyle())
                    .help("Go to this session")
            }
        }
        .padding(10)
        .background(shape.fill(Tellurion.gold.opacity(hovering ? 0.09 : 0.06)))
        .overlay(shape.strokeBorder(Tellurion.gold.opacity(0.32), lineWidth: 1))
        .contentShape(shape)
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.agent) in \(item.project) needs you: \(item.asks)")
    }

    private func open() {
        SidebarPages.shared.close()
        guard let window = item.controller.value?.window else { return }
        // On a board the terminal is a tile: the board goes to it.
        if item.controller.value is BoardController, let surface = item.surface.value { return TerminalWindows.show(surface) }
        window.showAsSelectedTab()
        if let surface = item.surface.value { Ghostty.moveFocus(to: surface) }
    }
}
#endif
