#if os(macOS)
import Charts
import SwiftUI

/// Every attempt at the number, with the best so far as a line through them. Drawn again only
/// when an attempt ends: nothing here animates by itself.
struct ExperimentChart: View {
    let run: ExperimentRun
    @Binding var selected: Int?

    private struct Best: Identifiable {
        let id: Int
        let value: Double
    }

    /// The best after each attempt, starting from the start.
    private var bests: [Best] {
        var best = run.start.typical
        return [Best(id: 0, value: best)] + run.attempts.map { attempt in
            if attempt.outcome == .kept, let number = attempt.number { best = number.typical }
            return Best(id: attempt.id, value: best)
        }
    }

    var body: some View {
        let bests = bests
        let last = max(run.attempts.last?.id ?? 0, min(run.plan.attempts, 8))
        Chart {
            RuleMark(y: .value("Start", run.start.typical))
                .foregroundStyle(Tellurion.text.opacity(0.18))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            ForEach(bests) { point in
                LineMark(x: .value("Attempt", point.id), y: .value(run.plan.number, point.value))
                    .foregroundStyle(Tellurion.gold)
                    .interpolationMethod(.stepEnd)
                    .lineStyle(StrokeStyle(lineWidth: 1.8))
            }
            ForEach(run.attempts) { attempt in
                PointMark(x: .value("Attempt", attempt.id),
                          y: .value(run.plan.number, attempt.number?.typical ?? bests.first { $0.id == attempt.id }?.value ?? run.start.typical))
                    .symbol { ExperimentMark(outcome: attempt.outcome, selected: attempt.id == selected) }
            }
        }
        .chartXScale(domain: -0.3...(Double(last) + 0.5))
        .chartYScale(domain: Self.range(run))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: min(last, 10))) { value in
                AxisValueLabel { if let n = value.as(Int.self) { Text(n == 0 ? "Start" : "\(n)") } }
                    .font(Tellurion.font(.micro)).foregroundStyle(Tellurion.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Tellurion.text.opacity(0.06))
                AxisValueLabel { if let n = value.as(Double.self) { Text(ExperimentFormat.value(n, run.plan.unit)) } }
                    .font(Tellurion.font(.micro)).foregroundStyle(Tellurion.dim)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { place in
                    guard let x: Double = proxy.value(atX: place.x - geometry[proxy.plotAreaFrame].origin.x) else { return }
                    selected = run.attempts.min { abs(Double($0.id) - x) < abs(Double($1.id) - x) }?.id
                }
            }
        }
        .accessibilityLabel("\(run.plan.number) by attempt")
        .accessibilityValue(Self.spoken(run))
    }

    /// The values with room above and below; a flat line sits in the middle.
    static func range(_ run: ExperimentRun) -> ClosedRange<Double> {
        let values = [run.start.typical] + run.attempts.compactMap { $0.number?.typical }
        let low = values.min() ?? 0, high = values.max() ?? 1
        let room = high > low ? (high - low) * 0.15 : max(abs(high) * 0.1, 1)
        // A number that can't be negative isn't drawn as if it could.
        return (low >= 0 ? max(low - room, 0) : low - room)...(high + room)
    }

    static func spoken(_ run: ExperimentRun) -> String {
        let kept = run.attempts.filter { $0.outcome == .kept }.count
        return "Started at \(ExperimentFormat.value(run.start.typical, run.plan.unit)), best \(ExperimentFormat.value(run.bestNumber.typical, run.plan.unit)), \(kept) of \(run.attempts.count) attempts kept"
    }
}

/// An attempt's mark: its shape says how it went as much as its color does.
struct ExperimentMark: View {
    let outcome: ExperimentAttempt.Outcome
    var selected = false

    var body: some View {
        Image(systemName: outcome == .kept ? "checkmark.circle.fill" : outcome == .dropped ? "circle" : "xmark")
            .font(.system(size: outcome == .kept ? 13 : 10, weight: .semibold))
            .foregroundColor(outcome == .kept ? Tellurion.live : outcome == .dropped ? Tellurion.muted : Tellurion.warn)
            .background(Circle().fill(Tellurion.ink))
            .padding(3)
            .overlay(Circle().stroke(selected ? Tellurion.gold : .clear, lineWidth: 1.5))
    }
}
#endif
