#if os(macOS)
import SwiftUI

/// The top of the page: the one thing worth changing, under four weeks of nights.
struct DreamHero: View {
    let idea: DreamIdea?
    let days: [Int]
    let dreamt: Bool
    let watching: Int
    let step: String?
    let root: String
    let act: DreamPage.Actions
    @State private var details = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if days.contains(where: { $0 > 0 }) { DreamSky(days: days).frame(height: 88).padding(.horizontal, 24).padding(.top, 14) }
            VStack(alignment: .leading, spacing: 12) {
                if let step { thinking(step) } else if let idea { offer(idea) } else { quiet }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Tellurion.panel))
        .overlay(shape.strokeBorder(Tellurion.line, lineWidth: 1))
    }

    @ViewBuilder
    private func offer(_ idea: DreamIdea) -> some View {
        HStack(spacing: 6) {
            Text("The one thing to change").foregroundColor(Tellurion.gold)
            Text("·").foregroundColor(Tellurion.dim)
            Image(systemName: idea.kind.symbol).foregroundColor(Tellurion.muted)
            Text(idea.kind.title).foregroundColor(Tellurion.muted)
        }
        .font(Tellurion.font(.caption, weight: .semibold))
        headline(idea.title, idea.why)
        DreamIdeaDetails(idea: idea, root: root, brief: !details, act: act) { withAnimation(Motion.standard) { details.toggle() } }
    }

    @ViewBuilder
    private func headline(_ title: String, _ detail: String) -> some View {
        Text(title).font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text).fixedSize(horizontal: false, vertical: true)
        Text(detail).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text.opacity(0.82))
            .lineSpacing(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 640, alignment: .leading)
    }

    private func thinking(_ step: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ProgressView().controlSize(.small).padding(.top, 4)
            VStack(alignment: .leading, spacing: 6) {
                headline(step, "This takes a few seconds, longer the first time. You can leave the page.")
            }
        }
    }

    @ViewBuilder
    private var quiet: some View {
        if dreamt {
            headline("Nothing new to change", watching > 0 ? "It's keeping an eye on the \(watching == 1 ? "idea" : "\(watching) ideas") you took. The next dream looks at your new sessions."
                : "The next dream looks at your new sessions.")
        } else {
            headline("Find out what your sessions could teach you", "Dream Mode looks back over your work with agents: where you corrected them, what you do again and again, what you wait for. It suggests the one thing worth changing first, and later shows whether it helped.")
            VStack(alignment: .leading, spacing: 7) {
                promise("lock", "Your sessions are read on this Mac. One request to the model you pick turns what was found into ideas.")
                promise("hand.thumbsup", "Nothing is saved until you accept it, and you can take it back.")
            }
            .padding(.top, 2)
        }
    }

    private func promise(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 14)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted)
    }
}

/// Four weeks as a night sky: a star for each day, larger and brighter the more went wrong
/// or was put right that day.
struct DreamSky: View {
    let days: [Int]

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { space in
                let points = Self.points(days, in: space.size)
                Canvas { context, _ in
                    var path = Path()
                    path.addLines(points.map(\.at))
                    context.stroke(path, with: .color(Tellurion.lineStrong.opacity(0.55)), lineWidth: 1)
                    for point in points {
                        let size = point.size
                        let dot = Path(ellipseIn: CGRect(x: point.at.x - size / 2, y: point.at.y - size / 2, width: size, height: size))
                        if point.count > 0 {
                            let glow = size * 2.4
                            context.fill(Path(ellipseIn: CGRect(x: point.at.x - glow / 2, y: point.at.y - glow / 2, width: glow, height: glow)), with: .color(Tellurion.gold.opacity(0.13)))
                        }
                        context.fill(dot, with: .color(point.count > 0 ? Tellurion.gold.opacity(0.55 + 0.45 * point.share) : Tellurion.dim))
                    }
                }
                HStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { index, count in
                        Color.clear.contentShape(Rectangle()).help(Self.label(count, ago: days.count - 1 - index))
                    }
                }
            }
            HStack {
                Text("Four weeks ago")
                Spacer()
                Text("A star a day, larger when more was corrected, stopped or failed")
                Spacer()
                Text("Today")
            }
            .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(days.reduce(0, +)) moments in four weeks, \(days.suffix(7).reduce(0, +)) of them in the last seven days")
    }

    struct Star {
        var at: CGPoint
        var size: CGFloat
        var count: Int
        var share: Double
    }

    /// Higher the more there was, so the line reads as a chart too.
    static func points(_ days: [Int], in size: CGSize) -> [Star] {
        let most = Double(max(days.max() ?? 0, 1)), column = size.width / CGFloat(max(days.count, 1))
        return days.enumerated().map { index, count in
            let share = (Double(count) / most).squareRoot()
            return Star(at: CGPoint(x: column * (CGFloat(index) + 0.5), y: 13 + (size.height - 20) * (1 - share)),
                        size: count == 0 ? 2.5 : 4 + 5 * share, count: count, share: share)
        }
    }

    private static func label(_ count: Int, ago: Int) -> String {
        let day = ago == 0 ? "Today" : ago == 1 ? "Yesterday" : "\(ago) days ago"
        return count == 0 ? "\(day): nothing" : "\(day): \(count) moment\(count == 1 ? "" : "s")"
    }
}

