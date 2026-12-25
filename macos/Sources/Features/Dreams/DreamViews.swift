#if os(macOS)
import AppKit
import SwiftUI

enum DreamWindow {
    static let windowID = "dream-mode"

    static func show(folder: String?) {
        guard TellurionSettings.isOn(.dreams) else { return }
        AgentToolWindows.show(id: windowID, title: "Dream Mode", size: NSSize(width: 860, height: 700)) { page(folder: folder) }
    }

    static func page(folder: String?) -> some View { DreamView(folder: folder) }

    /// The command palette's entry.
    static func paletteOption(folder: String?) -> CommandOption? {
        guard TellurionSettings.isOn(.dreams) else { return nil }
        return CommandOption(title: "Dream Mode", description: "What your agents could learn from your past sessions",
                             leadingIcon: "moon.stars") { show(folder: folder) }
    }
}

private struct DreamView: View {
    let folder: String?
    @ObservedObject private var dreams = DreamMode.shared
    @State private var root: String?

    var body: some View {
        ScrollView {
            if let root {
                DreamPage(project: dreams.project(root) ?? DreamProject(root: root), others: dreams.projects.map(\.root).filter { $0 != root },
                          step: dreams.dreaming?.root == root ? dreams.dreaming?.step : nil, busy: dreams.dreaming != nil,
                          problem: dreams.problem, thinker: dreams.thinker,
                          act: .init(dream: { dreams.dream(root) }, stop: dreams.stop, pick: { self.root = $0 },
                                     think: { dreams.thinker = $0 }, nightly: { dreams.setNightly($0, hour: $1, for: root) },
                                     accept: { dreams.accept($0, text: $1, in: root) }, dismiss: { dreams.dismiss($0, in: root) },
                                     undo: { dreams.undo($0, in: root) }, bringBack: { dreams.bringBack($0, in: root) }))
                    .id(root)
                    .frame(maxWidth: 760).padding(.horizontal, 22).padding(.vertical, 20).frame(maxWidth: .infinity)
            } else {
                Text("Open a terminal in a project to look back over its sessions.")
                    .font(Tellurion.font(.body)).foregroundColor(Tellurion.muted).padding(40).frame(maxWidth: .infinity)
            }
        }
        .background(Tellurion.ink)
        .onAppear { dreams.start() }
        .task {
            guard root == nil else { return }
            guard let folder, !folder.isEmpty else { return root = dreams.projects.first?.root }
            root = await Task.detached { AgentTools.repoRoot(of: folder) ?? folder }.value
        }
    }
}

/// Drawn from what it's given.
struct DreamPage: View {
    struct Actions {
        var dream: () -> Void = {}
        var stop: () -> Void = {}
        var pick: (String) -> Void = { _ in }
        var think: (DreamMode.Thinker) -> Void = { _ in }
        var nightly: (Bool, Int) -> Void = { _, _ in }
        var accept: (DreamIdea, String) -> Void = { _, _ in }
        var dismiss: (DreamIdea) -> Void = { _ in }
        var undo: (DreamIdea) -> Void = { _ in }
        var bringBack: (DreamIdea) -> Void = { _ in }
    }

    enum Part: String, CaseIterable, Identifiable {
        case ideas = "Ideas", learned = "Learned", dismissed = "Dismissed", dreams = "Past dreams"
        var id: String { rawValue }
    }

    let project: DreamProject
    let others: [String]
    let step: String?
    let busy: Bool
    let problem: String?
    let thinker: DreamMode.Thinker
    let act: Actions
    @State var part = Part.ideas
    @State var open: UUID?

    private func ideas(_ state: DreamIdea.State) -> [DreamIdea] { project.ideas.filter { $0.state == state }.reversed() }

