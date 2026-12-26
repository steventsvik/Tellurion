#if os(macOS)
import AppKit
import Charts
import SwiftUI

/// Agent activity over time: how long agents worked, on what, and how much they changed.
enum ActivityDashboard {
    static let windowID = "activity"

    static func toggle() {
        if AgentToolWindows.isOpen(windowID) {
            AgentToolWindows.close(id: windowID)
        } else if let tabs = SidebarPages.frontTabs, TellurionSettings.isOn(.activity) {
            // In a window of tabs it's part of History.
            SidebarPages.shared.toggle(.history, section: "activity", over: tabs.window)
        } else {
            show()
        }
    }

    static func show() {
        guard TellurionSettings.isOn(.activity) else { return }
        AgentToolWindows.show(id: windowID, title: "Agent Activity", size: NSSize(width: 1180, height: 820)) { page }
    }

    static var page: some View { ActivityDashboardView() }
}

/// The period the dashboard covers: a preset, or any span of days you pick.
private enum ActivityPreset: String, CaseIterable, Identifiable {
    case today = "Today", week = "7 days", month = "30 days", quarter = "90 days", year = "This year", all = "All", custom = "Custom"
    var id: Self { self }
}

private struct ActivityRange: Equatable {
    /// The first and last day included (start of day).
    var start: Date
    var end: Date

