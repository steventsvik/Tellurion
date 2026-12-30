#if os(macOS)
import AppKit
import SwiftUI

enum DreamWindow {
    static let windowID = "dream-mode"

    static func show(folder: String?) {
        guard TellurionSettings.isOn(.dreams) else { return }
        AgentToolWindows.show(id: windowID, title: "Dream Mode", size: NSSize(width: 960, height: 780)) { page(folder: folder) }
    }

    static func page(folder: String?) -> some View { DreamView(folder: folder) }

    /// The command palette's entry.
    static func paletteOption(folder: String?) -> CommandOption? {
        guard TellurionSettings.isOn(.dreams) else { return nil }
        return CommandOption(title: "Dream Mode", description: "What would make you and your agents work better together",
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
                DreamPage(project: dreams.project(root) ?? DreamProject(root: root), report: dreams.reports[root],
                          projects: projects, step: dreams.dreaming?.root == root ? dreams.dreaming?.step : nil,
                          busy: dreams.dreaming != nil, looking: dreams.looking != nil, rewriting: dreams.rewriting,
                          problem: dreams.problem, thinker: dreams.thinker, act: actions(root))
                    .id(root)
                    .frame(maxWidth: 880).padding(.horizontal, 24).padding(.vertical, 22).frame(maxWidth: .infinity)
            }
        }
        .background(Tellurion.ink)
        .onAppear { dreams.start() }
        .onDisappear { dreams.stopLooking() }
        .task {
            guard root == nil else { return }
            guard let folder, !folder.isEmpty else { return root = DreamScope.everywhere }
            root = await Task.detached { DreamScope.project(of: folder) }.value
        }
        .task(id: root) { if let root { dreams.look(root) } }
        // Another project's reading was in the way.
        .onChange(of: dreams.looking) { if $0 == nil, let root, dreams.reports[root] == nil { dreams.look(root) } }
    }

    private var projects: [String] {
        var seen = Set<String>()
        return (dreams.reports.values.first { !$0.projects.isEmpty }?.projects ?? []).prefix(12).filter { seen.insert($0).inserted }
            + dreams.projects.map(\.root).filter { $0 != DreamScope.everywhere && seen.insert($0).inserted }
    }

    private func actions(_ root: String) -> DreamPage.Actions {
        DreamPage.Actions(
            dream: { dreams.dream(root) }, stop: dreams.stop, pick: { self.root = $0 }, think: { dreams.thinker = $0 },
            nightly: { dreams.setNightly($0, hour: $1, for: root) },
            accept: { idea, text in
                dreams.accept(idea, text: text, in: root)
                if idea.kind == .task { ScheduledWindow.write(name: idea.title, folder: root == DreamScope.everywhere ? "" : root, prompt: text) }
            },
            dismiss: { dreams.dismiss($0, in: root) }, undo: { dreams.undo($0, in: root) }, bringBack: { dreams.bringBack($0, in: root) },
            rewrite: { dreams.askForRewrite($0, in: root) }, acceptRewrite: { dreams.acceptRewrite($0, text: $1, in: root) },
            dropRewrite: { dreams.dropRewrite($0, in: root) }, open: { $0.open(folder: root == DreamScope.everywhere ? folder : root) })
    }
}

extension DreamTool {
    var title: String { feature.title.capitalized }

    /// Shows it, or the switch that turns it on.
    func open(folder: String?) {
        guard TellurionSettings.isOn(feature) else { return TellurionSettingsWindow.show() }
        switch self {
        case .flightRules: FlightRulesWindow.show()
        case .scheduled: ScheduledWindow.show(folder: folder)
        case .nightShift: NightShiftWindow.show(folder: folder)
        case .phone: PhoneSetup.show()
        case .checks: ProjectChecksWindow.show(folder: folder)
        case .budgets: BudgetsWindow.show()
        case .menuBar: TellurionSettingsWindow.show()
        case .races:
            if let owner = SidebarPages.frontHost { AgentRaces.showSetup(from: owner) }
        case .orchestrator:
            // A board's orchestrators are on its own page.
            if let board = SidebarPages.frontHost as? BoardController {
                SidebarPages.shared.open(.orchestrator, section: "map", over: board.window)
            } else if let owner = SidebarPages.frontTabs {
                ClassicOrchestrators.show(from: owner)
            }
        }
    }
}