    private func count(_ part: Part) -> Int {
        switch part {
        case .ideas: return ideas(.new).count
        case .learned: return ideas(.accepted).count
        case .dismissed: return ideas(.dismissed).count
        case .dreams: return project.dreams.count
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            setup
            if let problem { Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true) }
            if project.dreams.isEmpty && project.ideas.isEmpty { welcome } else {
                HStack(spacing: 4) {
                    ForEach(Part.allCases) { item in
                        Button { part = item } label: {
                            Text(count(item) > 0 ? "\(item.rawValue)  \(count(item))" : item.rawValue)
                                .font(Tellurion.font(.label, weight: part == item ? .semibold : .medium))
                                .foregroundColor(part == item ? Tellurion.text : Tellurion.muted)
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                                    .fill(part == item ? Tellurion.text.opacity(0.1) : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(part == item ? .isSelected : [])
                    }
                }
                list
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(project.name).font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                    if !others.isEmpty {
                        Menu {
                            ForEach(others, id: \.self) { root in Button((root as NSString).abbreviatingWithTildeInPath) { act.pick(root) } }
                        } label: {
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.muted)
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Another project")
                    }
                }
                Text(status).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            if step != nil {
                ProgressView().controlSize(.small)
                Button("Stop", action: act.stop).buttonStyle(TellurionButtonStyle())
            } else {
                Button("Dream Now", action: act.dream).buttonStyle(TellurionButtonStyle(prominent: open == nil)).disabled(busy)
            }
        }
    }

    private var status: String {
        if let step { return step }
        guard let last = project.dreams.last else { return "Hasn't dreamt yet" }
        return "Last dream \(last.date.formatted(.relative(presentation: .named))): \(Self.words(last))"
    }

    static func words(_ dream: DreamRecord) -> String {
        if let problem = dream.problem { return problem }
        let sessions = "\(dream.sessions) session\(dream.sessions == 1 ? "" : "s")"
        guard dream.moments > 0 else { return "nothing new in \(sessions), so no model was asked" }
        return "\(sessions), \(dream.moments) moment\(dream.moments == 1 ? "" : "s"), \(dream.ideas) idea\(dream.ideas == 1 ? "" : "s")"
    }

    private var setup: some View {
        HStack(spacing: 16) {
            Toggle("Dream every night", isOn: Binding(get: { project.nightlySince != nil }, set: { act.nightly($0, project.hour) }))
                .toggleStyle(.checkbox)
            Menu {
                ForEach(0..<24, id: \.self) { hour in Button(Self.clock(hour)) { act.nightly(project.nightlySince != nil, hour) } }
            } label: {
                Text("after \(Self.clock(project.hour))")
            }
            .menuStyle(.borderlessButton).fixedSize().disabled(project.nightlySince == nil)
            .help("Once nobody has used the Mac for five minutes, while Tellurion is open. Not in Low Power Mode.")
            Spacer(minLength: 8)
            Text("Thinks with").foregroundColor(Tellurion.muted)
            Menu {
                ForEach(DreamMode.Thinker.allCases) { item in Button(item == thinker ? "✓ \(item.title)" : item.title) { act.think(item) } }
            } label: { Text(thinker.title) }
            .menuStyle(.borderlessButton).fixedSize()
            .help("One request a dream, at most $0.50 with Claude, and none when there's nothing new. The moments go to the model you pick, whichever agent they came from.")
        }
        .font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line, lineWidth: 1))
    }

    static func clock(_ hour: Int) -> String {
        var parts = DateComponents()
        parts.hour = hour
        return (Calendar.current.date(from: parts) ?? Date()).formatted(date: .omitted, time: .shortened)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your agents learn from what went wrong").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            step("text.magnifyingglass", "Looks back", "Tellurion reads this project's Claude Code and Codex sessions on this Mac, without a model, for moments where you corrected an agent, asked for the same thing again, or a command kept failing.")
            step("lightbulb", "Suggests", "One request to the model you pick turns those moments into a few ideas: a memory, a project rule or a skill. What looks like a key or a password is taken out first.")
            step("hand.thumbsup", "Waits for you", "Each idea shows the moments behind it and the exact text. Nothing is saved until you accept it, and you can take it back.")
            step("arrow.triangle.2.circlepath", "Checks itself", "Later dreams say whether the problem came back after you accepted an idea.")
        }
        .padding(.top, 6)
    }

    private func step(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundColor(Tellurion.gold).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                Text(detail).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        let shown = part == .ideas ? ideas(.new) : part == .learned ? ideas(.accepted) : part == .dismissed ? ideas(.dismissed) : []
        if part == .dreams {
            VStack(spacing: 0) {
                ForEach(project.dreams.reversed()) { dream in
                    HStack(alignment: .firstTextBaseline) {
                        Text(dream.date.formatted(date: .abbreviated, time: .shortened)).font(Tellurion.mono(.label)).foregroundColor(Tellurion.muted)
                            .frame(width: 190, alignment: .leading)
                        Text(Self.words(dream)).font(Tellurion.font(.label)).foregroundColor(dream.problem == nil ? Tellurion.text : Tellurion.warn)
                        Spacer(minLength: 8)
                        if let thinker = dream.thinker {
                            Text(thinker + (dream.dollars.map { String(format: " · $%.2f", $0) } ?? "")).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                                .help("At API prices")
                        }
                    }
                    .padding(.vertical, 8)
                    Rectangle().fill(Tellurion.line).frame(height: 1)
                }
            }
        } else if shown.isEmpty {
            Text(part == .ideas ? "No ideas waiting for you." : part == .learned ? "Ideas you accept are kept here, with whether they helped." : "Ideas you turn down are kept here, and aren't suggested again.")
                .font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.muted).padding(.vertical, 12)
        } else {
            VStack(spacing: 0) {
                ForEach(shown) { idea in
                    DreamIdeaRow(idea: idea, root: project.root, open: open == idea.id, act: act) {
                        withAnimation(Motion.quick) { open = open == idea.id ? nil : idea.id }
                    }
                    Rectangle().fill(Tellurion.line).frame(height: 1)
                }
            }
        }
    }
}

