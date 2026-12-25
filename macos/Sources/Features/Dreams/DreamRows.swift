#if os(macOS)
import AppKit
import SwiftUI

/// An idea in a list, opened in place.
struct DreamIdeaRow: View {
    let idea: DreamIdea
    let root: String
    let open: Bool
    let act: DreamPage.Actions
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DreamRowHead(symbol: idea.kind.symbol, title: idea.title, detail: idea.why, open: open, toggle: toggle) {
                Text(idea.kind.title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
            if open { DreamIdeaDetails(idea: idea, root: root, act: act).padding(.leading, 32) }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Tellurion.line).frame(height: 1) }
    }
}

private struct DreamRowHead<Trailing: View>: View {
    let symbol: String
    let title: String
    let detail: String
    let open: Bool
    let toggle: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundColor(Tellurion.muted).frame(width: 20).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                    if !detail.isEmpty { Text(detail).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 12)
                trailing()
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.dim).padding(.top, 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// An accepted idea, with how often its problem came up before it and since.
struct DreamProofRow: View {
    let idea: DreamIdea
    let root: String
    let open: Bool
    let rewriting: Bool
    let act: DreamPage.Actions
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DreamRowHead(symbol: idea.kind.symbol, title: idea.title, detail: outcome, open: open || idea.rewrite != nil, toggle: toggle) {
                HStack(alignment: .top, spacing: 14) {
                    if idea.proof.verdict != .early { DreamBars(proof: idea.proof) }
                    verdict.frame(width: 104, alignment: .leading)
                }
            }
            if let words = idea.rewrite {
                DreamRewrite(idea: idea, words: words, act: act).padding(.leading, 32)
            } else if open {
                DreamIdeaDetails(idea: idea, root: root, rewriting: rewriting, act: act).padding(.leading, 32)
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Tellurion.line).frame(height: 1) }
    }

    private var verdict: some View {
        let (symbol, word, color): (String, String, Color) = switch idea.proof.verdict {
        case .early: ("hourglass", "Too early", Tellurion.muted)
        case .gone: ("checkmark.circle.fill", "Gone so far", Tellurion.live)
        case .better: ("arrow.down.right.circle.fill", "Better", Tellurion.live)
        case .same: ("equal.circle", "No better", Tellurion.warn)
        }
        return Label(word, systemImage: symbol).labelStyle(.titleAndIcon).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(color)
    }

    private var outcome: String {
        let proof = idea.proof
        func sessions(_ count: Int) -> String { "\(count) session\(count == 1 ? "" : "s")" }
        func times(_ count: Int) -> String { count == 1 ? "Once" : "\(count) times" }
        guard proof.verdict != .early else {
            return "Counted after \(sessions(DreamProof.enough)) with it; \(proof.sinceSessions == 0 ? "none" : "\(proof.sinceSessions)") so far."
        }
        return "\(times(proof.before)) in \(sessions(proof.beforeSessions)) before, \(proof.since == 0 ? "not once" : times(proof.since).lowercased()) in \(sessions(proof.sinceSessions)) since."
    }
}

/// How often, per session: before above, since below.
struct DreamBars: View {
    let proof: DreamProof

    var body: some View {
        let before = proof.rate(proof.before, proof.beforeSessions), since = proof.rate(proof.since, proof.sinceSessions), most = max(before, since, 0.0001)
        VStack(alignment: .leading, spacing: 5) {
            bar(before / most, Tellurion.muted)
            bar(since / most, proof.verdict == .same ? Tellurion.warn : Tellurion.live)
        }
        .padding(.top, 4)
        .accessibilityHidden(true)
    }

    private func bar(_ share: Double, _ color: Color) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Tellurion.text.opacity(0.07))
            Capsule().fill(color).frame(width: share > 0 ? max(84 * share, 5) : 0)
        }
        .frame(width: 84, height: 5)
    }
}

/// Better words for an idea that didn't help, beside what they would replace.
private struct DreamRewrite: View {
    let idea: DreamIdea
    let words: String
    let act: DreamPage.Actions
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DreamText(title: "Now", text: .constant(idea.text), editable: false)
            DreamText(title: "Better words", text: $text, editable: true)
            HStack(spacing: 8) {
                Button("Use These Words") { act.acceptRewrite(idea, text) }.buttonStyle(TellurionButtonStyle(prominent: true)).disabled(text.allSatisfy(\.isWhitespace))
                Button("Keep the Old Ones") { act.dropRewrite(idea) }.buttonStyle(TellurionButtonStyle())
            }
        }
        .onAppear { text = words }
    }
}