    static func preset(_ preset: ActivityPreset, earliest: Date? = nil) -> ActivityRange {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func back(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -(days - 1), to: today)! }
        switch preset {
        case .today: return ActivityRange(start: today, end: today)
        case .week: return ActivityRange(start: back(7), end: today)
        case .month, .custom: return ActivityRange(start: back(30), end: today)
        case .quarter: return ActivityRange(start: back(90), end: today)
        case .year: return ActivityRange(start: calendar.date(from: calendar.dateComponents([.year], from: today))!, end: today)
        case .all: return ActivityRange(start: calendar.startOfDay(for: earliest ?? back(365)), end: today)
        }
    }

    var days: Int {
        (Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    /// How the chart groups days: one bar per day, week or month.
    var bucket: Calendar.Component {
        days > 400 ? .month : days > 92 ? .weekOfYear : .day
    }
}

private enum ActivityColors {
    static let claude = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let codex = Color(red: 0.06, green: 0.72, blue: 0.56)

    static func agent(_ id: String) -> Color { id == "codex" ? codex : claude }

    static let tiles: [[Color]] = [
        [Color(red: 0.36, green: 0.55, blue: 1.0), Color(red: 0.62, green: 0.4, blue: 1.0)],
        [Color(red: 1.0, green: 0.45, blue: 0.62), Color(red: 1.0, green: 0.62, blue: 0.35)],
        [Color(red: 0.2, green: 0.8, blue: 0.9), Color(red: 0.25, green: 0.55, blue: 1.0)],
        [Color(red: 0.3, green: 0.88, blue: 0.55), Color(red: 0.1, green: 0.7, blue: 0.7)],
        [Color(red: 1.0, green: 0.72, blue: 0.25), Color(red: 1.0, green: 0.45, blue: 0.35)],
        [Color(red: 0.75, green: 0.45, blue: 1.0), Color(red: 1.0, green: 0.4, blue: 0.75)],
    ]
}

private struct DayBar: Identifiable {
    let day: Date
    let agent: String
    /// Minutes, or dollars in the API value view.
    let minutes: Double
    var id: String { "\(day.timeIntervalSince1970)-\(agent)" }
}

private final class ActivityModel: ObservableObject {
    @Published var sessions: [ActivitySession] = []
    @Published var loading = false
    @Published var preset: ActivityPreset = .week {
        didSet {
            guard preset != .custom else { return }
            range = .preset(preset, earliest: earliest)
        }
    }
    @Published var range: ActivityRange = .preset(.week) {
        didSet { if range != oldValue { load() } }
    }
    /// The oldest day with any session, for "All".
    private var earliest: Date?

    /// Sets a custom span (either end can be picked first; they're put in order).
    func setCustom(start: Date, end: Date) {
        let calendar = Calendar.current
        let a = calendar.startOfDay(for: min(start, end)), b = calendar.startOfDay(for: max(start, end))
        preset = .custom
        range = ActivityRange(start: a, end: min(b, calendar.startOfDay(for: Date())))
    }
    @Published var codexRates = APIPricing.codexRates {
        didSet { APIPricing.codexRates = codexRates }
    }

    func load() {
        loading = true
        let range = self.range
        let wantsAll = preset == .all
        let keys = Set(Self.dayKeys(range))
        DispatchQueue.global(qos: .userInitiated).async {
            let all = ActivityStats.shared.sessions(since: wantsAll ? .distantPast : range.start)
            // Only sessions with activity or usage on a day in the range.
            let sessions = all.filter { session in
                session.activeByDay.keys.contains(where: keys.contains)
                    || session.claudeCostByDay.keys.contains(where: keys.contains)
                    || session.codexTokens.keys.contains(where: keys.contains)
            }
            let earliest = wantsAll
                ? all.flatMap { Array($0.activeByDay.keys) + Array($0.claudeCostByDay.keys) + Array($0.codexTokens.keys) }
                    .min().flatMap(ActivityStats.date(fromDayKey:))
                : nil
            DispatchQueue.main.async {
                guard self.range == range else { return }
                self.sessions = sessions
                self.loading = false
                if wantsAll, let earliest, Calendar.current.startOfDay(for: earliest) != range.start {
                    self.earliest = earliest
                    self.range = .preset(.all, earliest: earliest)
                }
            }
        }
    }

    /// The range's days. Every total asks for them once per session, so they're worked out
    /// once per range: a year of sessions was a date formatted for each day of each session.
    private var keyCache: (range: ActivityRange, keys: [String], set: Set<String>)?

    private var cachedKeys: (keys: [String], set: Set<String>) {
        if let keyCache, keyCache.range == range { return (keys: keyCache.keys, set: keyCache.set) }
        let keys = Self.dayKeys(range)
        let set = Set(keys)
        keyCache = (range: range, keys: keys, set: set)
        return (keys: keys, set: set)
    }

    private var dayKeys: [String] { cachedKeys.keys }
    private var dayKeySet: Set<String> { cachedKeys.set }

    private static func dayKeys(_ range: ActivityRange) -> [String] {
        (0..<max(range.days, 1)).map { offset in
            ActivityStats.dayKey(Calendar.current.date(byAdding: .day, value: offset, to: range.start)!)
        }
    }

    /// Active seconds within the range only (sessions can start before it).
    func active(_ session: ActivitySession) -> Double {
        let keys = dayKeySet
        return session.activeByDay.filter { keys.contains($0.key) }.values.reduce(0, +)
    }

    var totalActive: Double { sessions.map(active).reduce(0, +) }

    // MARK: API value

    /// What a session's usage within the range would cost at API prices, split into
    /// what it read (input and cache) and what it wrote (output).
    func cost(_ session: ActivitySession, days: Set<String>? = nil) -> (input: Double, output: Double) {
        let keys = days ?? dayKeySet
        var input = 0.0, output = 0.0
        for (day, cost) in session.claudeCostByDay where keys.contains(day) {
            input += cost[0]
            output += cost[1]
        }
        for (day, models) in session.codexTokens where keys.contains(day) {
            for (model, tokens) in models {
                guard let cost = APIPricing.codexCost(model: model, tokens: tokens, rates: codexRates) else { continue }
                input += cost.input
                output += cost.output
            }
        }
        return (input, output)
    }

    func dollars(_ session: ActivitySession) -> Double {
        let cost = cost(session)
        return cost.input + cost.output
    }

    func dollars(agent: String) -> Double {
        sessions.filter { $0.agent == agent }.map(dollars).reduce(0, +)
    }

    var totalDollars: (input: Double, output: Double) {
        sessions.map { cost($0) }.reduce((0, 0)) { ($0.0 + $1.input, $0.1 + $1.output) }
    }

    /// One model's use in the range, for the Models card.
    struct ModelUse: Identifiable, Equatable {
        /// "Mythos 5.2", "gpt-6.1-sol".
        let title: String
        let agent: String
        /// Input that was new, read back from cache, and written to cache; then output.
        let fresh: Int, cached: Int, written: Int, output: Int
        /// At API prices; nil when the model has no price here.
        let dollars: Double?
        /// "$8 in · $40 out": the model's price for a million tokens.
        let rate: String?

        var id: String { agent + title }
        var tokens: Int { [fresh, cached, written, output].reduce(0, FileNumber.sum) }
    }

    /// Every model used in the range, the one that cost most first.
    var modelUse: [ModelUse] {
        let keys = dayKeySet
        var claude: [String: [Double]] = [:]
        for session in sessions {
            for (day, models) in session.claudeModels where keys.contains(day) {
                for (name, use) in models { claude[name] = ClaudeUse.sum(claude[name], use) }
            }
        }
        var rows = claude.compactMap { name, use -> ModelUse? in
            guard use.count == 5 else { return nil }
            let fast = name.hasSuffix(" fast")
            let rates = APIPricing.claude(model: fast ? String(name.dropLast(5)) : name, fast: fast)
            return ModelUse(title: ClaudeUse.title(name), agent: "claude", fresh: FileNumber.whole(use[0]),
                            cached: FileNumber.whole(use[1]), written: FileNumber.whole(use[2]), output: FileNumber.whole(use[3]),
                            dollars: use[4] < 0 ? nil : use[4],
                            rate: rates.map { "\(Self.price($0.input)) in · \(Self.price($0.output)) out" })
        }
        for (name, tokens) in codexModels where tokens.count == 3 {
            let cost = APIPricing.codexCost(model: name, tokens: tokens, rates: codexRates)
            let rates = codexRates[name]
            rows.append(ModelUse(title: name, agent: "codex", fresh: max(tokens[0] - tokens[1], 0), cached: tokens[1], written: 0,
                                 output: tokens[2], dollars: cost.map { $0.input + $0.output },
                                 rate: rates.map { "\(Self.price($0.input)) in · \(Self.price($0.output)) out" }))
        }
        return rows.sorted { ($0.dollars ?? -1, $0.tokens) > ($1.dollars ?? -1, $1.tokens) }
    }

    /// "$8", "$0.50", "$1.75": a price for a million tokens.
    static func price(_ dollars: Double) -> String {
        dollars == dollars.rounded() ? String(format: "$%.0f", dollars) : "$" + String(format: "%.3f", dollars)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }

    /// Codex models used in the range, with their tokens: [input, cached input, output].
    var codexModels: [(model: String, tokens: [Int])] {
        let keys = dayKeySet
        var totals: [String: [Int]] = [:]
        for session in sessions {
            for (day, models) in session.codexTokens where keys.contains(day) {
                for (model, tokens) in models { totals[model] = zip(totals[model] ?? [0, 0, 0], tokens).map(FileNumber.sum) }
            }
        }
        return totals.map { ($0.key, $0.value) }.sorted { $0.tokens[0] > $1.tokens[0] }
    }

    /// Codex models used in the range that have no prices yet.
    var unpricedCodexModels: [String] {
        codexModels.map(\.model).filter { codexRates[$0] == nil }
    }

    /// One bar per day, week or month (see `ActivityRange.bucket`) and agent.
    func bars(dollars: Bool) -> [DayBar] {
        let calendar = Calendar.current
        let unit = range.bucket
        var groups: [(start: Date, keys: Set<String>)] = []
        for key in dayKeys {
            guard let day = ActivityStats.date(fromDayKey: key) else { continue }
            let start = unit == .day ? day : calendar.dateInterval(of: unit, for: day)?.start ?? day
            if groups.last?.start == start { groups[groups.count - 1].keys.insert(key) } else { groups.append((start, [key])) }
        }
        var result: [DayBar] = []
        for group in groups {
            for agent in ["claude", "codex"] {
                let list = sessions.filter { $0.agent == agent }
                let value = dollars
                    ? list.map { let c = cost($0, days: group.keys); return c.input + c.output }.reduce(0, +)
                    : list.map { session in group.keys.compactMap { session.activeByDay[$0] }.reduce(0, +) }.reduce(0, +) / 60
                result.append(DayBar(day: group.start, agent: agent, minutes: value))
            }
        }
        return result
    }

    var byHour: [Double] {
        (0..<24).map { hour in sessions.compactMap { $0.activeByHour[hour] }.reduce(0, +) }
    }

    struct ProjectRow: Identifiable {
        let name: String
        /// Active seconds, or dollars in the API value view.
        let claude: Double
        let codex: Double
        let sessions: Int
        let prompts: Int
        let files: Int
        let lines: Int
        var id: String { name }
        var total: Double { claude + codex }
    }

    func projects(dollars: Bool) -> [ProjectRow] {
        var rows: [ProjectRow] = []
        let measure: (ActivitySession) -> Double = dollars ? { self.dollars($0) } : active
        for (name, list) in Dictionary(grouping: sessions, by: \.project) {
            let claude: Double = list.filter { $0.agent == "claude" }.map(measure).reduce(0, +)
            let codex: Double = list.filter { $0.agent == "codex" }.map(measure).reduce(0, +)
            let prompts: Int = list.map(\.prompts).reduce(0, +)
            let files: Int = Set(list.flatMap(\.files)).count
            let lines: Int = list.map { FileNumber.sum($0.linesAdded, $0.linesRemoved) }.reduce(0, FileNumber.sum)
            rows.append(ProjectRow(name: name, claude: claude, codex: codex, sessions: list.count,
                                   prompts: prompts, files: files, lines: lines))
        }
        return rows.sorted { $0.total > $1.total }
    }
}

private func formatDuration(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 60 { return "\(minutes)m" }
    return "\(minutes / 60)h \(minutes % 60)m"
}

/// "$391.60", "$1.2K", "$0.42".
private func formatMoney(_ value: Double) -> String {
    if value >= 10_000 { return String(format: "$%.1fK", value / 1000) }
    if value >= 100 { return String(format: "$%.0f", value) }
    return String(format: "$%.2f", value)
}

private func formatCount(_ value: Int) -> String {
    if value >= 1_000_000_000 { return String(format: "%.1fB", Double(value) / 1_000_000_000) }
    if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
    if value >= 10_000 { return String(format: "%.1fK", Double(value) / 1000) }
    return "\(value)"
}

private struct ActivityDashboardView: View {
    @StateObject private var model = ActivityModel()
    /// Show what the usage would cost at API prices.
    @AppStorage("ActivityShowAPIValue") private var showDollars = false
    @State private var editingRates = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    tiles
                    HStack(alignment: .top, spacing: 16) {
                        dailyChart.frame(maxWidth: .infinity)
                        agentSplit.frame(width: 280)
                    }
                    hourStrip
                    modelsTable
                    HStack(alignment: .top, spacing: 16) {
                        projectsTable.frame(maxWidth: .infinity)
                        recentSessions.frame(maxWidth: .infinity)
                    }
                }
                .padding(18)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .onAppear { model.load() }
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TellurionWindowTitle(icon: nil, title: "Agent Activity",
                                   subtitle: "From Claude Code and Codex session history on this Mac", sigil: true)
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
                apiSwitch
                Picker("", selection: $model.preset) {
                    ForEach(ActivityPreset.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 440)
                .help("The period to show. Custom picks any span of days.")
                Button { model.load() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh")
            }
            .padding(.horizontal, 18)
            .padding(.top, 30)
            .padding(.bottom, 6)
            customRange
        }
    }

    /// From and to dates, shown for Custom; the span shown, for every other period.
    @ViewBuilder
    private var customRange: some View {
        HStack(spacing: 10) {
            Spacer()
            if model.preset == .custom {
                DatePicker("From", selection: Binding(
                    get: { model.range.start },
                    set: { model.setCustom(start: $0, end: model.range.end) }),
                    in: ...Date(), displayedComponents: .date)
                DatePicker("To", selection: Binding(
                    get: { model.range.end },
                    set: { model.setCustom(start: model.range.start, end: $0) }),
                    in: ...Date(), displayedComponents: .date)
            } else if model.range.days > 1 {
                Text(model.range.start.formatted(date: .abbreviated, time: .omitted) + " – "
                     + model.range.end.formatted(date: .abbreviated, time: .omitted))
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
        }
        .datePickerStyle(.compact)
        .font(Tellurion.font(.label))
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    /// The switch between time and API value, with the Codex prices editor beside it.
    private var apiSwitch: some View {
        HStack(spacing: 8) {
            if showDollars, !model.codexModels.isEmpty {
                Button {
                    editingRates = true
                } label: {
                    Text(model.unpricedCodexModels.isEmpty ? "Codex prices" : "Set Codex prices")
                }
                .buttonStyle(TellurionButtonStyle(prominent: !model.unpricedCodexModels.isEmpty))
                .popover(isPresented: $editingRates, arrowEdge: .bottom) {
                    CodexRatesEditor(models: model.codexModels, rates: $model.codexRates)
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
            Toggle(isOn: $showDollars.animation(Motion.settle)) {
                Text("API value").font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(showDollars ? Tellurion.gold : Tellurion.muted)
            }
            .toggleStyle(.switch)
            .tint(Tellurion.gold)
            .help("Show what this usage would cost at API prices instead of time")
        }
    }

    /// Codex's API value: "$7.12", "$7.12+ · 3 unpriced" when only some models have prices,
    /// or "not priced" when none do.
    private var codexValue: String {
        let unpriced = model.unpricedCodexModels.count
        let dollars = model.dollars(agent: "codex")
        if unpriced == 0 { return formatMoney(dollars) }
        if unpriced == model.codexModels.count { return "not priced" }
        return formatMoney(dollars) + "+ · \(unpriced) unpriced"
    }

    /// One of the figures across the top.
    private struct Tile {
        let symbol: String, title: String, value: String, detail: String
        init(_ symbol: String, _ title: String, _ value: String, _ detail: String) {
            self.symbol = symbol
            self.title = title
            self.value = value
            self.detail = detail
        }
    }

    private var tiles: some View {
        let sessions = model.sessions
        let files = Set(sessions.flatMap(\.files)).count
        let lines = sessions.map { FileNumber.sum($0.linesAdded, $0.linesRemoved) }.reduce(0, FileNumber.sum)
        let money = model.totalDollars
        var items = [
            Tile("dollarsign.circle.fill", "API value", formatMoney(money.input + money.output),
             "Claude \(formatMoney(model.dollars(agent: "claude")))"
                + (model.codexModels.isEmpty ? "" : " · Codex " + codexValue)),
        ]
        if !showDollars { items.removeAll() }
        items += [
            Tile("clock.fill", "Active time", formatDuration(model.totalActive), "\(sessions.count) session\(sessions.count == 1 ? "" : "s")"),
            Tile("text.bubble.fill", "Prompts", "\(sessions.map(\.prompts).reduce(0, +))", "\(sessions.map(\.toolCalls).reduce(0, +)) tool calls"),
            Tile("doc.text.fill", "Files changed", "\(files)", "\(formatCount(lines)) lines"),
            Tile("terminal.fill", "Commands", "\(sessions.map(\.commands).reduce(0, +))", "\(sessions.map(\.tests).reduce(0, +)) test runs"),
            Tile("arrow.down.circle.fill", "Tokens in", formatCount(sessions.map(\.tokensIn).reduce(0, FileNumber.sum)),
             showDollars ? "\(formatMoney(money.input)) at API prices" : "incl. cached context"),
            Tile("arrow.up.circle.fill", "Tokens out", formatCount(sessions.map(\.tokensOut).reduce(0, FileNumber.sum)),
             showDollars ? "\(formatMoney(money.output)) at API prices" : "written by agents"),
        ]
        // Seven tiles with the API value; keep them on one row in a normal-size window.
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: showDollars ? 138 : 160), spacing: 12)], spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title.uppercased()).font(Tellurion.font(.micro, weight: .semibold)).kerning(0.8).foregroundColor(Tellurion.muted)
                    Text(item.value).font(Tellurion.font(showDollars ? 23 : 26)).foregroundColor(index == 0 ? Tellurion.core : Tellurion.gold)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(item.detail).font(Tellurion.font(.micro)).foregroundColor(showDollars && item.title.hasPrefix("Tokens") ? Tellurion.gold.opacity(0.8) : Tellurion.dim)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                .padding(showDollars ? 12 : 14)
                .tellurionPanel(active: index == 0)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
    }

    private func card<Content: View>(_ title: String, _ symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TellurionSectionLabel(title)
            content()
        }
        .padding(14)
        .background(Rectangle().fill(Tellurion.panel.opacity(0.75)))
        .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).stroke(Tellurion.text.opacity(0.08)))
    }

    private var dailyChart: some View {
        let per = model.range.bucket == .month ? "month" : model.range.bucket == .weekOfYear ? "week" : "day"
        return card(showDollars ? "API value per \(per)" : "Active time per \(per)", "chart.bar.fill") {
            Chart(model.bars(dollars: showDollars)) { bar in
                BarMark(
                    x: .value("Day", bar.day, unit: model.range.bucket),
                    y: .value(showDollars ? "Dollars" : "Minutes", bar.minutes))
                .foregroundStyle(by: .value("Agent", bar.agent == "codex" ? "Codex" : "Claude Code"))
                .cornerRadius(4)
            }
            .chartForegroundStyleScale(["Claude Code": ActivityColors.claude, "Codex": ActivityColors.codex])
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(Tellurion.text.opacity(0.08))
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(showDollars ? formatMoney(amount) : formatDuration(amount * 60))
                        }
                    }
                }
            }
            .chartXAxis {
                switch model.range.bucket {
                case .month:
                    AxisMarks(values: .stride(by: .month, count: max(1, model.range.days / 365))) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits))
                    }
                case .weekOfYear:
                    AxisMarks(values: .stride(by: .weekOfYear, count: max(1, model.range.days / 120))) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    }
                default:
                    AxisMarks(values: .stride(by: .day, count: max(1, model.range.days / 10))) { _ in
                        AxisValueLabel(format: model.range.days > 14 ? .dateTime.month(.abbreviated).day()
                                                                     : .dateTime.weekday(.abbreviated).day())
                    }
                }
            }
            .frame(height: 210)
        }
    }

    private var agentSplit: some View {
        let claude = showDollars ? model.dollars(agent: "claude") : model.sessions.filter { $0.agent == "claude" }.map(model.active).reduce(0, +)
        let codex = showDollars ? model.dollars(agent: "codex") : model.sessions.filter { $0.agent == "codex" }.map(model.active).reduce(0, +)
        return card("By agent", "person.2.fill") {
            let total = max(claude + codex, 1)
            VStack(alignment: .leading, spacing: 14) {
                GeometryReader { geometry in
                    HStack(spacing: 2) {
                        Rectangle().fill(ActivityColors.claude)
                            .frame(width: max(4, geometry.size.width * claude / total))
                        Rectangle().fill(ActivityColors.codex)
                    }
                }
                .frame(height: 16)
                ForEach([("claude", claude), ("codex", codex)], id: \.0) { agent, seconds in
                    let kind = VerticalTabAgentKind(id: agent)
                    let list = model.sessions.filter { $0.agent == agent }
                    HStack(spacing: 10) {
                        AgentBadge(kind: kind, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kind.displayName).font(Tellurion.font(.body))
                            Text("\(list.count) sessions · \(list.map(\.prompts).reduce(0, +)) prompts")
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        }
                        Spacer()
                        Text(showDollars ? (agent == "codex" ? codexValue : formatMoney(seconds)) : formatDuration(seconds))
                            .font(Tellurion.font(.heading))
                            .foregroundColor(ActivityColors.agent(agent))
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 210)
        }
    }

    private var hourStrip: some View {
        let hours = model.byHour
        let peak = max(hours.max() ?? 1, 1)
        return card("When agents work", "clock.arrow.2.circlepath") {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(0..<24, id: \.self) { hour in
                        let level = hours[hour] / peak
                        Rectangle()
                            .fill(level == 0 ? Tellurion.line : Tellurion.gold.opacity(0.2 + level * 0.8))
                            .frame(height: 34)
                            .help("\(hour):00 · \(formatDuration(hours[hour]))")
                    }
                }
                HStack {
                    ForEach([0, 6, 12, 18, 23], id: \.self) { hour in
                        Text(hour == 0 ? "12am" : hour == 12 ? "12pm" : hour < 12 ? "\(hour)am" : "\(hour - 12)pm")
                            .font(Tellurion.font(.micro)).foregroundColor(Tellurion.muted)
                        if hour != 23 { Spacer() }
                    }
                }
            }
        }
    }

    /// Each model's tokens and what they'd cost at API prices, whichever way the window is
    /// showing the rest: this is where a model's own price is seen.
    private var modelsTable: some View {
        let rows = model.modelUse
        return card("Models", "cpu.fill") {
            if rows.isEmpty {
                Text("No model use in this period.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                if !rows.isEmpty {
                    GridRow {
                        Text("MODEL")
                        Text("INPUT").gridColumnAlignment(.trailing)
                        Text("FROM CACHE").gridColumnAlignment(.trailing)
                        Text("TO CACHE").gridColumnAlignment(.trailing)
                        Text("OUTPUT").gridColumnAlignment(.trailing)
                        Text("PER MILLION").gridColumnAlignment(.trailing)
                        Text("API VALUE").gridColumnAlignment(.trailing)
                    }
                    .font(Tellurion.font(.micro)).kerning(1.2).foregroundColor(Tellurion.dim)
                }
                ForEach(rows.prefix(12)) { row in
                    GridRow {
                        HStack(spacing: 7) {
                            Rectangle().fill(row.agent == "codex" ? ActivityColors.codex : ActivityColors.claude).frame(width: 6, height: 6)
                            Text(row.title).font(Tellurion.font(.body)).lineLimit(1)
                        }
                        Text(formatCount(row.fresh))
                        Text(formatCount(row.cached))
                        Text(row.agent == "codex" ? "" : formatCount(row.written))
                        Text(formatCount(row.output))
                        Text(row.rate ?? "no price").foregroundColor(row.rate == nil ? Tellurion.warn : Tellurion.muted)
                        Text(row.dollars.map(formatMoney) ?? "not priced")
                            .foregroundColor(row.dollars == nil ? Tellurion.warn : Tellurion.gold)
                    }
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !rows.isEmpty {
                Text("What this use would cost through the API, at each model's list price. A subscription isn't billed this way.")
                    .font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
            }
        }
    }

    private var projectsTable: some View {
        let projects = model.projects(dollars: showDollars)
        return card("Projects", "folder.fill") {
            if projects.isEmpty {
                Text("No agent activity in this period.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            }
            let peak = max(projects.first?.total ?? 1, showDollars ? 0.01 : 1)
            VStack(spacing: 10) {
                ForEach(projects.prefix(12)) { project in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Rectangle().fill(LocalhostProject(folder: project.name).color).frame(width: 6, height: 6)
                            Text(project.name).font(Tellurion.font(.body)).lineLimit(1)
                            Spacer()
                            Text("\(project.prompts) prompts · \(project.files) files · \(formatCount(project.lines)) lines")
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            Text(showDollars ? formatMoney(project.total) : formatDuration(project.total))
                                .font(Tellurion.font(.label))
                                .foregroundColor(showDollars ? Tellurion.gold : Tellurion.text)
                                .frame(width: 64, alignment: .trailing)
                        }
                        GeometryReader { geometry in
                            HStack(spacing: 1) {
                                Rectangle().fill(ActivityColors.claude).frame(width: geometry.size.width * project.claude / peak)
                                Rectangle().fill(ActivityColors.codex).frame(width: geometry.size.width * project.codex / peak)
                                Spacer(minLength: 0)
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
    }

    private var recentSessions: some View {
        card("Recent sessions", "list.bullet.rectangle.fill") {
            if model.sessions.isEmpty {
                Text("No sessions in this period.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            }
            VStack(spacing: 6) {
                ForEach(model.sessions.prefix(14)) { session in
                    ActivitySessionRow(session: session, active: model.active(session),
                                       dollars: showDollars ? model.dollars(session) : nil)
                }
            }
        }
    }
}

/// Prices for the Codex models in use, per million tokens. OpenAI's prices for them aren't
/// available on this Mac, so they're entered here once and remembered.
private struct CodexRatesEditor: View {
    let models: [(model: String, tokens: [Int])]
    @Binding var rates: [String: APIPricing.CodexRates]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Codex prices").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.gold)
            Text("Dollars per million tokens. Filled in from OpenAI's API pricing (Standard tier); change any of them, or price a model that isn't listed.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("MODEL")
                    Text("INPUT")
                    Text("CACHED")
                    Text("OUTPUT")
                }
                .font(Tellurion.font(.micro)).kerning(1.2).foregroundColor(Tellurion.dim)
                ForEach(models, id: \.model) { entry in
                    GridRow {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.model).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                            Text("\(formatCount(entry.tokens[0])) in · \(formatCount(entry.tokens[2])) out")
                                .font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
                        }
                        field(entry.model, \.input)
                        field(entry.model, \.cached)
                        field(entry.model, \.output)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 460)
        .background(Tellurion.panel)
    }

    private func field(_ model: String, _ key: WritableKeyPath<APIPricing.CodexRates, Double>) -> some View {
        TextField("$", value: Binding(
            get: { rates[model]?[keyPath: key] },
            set: { value in
                var rate = rates[model] ?? APIPricing.CodexRates(input: 0, cached: 0, output: 0)
                rate[keyPath: key] = value ?? 0
                if rate.input == 0 && rate.cached == 0 && rate.output == 0 { rates[model] = nil } else { rates[model] = rate }
            }), format: .number.precision(.fractionLength(0...3)))
            .textFieldStyle(.plain)
            .font(Tellurion.font(.label))
            .foregroundColor(Tellurion.gold)
            .padding(.horizontal, 6).frame(width: 64, height: 24)
            .background(Tellurion.ink)
            .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.lineStrong, lineWidth: 1))
    }
}

private struct ActivitySessionRow: View {
    let session: ActivitySession
    let active: Double
    /// Its API value, when the dashboard shows dollars.
    var dollars: Double?
    @State private var hovering = false
    private static let relative = RelativeDateTimeFormatter()

    var body: some View {
        HStack(spacing: 10) {
            AgentBadge(kind: session.kind, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.label).font(Tellurion.font(.label)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(session.project)
                    if let end = session.end {
                        Text("· " + Self.relative.localizedString(for: end, relativeTo: Date()))
                    }
                    if !session.files.isEmpty { Text("· \(session.files.count) files") }
                }
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if hovering, session.cwd != nil {
                Button("Resume") { resume() }
                    .controlSize(.small)
                    .help("Continue this session in a new tab")
            } else {
                Text(dollars.map(formatMoney) ?? formatDuration(active)).font(Tellurion.font(.label))
                    .foregroundColor(dollars == nil ? ActivityColors.agent(session.agent) : Tellurion.gold)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Rectangle().fill(Tellurion.text.opacity(hovering ? 0.07 : 0.03)))
        .onHover { hovering = $0 }
    }

    private func resume() {
        guard let cwd = session.cwd,
              let owner = TerminalWindows.front ?? TerminalWindows.all.first else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = cwd
        var backend = AgentResume.Backend.plain
        if session.onVenice {
            // Back on Venice, or not at all: plain Codex would send this work to another provider.
            let venice = VeniceAccount.shared
            guard let model = session.codexModel else { return venice.showProblem("This session doesn't say which Venice model it used.") }
            let isPrivate = venice.models.first { $0.id == model }?.isPrivate ?? true
            guard venice.prepareUseOrShowProblem(modelName: model, isPrivate: isPrivate) else { return }
            config.environmentVariables.merge(VeniceCodex.environment(model: model)) { $1 }
            backend = .venice(model: nil)
        } else if session.onLocal, let provider = session.codexProvider {
            // Back on the model on this Mac, or at least on its host: never on another provider.
            config.environmentVariables.merge(LocalCodex.environment(model: session.codexModel ?? "", provider: provider)) { $1 }
            backend = .local(provider: provider, model: session.codexModel)
        }
        // Nothing is typed for an id that isn't a session's.
        guard let line = AgentResume.line(session.kind, session: session.id, on: backend) else { return }
        config.initialInput = line
        if let surface = TerminalWindows.newTerminal(owner.ghostty, from: owner, config: config) {
            TerminalWindows.controller(for: surface)?.window?.makeKeyAndOrderFront(nil)
        }
    }
}
#endif