/// The whole of Dream Mode on one page: what to change, whether it helped, what else there is,
/// and how you work. Drawn from what it's given.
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
        var rewrite: (DreamIdea) -> Void = { _ in }
        var acceptRewrite: (DreamIdea, String) -> Void = { _, _ in }
        var dropRewrite: (DreamIdea) -> Void = { _ in }
        var open: (DreamTool) -> Void = { _ in }
    }

    let project: DreamProject
    let report: DreamReport?
    var projects: [String] = []
    var step: String?
    var busy = false
    var looking = false
    var rewriting: UUID?
    var problem: String?
    /// The time "Last dream … ago" is counted from; nil is the clock. A picture of the page
    /// gives one, so it's drawn the same every time.
    var now: Date?
    let thinker: DreamMode.Thinker
    let act: Actions
    @State var open: UUID?
    @State private var older = false
    @State private var options = false

    var body: some View {
        let waiting = project.waiting, accepted = project.accepted
        VStack(alignment: .leading, spacing: 30) {
            VStack(alignment: .leading, spacing: 16) {
                header(quiet: !waiting.isEmpty)
                if let problem { Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true) }
                DreamHero(idea: waiting.first, days: report?.days ?? [], dreamt: project.dreams.contains { $0.problem == nil }, watching: accepted.count, step: step,
                          root: project.root, act: act)
                    .id(waiting.first?.id)
            }
            if !accepted.isEmpty {
                section("Did it help?", "The ideas you took, before and since") {
                    ForEach(accepted) { idea in
                        DreamProofRow(idea: idea, root: project.root, open: open == idea.id, rewriting: rewriting == idea.id, act: act) { toggle(idea.id) }
                    }
                }
            }
            if waiting.count > 1 {
                section("More ideas", nil) {
                    ForEach(waiting.dropFirst()) { idea in
                        DreamIdeaRow(idea: idea, root: project.root, open: open == idea.id, act: act) { toggle(idea.id) }
                    }
                }
            }
            DreamWorkSection(report: report, looking: looking || step != nil)
            if !project.dreams.isEmpty { archive }
        }
    }

    private func toggle(_ id: UUID) { withAnimation(Motion.standard) { open = open == id ? nil : id } }

    private func section<Rows: View>(_ title: String, _ detail: String?, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            DreamHeading(title: title, detail: detail)
            VStack(spacing: 0) { rows() }
        }
    }

    // MARK: The top

    private func header(quiet: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Menu {
                    Button(DreamScope.name(DreamScope.everywhere)) { act.pick(DreamScope.everywhere) }
                    if !projects.isEmpty { Divider() }
                    ForEach(projects, id: \.self) { root in Button((root as NSString).lastPathComponent) { act.pick(root) }.help((root as NSString).abbreviatingWithTildeInPath) }
                } label: {
                    HStack(spacing: 6) {
                        Text(project.name).font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.muted)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Look at one project, or at all of them")
                Text(status).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { options.toggle() } label: {
                Label(project.nightlySince == nil ? "By hand" : "Nightly, \(Self.clock(project.hour))", systemImage: "moon")
            }
            .buttonStyle(TellurionButtonStyle())
            .help("When it dreams, and which model thinks")
            .popover(isPresented: $options, arrowEdge: .bottom) { DreamOptions(project: project, thinker: thinker, act: act) }
            if step != nil {
                Button("Stop", action: act.stop).buttonStyle(TellurionButtonStyle())
            } else {
                Button("Dream Now", action: act.dream).buttonStyle(TellurionButtonStyle(prominent: !quiet)).disabled(busy)
            }
        }
    }

    private var status: String {
        if let step { return step + "…" }
        guard let last = project.dreams.last else { return looking ? "Reading your sessions…" : "Hasn't dreamt yet" }
        return "Last dream \(Self.ago(last.date, now: now)): \(Self.words(last))"
    }

    /// "2 hours ago", counted from the clock, or from `now` when one is given: the date is
    /// then moved to be as long before the clock as it was before `now`.
    static func ago(_ date: Date, now: Date?) -> String {
        let shown = now.map { Date().addingTimeInterval(date.timeIntervalSince($0)) } ?? date
        return shown.formatted(.relative(presentation: .named))
    }

    static func words(_ dream: DreamRecord) -> String {
        if let problem = dream.problem { return problem }
        let sessions = "\(dream.sessions) session\(dream.sessions == 1 ? "" : "s")"
        guard dream.moments > 0 else { return "nothing new in \(sessions), so no model was asked" }
        return "\(sessions), \(dream.moments) moment\(dream.moments == 1 ? "" : "s"), \(dream.ideas) idea\(dream.ideas == 1 ? "" : "s")"
    }

    static func clock(_ hour: Int) -> String {
        var parts = DateComponents()
        parts.hour = hour
        return (Calendar.current.date(from: parts) ?? Date()).formatted(date: .omitted, time: .shortened)
    }

    // MARK: The end

    private var archive: some View {
        let dismissed = project.ideas.filter { $0.state == .dismissed }.reversed()
        return VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(Motion.standard) { older.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: older ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                    Text(dismissed.isEmpty ? "Past dreams" : "Past dreams and ideas you turned down")
                }
                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if older {
                VStack(spacing: 0) {
                    ForEach(Array(dismissed)) { idea in
                        DreamIdeaRow(idea: idea, root: project.root, open: open == idea.id, act: act) { toggle(idea.id) }
                    }
                    ForEach(project.dreams.suffix(14).reversed()) { dream in
                        HStack(alignment: .firstTextBaseline) {
                            Text(dream.date.formatted(date: .abbreviated, time: .shortened)).foregroundColor(Tellurion.muted).frame(width: 180, alignment: .leading)
                            Text(Self.words(dream)).foregroundColor(dream.problem == nil ? Tellurion.text : Tellurion.warn)
                            Spacer(minLength: 8)
                            if let thinker = dream.thinker {
                                Text(thinker + (dream.dollars.map { String(format: " · $%.2f", $0) } ?? "")).foregroundColor(Tellurion.muted).help("At API prices")
                            }
                        }
                        .font(Tellurion.font(.label, weight: .regular)).padding(.vertical, 7)
                    }
                }
            }
        }
    }
}

struct DreamHeading: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted) }
        }
    }
}

/// When it dreams, and with what.
struct DreamOptions: View {
    let project: DreamProject
    let thinker: DreamMode.Thinker
    let act: DreamPage.Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Dream every night", isOn: Binding(get: { project.nightlySince != nil }, set: { act.nightly($0, project.hour) }))
            Picker("After", selection: Binding(get: { project.hour }, set: { act.nightly(project.nightlySince != nil, $0) })) {
                ForEach(0..<24, id: \.self) { Text(DreamPage.clock($0)).tag($0) }
            }
            .disabled(project.nightlySince == nil)
            note("It waits until nobody has used the Mac for five minutes. Tellurion has to be open, and not in Low Power Mode.")
            Rectangle().fill(Tellurion.line).frame(height: 1)
            Picker("Thinks with", selection: Binding(get: { thinker }, set: act.think)) {
                ForEach(DreamMode.Thinker.allCases) { Text($0.title).tag($0) }
            }
            note("Reading your sessions uses no model. A dream then makes one request with the moments it found, at most $0.50 with Claude at API prices, and none when there's nothing new. What looks like a key or a password is taken out first.")
        }
        .font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
        .padding(16).frame(width: 320).background(Tellurion.panel)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
    }
}
#endif