/// How you worked these two weeks. Read without a model.
struct DreamWorkSection: View {
    let report: DreamReport?
    let looking: Bool
    @State var open: DreamMoment.Kind?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DreamHeading(title: "How you work", detail: report.flatMap { $0.sessions == 0 ? nil : "\($0.sessions) session\($0.sessions == 1 ? "" : "s") in the last two weeks" })
            if let report, report.sessions > 0 || !report.habits.isEmpty {
                ViewThatFits(in: .horizontal) {
                    stats(report.stats, across: 4).frame(minWidth: 780)
                    stats(report.stats, across: 2)
                }
                if !report.habits.isEmpty {
                    VStack(spacing: 0) { ForEach(kinds(report.habits), id: \.self) { kind in row(kind, report.habits.filter { $0.kind == kind }) } }
                }
            } else {
                Text(report != nil ? "No sessions of yours here in the last two weeks." : looking ? "Reading your sessions…" : "Your sessions haven't been read yet.")
                    .font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.muted)
            }
        }
    }

    private func stats(_ stats: [DreamReport.Stat], across: Int) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 16) {
            ForEach(Array(stride(from: 0, to: stats.count, by: across)), id: \.self) { start in
                GridRow { ForEach(stats[start..<min(start + across, stats.count)]) { DreamStatView(stat: $0) } }
            }
        }
    }

    private func kinds(_ habits: [DreamMoment]) -> [DreamMoment.Kind] {
        var seen = Set<DreamMoment.Kind>()
        return habits.map(\.kind).filter { seen.insert($0).inserted }
    }

    /// One kind of habit: its strongest case, and the rest once it's opened.
    private func row(_ kind: DreamMoment.Kind, _ habits: [DreamMoment]) -> some View {
        let isOpen = open == kind, more = habits.count > 1 || habits.contains { !$0.examples.isEmpty || $0.projects.count > 1 || $0.text.count > 110 }
        return VStack(alignment: .leading, spacing: 10) {
            Button { if more { withAnimation(Motion.standard) { open = isOpen ? nil : kind } } } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: kind.symbol).font(.system(size: 13)).foregroundColor(Tellurion.muted).frame(width: 20).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                        if !isOpen, let first = habits.first { words(first).lineLimit(1) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if !isOpen {
                        Text(habits.count > 1 ? "\(habits.count) of these" : "\(habits.first?.times ?? 0) times").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    }
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.dim)
                        .padding(.top, 3).opacity(more ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { ForEach(habits, id: \.key) { opened($0) } }.padding(.leading, 32)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Tellurion.line).frame(height: 1) }
    }

    private func words(_ habit: DreamMoment) -> some View {
        Text(verbatim: habit.text).font(habit.kind.isCommand ? Tellurion.mono(.label) : Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted)
    }

    private func opened(_ habit: DreamMoment) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                words(habit).foregroundColor(Tellurion.text).lineLimit(4).textSelection(.enabled)
                ForEach(Array(habit.examples.enumerated()), id: \.offset) { Text(verbatim: $0.element).lineLimit(2).foregroundColor(Tellurion.muted) }
                if !habit.projects.isEmpty { Text("In \(habit.projects.prefix(6).joined(separator: ", "))").foregroundColor(Tellurion.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text("\(habit.times)×").font(Tellurion.mono(.label)).foregroundColor(Tellurion.muted).padding(.trailing, 21)
        }
        .font(Tellurion.font(.label, weight: .regular))
    }
}

struct DreamStatView: View {
    let stat: DreamReport.Stat

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(stat.text(stat.now)).font(Tellurion.font(.large, weight: .semibold)).monospacedDigit().foregroundColor(Tellurion.text)
            Text(stat.title).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            if let before = stat.before {
                HStack(spacing: 4) {
                    if let better = stat.isBetter { Image(systemName: better ? "arrow.down.right" : "arrow.up.right").font(.system(size: 9, weight: .bold)) }
                    Text(stat.isBetter == nil ? "about the same as before" : "from \(stat.text(before)) the two weeks before")
                }
                .font(Tellurion.font(.caption)).foregroundColor(stat.isBetter == true ? Tellurion.live : Tellurion.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
#endif
