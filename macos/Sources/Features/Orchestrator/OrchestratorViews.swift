#if os(macOS)
import AppKit
import SwiftUI

/// The pieces an orchestrator's panel is made of: a log entry, the whole log, a wired agent's row and the
/// command row's round buttons.

/// One line of the conversation, set as a terminal agent's transcript: your command after a
/// prompt mark, its reasoning dimmed, what it says after a bullet, and what it did and
/// heard hanging under that. Always plain text, whatever an agent or the brain wrote.
struct OrchestratorEntryRow: View {
    let entry: OrchestratorBrain.Entry
    let accent: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: Self.mark(entry.kind)).foregroundColor(markColor)
                .frame(width: Self.gutter(entry.kind), alignment: .leading)
                .accessibilityHidden(true)
            Text(verbatim: entry.text).foregroundColor(textColor).italic(entry.kind == .thought)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if entry.images > 0 {
                Label("\(entry.images)", systemImage: "photo").font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
                    .padding(.leading, 6)
                    .help("\(entry.images) image\(entry.images == 1 ? "" : "s") went with it")
            }
            Spacer(minLength: 0)
        }
        .font(Tellurion.mono(.label))
        .lineSpacing(2)
        .padding(.vertical, entry.kind == .user ? 5 : 0)
        .padding(.horizontal, entry.kind == .user ? 8 : 0)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.small, style: .continuous)
            .fill(entry.kind == .user ? Tellurion.raised : Color.clear))
        .padding(.horizontal, entry.kind == .user ? -8 : 0)
        .padding(.top, entry.kind == .user ? 8 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spoken(entry.kind) + entry.text)
    }

    private var markColor: Color {
        switch entry.kind {
        case .user: return accent
        case .say: return accent
        case .error: return Tellurion.danger
        default: return Tellurion.dim
        }
    }

    private var textColor: Color {
        switch entry.kind {
        case .user, .say: return Tellurion.text
        case .error: return Tellurion.danger
        case .thought: return Tellurion.dim
        default: return Tellurion.muted
        }
    }

    static func mark(_ kind: OrchestratorBrain.Entry.Kind) -> String {
        switch kind {
        case .user: return "❯"
        case .thought: return "✻"
        case .say: return "⏺"
        case .action: return "  ⎿"
        case .event: return "  ·"
        case .error: return "✗"
        }
    }

    /// How far the text sits from the left: what it did and heard hangs under what it said.
    static func gutter(_ kind: OrchestratorBrain.Entry.Kind) -> CGFloat {
        kind == .action || kind == .event ? 38 : 20
    }

    static func spoken(_ kind: OrchestratorBrain.Entry.Kind) -> String {
        switch kind {
        case .user: return "You: "
        case .thought: return "Its reasoning: "
        case .say: return "Orchestrator: "
        case .action: return "Did: "
        case .event: return "Heard: "
        case .error: return "Problem: "
        }
    }
}

/// The turn being thought through: what it's doing, for how long, and its reasoning as it's written.
struct OrchestratorLiveRow: View {
    let live: OrchestratorLiveTurn
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                PixelSpinner(color: accent, pixel: 2).frame(width: 12)
                Text(verbatim: live.phase.title + "…").foregroundColor(accent)
                // Counts by itself: nothing here is redrawn for it.
                Text(live.since, style: .timer).monospacedDigit().foregroundColor(Tellurion.dim)
            }
            if !live.text.isEmpty {
                Text(verbatim: live.text).italic().foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
        .font(Tellurion.mono(.label))
        .lineSpacing(2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(live.phase.title + (live.text.isEmpty ? "" : ": " + live.text))
    }
}

/// Every entry since the orchestrator was last reset, newest at the bottom, and under them
/// the turn in progress.
struct OrchestratorLogView: View {
    let log: [OrchestratorBrain.Entry]
    var live: OrchestratorLiveTurn?
    let accent: Color
    private static let end = "orchestrator-log-end"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(log) { entry in OrchestratorEntryRow(entry: entry, accent: accent).id(entry.id) }
                    if let live { OrchestratorLiveRow(live: live, accent: accent).padding(.top, 2) }
                    Color.clear.frame(height: 1).id(Self.end)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
            .onChange(of: log.count) { _ in withAnimation(Motion.quick) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            .onChange(of: live?.text.count) { _ in proxy.scrollTo(Self.end, anchor: .bottom) }
        }
    }
}

/// A round button in the command row: send, stop, the microphone.
struct OrchestratorRoundButton: View {
    let symbol: String
    let help: String
    var filled = false
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .bold))
                .foregroundColor(filled ? Tellurion.ink : Tellurion.muted)
                .frame(width: 26, height: 26)
                .background(Circle().fill(filled ? accent : Tellurion.panel))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// One wired agent: its logo, name, agent and role, and status; on hover, what you can do
/// with it. Click it to go to its terminal.
struct OrchestratorWiredRow: View {
    /// A small button shown while the pointer is over the row.
    struct Action {
        let symbol: String
        let help: String
        let run: () -> Void
    }

    let row: OrchestratorRow
    let actions: [Action]
    let focus: () -> Void
    let editRole: () -> Void
    let unwire: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            // Only this part goes to the terminal. When a row is unwired the next one moves up
            // under the pointer, so a second click where its button was must not open it.
            HStack(spacing: 9) {
                Group {
                    if let kind = row.kind {
                        VerticalTabAgentLogo(kind: kind, tint: Tellurion.text)
                    } else {
                        Image(systemName: "terminal").font(.system(size: 11)).foregroundColor(Tellurion.muted)
                    }
                }
                .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                    Text(row.detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: focus)
            // The buttons keep their place while they're hidden, so the part that goes to the
            // terminal never reaches under them.
            ZStack(alignment: .trailing) {
                HStack(spacing: 9) {
                    ForEach(actions.indices, id: \.self) { index in
                        icon(actions[index].symbol, actions[index].help, action: actions[index].run)
                    }
                }
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
                if !hovering {
                    if row.paused {
                        PausedPill()
                    } else if row.kind != nil {
                        AgentStatusPill(activity: row.activity)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(hovering ? Tellurion.raised : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Go to It", action: focus)
            Button("Role…", action: editRole)
            Button("Unwire", action: unwire)
        }
    }

    private func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.muted)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
#endif