private struct DreamIdeaRow: View {
    let idea: DreamIdea
    let root: String
    let open: Bool
    let act: DreamPage.Actions
    let toggle: () -> Void
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: toggle) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: idea.kind.symbol).font(.system(size: 14)).foregroundColor(Tellurion.gold).frame(width: 22).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(idea.title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                        Text(idea.state == .accepted ? outcome : idea.why).font(Tellurion.font(.label, weight: .regular))
                            .foregroundColor(idea.again.isEmpty ? Tellurion.muted : Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text(idea.kind.title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.dim).padding(.top, 3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { details.padding(.leading, 34) }
        }
        .padding(.vertical, 12)
        .onAppear { text = idea.text }
    }

    private var outcome: String {
        if !idea.again.isEmpty { return "Came up again \(idea.again.count == 1 ? "once" : "\(idea.again.count) times") since you accepted it" }
        return idea.looks == 0 ? "Accepted. The next dream checks whether it helped." : "Hasn't come up again in \(idea.looks) dream\(idea.looks == 1 ? "" : "s") since"
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !idea.again.isEmpty { evidence("Since you accepted it", idea.again) }
            evidence("Where it comes from", idea.moments)
            VStack(alignment: .leading, spacing: 5) {
                label(idea.state == .accepted ? "Saved" : "What would be saved")
                if idea.state == .new {
                    TextEditor(text: $text)
                        .font(Tellurion.mono(.label)).foregroundColor(Tellurion.text).scrollContentBackground(.hidden)
                        .frame(height: min(max(CGFloat(idea.text.count / 80 + idea.text.split(separator: "\n").count) * 17 + 24, 60), 260))
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.raised))
                } else {
                    Text(verbatim: idea.text).font(Tellurion.mono(.label)).foregroundColor(Tellurion.muted).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(place).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 8) {
                switch idea.state {
                case .new:
                    Button("Accept") { act.accept(idea, text) }.buttonStyle(TellurionButtonStyle(prominent: true))
                        .disabled(text.allSatisfy(\.isWhitespace))
                    Button("Dismiss") { act.dismiss(idea) }.buttonStyle(TellurionButtonStyle())
                case .accepted:
                    Button("Take It Back") { act.undo(idea) }.buttonStyle(TellurionButtonStyle())
                    if let path = idea.applied?.path {
                        Button("Show the File") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.buttonStyle(TellurionButtonStyle())
                    }
                case .dismissed:
                    Button("Bring It Back") { act.bringBack(idea) }.buttonStyle(TellurionButtonStyle())
                }
            }
        }
    }

    private var place: String {
        if let path = idea.applied?.path { return (path as NSString).abbreviatingWithTildeInPath }
        switch idea.kind {
        case .memory: return "In what Claude Code remembers about this project, as \(idea.name).md"
        case .skill: return "As a skill in this project, .claude/skills/\(idea.name)"
        case .rule: return "At the end of \((DreamChange.target(.rule, name: idea.name, root: root, memory: "") as NSString).lastPathComponent), which every session reads"
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
    }

    private func evidence(_ title: String, _ moments: [DreamMoment]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(title)
            ForEach(moments.prefix(6)) { moment in
                HStack(alignment: .top, spacing: 8) {
                    Rectangle().fill(Tellurion.lineStrong).frame(width: 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: moment.kind == .failing ? moment.text : "“\(moment.text)”")
                            .font(moment.kind == .failing ? Tellurion.mono(.label) : Tellurion.font(.label, weight: .regular))
                            .foregroundColor(Tellurion.text).lineLimit(4).textSelection(.enabled)
                        Text("\(moment.kind.title)\(moment.times > 1 ? ", \(moment.times) times" : "") · \(moment.date.formatted(date: .abbreviated, time: .omitted))")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif
