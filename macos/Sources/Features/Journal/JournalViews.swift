#if os(macOS)
import SwiftUI

/// The journal's window: everything that has happened, newest first, by day; narrowed to a
/// project or to words; and the way to hand it to the session in front.
enum JournalWindow {
    static let windowID = "journal"

    static func show() {
        guard TellurionSettings.isOn(.journal) else { return }
        AgentToolWindows.show(id: windowID, title: "Journal", size: NSSize(width: 720, height: 700)) { page }
    }

    static var page: some View { JournalView() }

    /// In History, or in a window of its own when no window of tabs is in front.
    static func open() { SidebarPages.show(.history, section: "journal", or: show) }

    static func paletteOption() -> CommandOption? {
        guard TellurionSettings.isOn(.journal) else { return nil }
        return CommandOption(title: "Journal",
                             description: "Everything that has happened in Tellurion, across your projects, and a briefing for any agent",
                             leadingIcon: "book.closed", action: open)
    }

    /// Puts a briefing in the prompt of `surface`, for you to send or change: it is typed,
    /// not submitted.
    @MainActor
    static func brief(_ surface: Ghostty.SurfaceView, with text: String) {
        surface.surfaceModel?.sendText(text)
        TerminalWindows.show(surface)
    }
}

private struct JournalView: View {
    @State private var entries: [Journal.Entry] = []
    @State private var loaded = false
    @State private var project: String?
    @State private var search = ""
    @State private var note: String?

    var body: some View {
        let shown = Journal.filtered(entries, project: project, search: search)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TellurionWindowTitle(icon: .memory, title: "Journal",
                                     subtitle: "What has happened in Tellurion, across every project. Written on this Mac, by no model.")
                Spacer()
                Button("Open the Folder") { NSWorkspace.shared.open(Journal.folder) }.buttonStyle(TellurionButtonStyle())
                    .help("Plain files, one a month, that you can read and edit")
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            HStack(spacing: 10) {
                Picker("", selection: $project) {
                    Text("Every project").tag(String?.none)
                    ForEach(Journal.projects(in: entries), id: \.self) { Text(verbatim: $0).tag(String?.some($0)) }
                }
                .labelsHidden().fixedSize()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                Spacer(minLength: 8)
                Button(briefTitle) { brief(shown) }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(shown.isEmpty || target == nil)
                    .help("Types what is listed here, newest that fit, into the prompt of the session in front, marked as a record and not as instructions. Nothing is sent until you press Return.")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            if let note {
                Text(verbatim: note).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
            }
            JournalToday(counts: Journal.counts(shown).filter { JournalToday.kinds.contains($0.kind) })
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if shown.isEmpty {
                empty
            } else {
                list(shown)
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: Journal.didChange)) { _ in load() }
    }

    /// The session a briefing goes to: the one in front of the terminal windows.
    private var target: Ghostty.SurfaceView? { TerminalWindows.front?.focusedSurface }

    private var briefTitle: String {
        guard let target else { return "Brief a Session" }
        return "Brief \(ClassicPanes.name(target, in: TerminalWindows.controller(for: target) as? TerminalController))"
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Spacer()
            Text(loaded && entries.isEmpty ? "Nothing yet" : loaded ? "Nothing matches" : "Reading…")
                .font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            if loaded && entries.isEmpty {
                Text("From now on Tellurion writes a line here when an agent is asked something or finishes, when you command an orchestrator, when a standing agent runs, and when an agent leaves a note or you answer one.")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func list(_ shown: [Journal.Entry]) -> some View {
        let days = Self.days(shown)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                ForEach(days, id: \.day) { day in
                    Text(verbatim: day.day).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                        .padding(.top, 14).padding(.bottom, 4)
                    ForEach(day.entries) { entry in JournalRow(entry: entry, showsProject: project == nil) }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Entries by day, newest day first; at most the newest 600, so a long history stays light.
    static func days(_ entries: [Journal.Entry]) -> [(day: String, entries: [Journal.Entry])] {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .full
        var days: [(day: String, entries: [Journal.Entry])] = []
        for entry in entries.prefix(600) {
            let day = formatter.string(from: entry.date)
            if days.last?.day == day { days[days.count - 1].entries.append(entry) } else { days.append((day, [entry])) }
        }
        return days
    }

    private func load() {
        DispatchQueue.global(qos: .userInitiated).async {
            let read = Journal.load()
            DispatchQueue.main.async {
                entries = read
                loaded = true
            }
        }
    }

    private func brief(_ shown: [Journal.Entry]) {
        guard let target, let text = Journal.brief(shown, project: project) else { return }
        let name = ClassicPanes.name(target, in: TerminalWindows.controller(for: target) as? TerminalController)
        MainActor.assumeIsolated { JournalWindow.brief(target, with: text) }
        note = "The briefing is in \(name)'s prompt. Press Return there to send it."
    }
}

/// Today in figures, for what is listed: how many times agents were asked, finished, ran.
struct JournalToday: View {
    /// The kinds that say how the day went; the others are in the list below.
    static let kinds: Set<Journal.Kind> = [.asked, .finished, .failed, .run]
    let counts: [(kind: Journal.Kind, count: Int)]

    var body: some View {
        if !counts.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text("Today").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.muted)
                ForEach(counts, id: \.kind) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(item.count)").font(Tellurion.font(.heading, weight: .semibold)).monospacedDigit()
                            .foregroundColor(item.kind == .failed ? Tellurion.danger : Tellurion.text)
                        Text(item.kind.title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    }
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .padding(.horizontal, 16).padding(.bottom, 10)
        }
    }
}

private struct JournalRow: View {
    let entry: Journal.Entry
    let showsProject: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.date, style: .time).font(Tellurion.font(.caption)).monospacedDigit().foregroundColor(Tellurion.dim)
                .frame(width: 62, alignment: .leading)
            if showsProject {
                Text(verbatim: entry.project.isEmpty ? "–" : entry.project).font(Tellurion.font(.caption, weight: .medium))
                    .foregroundColor(Tellurion.muted).lineLimit(1).frame(width: 120, alignment: .leading)
            }
            Text(verbatim: entry.text).font(Tellurion.font(.label))
                .foregroundColor(entry.kind == .failed ? Tellurion.danger : Tellurion.text.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
#endif