private struct DreamText: View {
    let title: String
    @Binding var text: String
    let editable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
            if editable {
                TextEditor(text: $text)
                    .font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text).scrollContentBackground(.hidden)
                    .frame(height: min(max(CGFloat(text.count / 85 + text.split(separator: "\n", omittingEmptySubsequences: false).count) * 18 + 14, 50), 240))
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.raised))
            } else {
                Text(verbatim: text).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text.opacity(0.82)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// What's behind an idea, its exact text, and what you can do with it.
struct DreamIdeaDetails: View {
    let idea: DreamIdea
    let root: String
    /// Only the strongest moment, the text and the buttons, as the page's top shows it first.
    var brief = false
    var rewriting = false
    let act: DreamPage.Actions
    var more: (() -> Void)?
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !idea.again.isEmpty, !brief { evidence("Since you took it", Array(idea.again.suffix(4))) }
            evidence(brief ? nil : "Where it comes from", Array(idea.moments.prefix(brief ? 1 : 6)))
            // What a click would save is always there to read first. A task is read in its editor.
            if !brief || idea.kind != .task {
                DreamText(title: label, text: $text, editable: idea.state == .new && idea.kind != .habit)
                if let place { Text(place).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted).lineLimit(1).truncationMode(.middle) }
            }
            buttons
        }
        .onAppear { text = idea.text }
    }

    private var label: String {
        switch idea.kind {
        case .habit: return "What to try"
        case .task: return "The prompt it would run"
        default: return idea.state == .accepted ? "Saved" : "What would be saved"
        }
    }

    private var place: String? {
        if let path = idea.applied?.path { return (path as NSString).abbreviatingWithTildeInPath }
        let all = root == DreamScope.everywhere
        switch idea.kind {
        case .habit: return nil
        case .task: return "You pick when it runs, and save it, in Scheduled Tasks"
        case .memory: return "In what Claude Code remembers about this project, as \(idea.name).md"
        case .skill: return "As a skill \(all ? "for every project, ~" : "in this project, ").claude/skills/\(idea.name)".replacingOccurrences(of: "~.", with: "~/.")
        case .rule: return all ? "At the end of ~/.claude/CLAUDE.md, which Claude Code reads in every project"
            : "At the end of \((DreamChange.target(.rule, name: idea.name, root: root, memory: "") as NSString).lastPathComponent), which every session here reads"
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            switch idea.state {
            case .new:
                Button(yes) { act.accept(idea, text) }.buttonStyle(TellurionButtonStyle(prominent: true)).disabled(text.allSatisfy(\.isWhitespace))
                tool
                Button("No Thanks") { act.dismiss(idea) }.buttonStyle(TellurionButtonStyle()).help("Turns it down. It isn't suggested again.")
            case .accepted:
                if idea.kind.isSaved, idea.proof.verdict == .same {
                    Button(rewriting ? "Finding Better Words…" : "Find Better Words") { act.rewrite(idea) }
                        .buttonStyle(TellurionButtonStyle(prominent: true)).disabled(rewriting).help("One request to the model you picked. You see them before anything changes.")
                }
                tool
                Button(idea.kind.isSaved ? "Take It Back" : "Stop Counting") { act.undo(idea) }.buttonStyle(TellurionButtonStyle())
                if let path = idea.applied?.path {
                    Button("Show the File") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.buttonStyle(TellurionButtonStyle())
                }
            case .dismissed:
                Button("Bring It Back") { act.bringBack(idea) }.buttonStyle(TellurionButtonStyle())
            }
            if let more {
                Button(action: more) {
                    HStack(spacing: 4) {
                        Text(brief ? "See why" : "Show less")
                        Image(systemName: brief ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .semibold))
                    }
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).padding(.horizontal, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var yes: String {
        switch idea.kind {
        case .memory: return "Remember This"
        case .rule: return "Add the Rule"
        case .skill: return "Add the Skill"
        case .task: return "Set It Up…"
        case .habit: return "I'll Try It"
        }
    }

    @ViewBuilder
    private var tool: some View {
        // The menu bar has nothing to open once it's on.
        if let tool = idea.tool, !(idea.kind == .task && tool == .scheduled), !(tool == .menuBar && TellurionSettings.isOn(.menuBar)) {
            Button(TellurionSettings.isOn(tool.feature) ? "Open \(tool.title)" : "Turn On \(tool.title)…") { act.open(tool) }.buttonStyle(TellurionButtonStyle())
        }
    }

    private func evidence(_ title: String?, _ moments: [DreamMoment]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted) }
            ForEach(moments) { moment in
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1).fill(Tellurion.lineStrong).frame(width: 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: moment.kind == .correction || moment.kind == .repeated ? "“\(moment.text)”" : moment.text)
                            .font(moment.kind.isCommand ? Tellurion.mono(.label) : Tellurion.font(.label, weight: .regular))
                            .foregroundColor(Tellurion.text.opacity(0.9)).lineLimit(brief ? 2 : 4).textSelection(.enabled)
                        Text("\(moment.kind.title)\(moment.times > 1 ? ", \(moment.times) times" : "") · \(moment.date.formatted(date: .abbreviated, time: .omitted))")
                            .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif
