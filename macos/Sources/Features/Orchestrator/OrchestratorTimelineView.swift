#if os(macOS)
import SwiftUI

/// A run, turn by turn: what the lead agent decided, what it did, what came back, and what
/// each turn's thinking took and cost. The same view shows the run that's going and one
/// from earlier.
struct OrchestratorTimelineView: View {
    let run: OrchestratorRun
    let accent: Color

    var body: some View {
        let rows = OrchestratorTimeline.rows(run)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(verbatim: OrchestratorTimeline.summary(run))
                            .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                        Spacer(minLength: 8)
                        Text(verbatim: run.header.started.formatted(date: .abbreviated, time: .shortened))
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .accessibilityElement(children: .combine)
                    if run.hasUnpricedTurns, !run.turns.isEmpty {
                        Text("Some turns have no cost here: their model has no price Tellurion knows, or didn't say what it used.")
                            .font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
                            .padding(.horizontal, 16).padding(.bottom, 4)
                    }
                    if let plan = run.plan, !plan.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("The plan you approved").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                            Text(verbatim: OrchestratorPlan.text(plan)).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
                        .padding(.horizontal, 16).padding(.bottom, 10)
                        .accessibilityElement(children: .combine)
                    }
                    ForEach(rows) { row in
                        turn(row, last: row.id == rows.last?.id).id(row.id)
                    }
                }
                .padding(.bottom, 10)
            }
            .onChange(of: rows.last?.id) { last in
                if let last { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    private func turn(_ row: OrchestratorTimeline.Row, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // The line down the side, with a dot for each turn.
            VStack(spacing: 0) {
                Circle().fill(row.turn == 0 ? Tellurion.muted : accent).frame(width: 7, height: 7).padding(.top, 5)
                if !last { Rectangle().fill(Tellurion.text.opacity(0.1)).frame(width: 1).frame(maxHeight: .infinity) }
            }
            .frame(width: 7)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(row.turn == 0 ? "You" : "Turn \(row.turn)")
                        .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                    if let cost = row.cost {
                        Text(verbatim: cost).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    }
                    Spacer(minLength: 0)
                }
                ForEach(row.asked.indices, id: \.self) { line(row.asked[$0], Tellurion.text) }
                ForEach(row.said.indices, id: \.self) { line(row.said[$0], Tellurion.text) }
                ForEach(row.did.indices, id: \.self) { marked("arrow.turn.down.right", row.did[$0], Tellurion.muted) }
                ForEach(row.heard.indices, id: \.self) { marked("circle.fill", row.heard[$0], Tellurion.dim, small: true) }
                ForEach(row.problems.indices, id: \.self) { marked("exclamationmark.triangle.fill", row.problems[$0], Tellurion.warn) }
                if let agents = row.agentCost {
                    marked("dollarsign.circle", agents, Tellurion.muted).help("What each agent's own session used on this turn's work, at API prices")
                }
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    private func line(_ text: String, _ color: Color) -> some View {
        Text(verbatim: text).font(Tellurion.font(.label)).foregroundColor(color)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private func marked(_ symbol: String, _ text: String, _ color: Color, small: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: small ? 4 : 8, weight: .semibold)).foregroundColor(color).frame(width: 10)
            Text(verbatim: text).font(Tellurion.font(.label)).foregroundColor(color)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

/// An earlier run, opened to read.
struct OrchestratorPastRunView: View {
    let run: OrchestratorRun
    let accent: Color
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: OrchestratorTeams.clip(run.header.goal, 120)).font(Tellurion.font(.body, weight: .semibold))
                        .foregroundColor(Tellurion.text).lineLimit(2)
                    Text(verbatim: OrchestratorTimeline.outcome(run)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                }
                Spacer(minLength: 8)
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            OrchestratorTimelineView(run: run, accent: accent)
        }
        .frame(width: 560, height: 520)
        .tellurionWindow()
    }
}
#endif
