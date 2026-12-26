#if os(macOS)
import AppKit
import SwiftUI

enum ExperimentWindow {
    static let windowID = "experiment-lab"

    static func show(folder: String?) {
        guard TellurionSettings.isOn(.experiments) else { return }
        AgentToolWindows.show(id: windowID, title: "Experiment Lab", size: NSSize(width: 900, height: 720)) { page(folder: folder) }
    }

    static func page(folder: String?) -> some View { ExperimentLabView(folder: folder) }

    /// The command palette's entry.
    static func paletteOption(folder: String?) -> CommandOption? {
        guard TellurionSettings.isOn(.experiments) else { return nil }
        return CommandOption(title: "Experiment Lab", description: "Improve one number, one attempt at a time",
                             leadingIcon: "chart.line.downtrend.xyaxis") { show(folder: folder) }
    }
}

private struct ExperimentLabView: View {
    let folder: String?
    @ObservedObject private var lab = ExperimentLab.shared
    /// The talk again, once there are results to look at.
    @State private var talk = false
    @State private var deleting = false
    @FocusState private var writing: Bool

    private static let column: CGFloat = 720
    private static let bottom = "bottom"

    private var hasResults: Bool { lab.record?.run.map { $0.state != .ready } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if hasResults, !talk, let run = lab.record?.run {
                ScrollView {
                    ExperimentResults(run: run, problem: lab.problem, start: lab.start, stop: lab.stop, open: lab.openCopy)
                        .frame(maxWidth: 900).padding(20).frame(maxWidth: .infinity)
                }
            } else {
                conversation
                composer
            }
        }
        .background(Tellurion.ink)
        .onAppear {
            lab.open(folder: folder)
            writing = true
        }
        .confirmationDialog("Delete this experiment?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { lab.delete() }
        } message: {
            Text("Its copy of the project and its branch go too, with every change it kept.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(lab.record?.title ?? "Experiment Lab").font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                Text(((lab.record?.folder ?? folder ?? "") as NSString).abbreviatingWithTildeInPath)
                    .font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            if hasResults {
                Button(talk ? "Results" : "The Talk") { talk.toggle() }.buttonStyle(TellurionButtonStyle())
            }
            Menu {
                Button("New Experiment") {
                    talk = false
                    lab.new()
                }
                .disabled(lab.isBusy)
                if !lab.earlier.isEmpty {
                    Divider()
                    ForEach(lab.earlier.prefix(12)) { record in
                        Button(String(record.title.prefix(60))) {
                            talk = false
                            lab.show(record.id)
                        }
                        .disabled(lab.isBusy)
                    }
                }
                if lab.record != nil {
                    Divider()
                    Button("Delete This Experiment…") { deleting = true }.disabled(lab.isBusy)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundColor(Tellurion.muted)
                    .frame(width: 26, height: 22).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Experiments")
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if lab.record == nil { ExperimentWelcome { lab.send($0, folder: folder) } }
                    ForEach(lab.record?.messages ?? []) { ExperimentMessage(message: $0) }
                    if let turn = lab.turn {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(turn.work.last.map { "Looking · \($0.text)" } ?? "Thinking")
                                .font(Tellurion.font(.label)).foregroundColor(Tellurion.core).lineLimit(1)
                            let text = ExperimentPlan.find(in: turn.text).text
                            if !text.isEmpty { AgentChatText(text: text, live: true).equatable() }
                        }
                    }
                    if !lab.isTalking, !hasResults, let plan = lab.record?.plan {
                        ExperimentPlanCard(plan: lab.record?.run?.plan ?? plan, start: lab.record?.run?.start, preparing: lab.preparing,
                                           measure: lab.measure, begin: lab.start, stop: lab.stop, setLimits: lab.setLimits)
                    }
                    if let problem = lab.problem {
                        Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .frame(maxWidth: Self.column, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 18)
                .frame(maxWidth: .infinity)
            }
            .onAppear { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            .onChange(of: lab.record) { _ in proxy.scrollTo(Self.bottom, anchor: .bottom) }
            .onChange(of: lab.turn) { _ in proxy.scrollTo(Self.bottom, anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(lab.record == nil ? "What would you like to be better?" : "Answer, or ask for a change to the plan", text: $lab.draft, axis: .vertical)
                .textFieldStyle(.plain).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text)
                .lineLimit(1...8).focused($writing)
                .onSubmit { lab.send(lab.draft, folder: folder) }
            HStack(spacing: 10) {
                Menu {
                    Button(lab.model.isEmpty ? "✓ Claude Code's own choice" : "Claude Code's own choice") { lab.model = "" }
                    Divider()
                    ForEach(AgentChatEngine.claude.models, id: \.id) { model in
                        Button(lab.model == model.id ? "✓ \(model.title)" : model.title) { lab.model = model.id }
                    }
                } label: {
                    Text(AgentChatEngine.claude.models.first { $0.id == lab.model }.map { "Claude Code · \($0.title)" } ?? "Claude Code")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("The model that advises you and makes the attempts")
                if let spent = lab.record?.advisorDollars, spent >= 0.005 {
                    Text(String(format: "$%.2f for the talk", spent)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
                        .help("At API prices")
                }
                Spacer(minLength: 4)
                if lab.isTalking {
                    Button("Stop") { lab.stop() }.buttonStyle(TellurionButtonStyle())
                } else {
                    Button("Send") { lab.send(lab.draft, folder: folder) }
                        // The plan's own button is the gold one while there's a plan.
                        .buttonStyle(TellurionButtonStyle(prominent: lab.record?.plan == nil))
                        .disabled(lab.isBusy || lab.draft.allSatisfy(\.isWhitespace))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
            .stroke(writing ? Tellurion.lineStrong : Tellurion.line, lineWidth: 1))
        .frame(maxWidth: Self.column)
        .padding(.horizontal, 22).padding(.bottom, 16).padding(.top, 6)
        .frame(maxWidth: .infinity)
    }
}

struct ExperimentWelcome: View {
    let send: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What would you like to be better?").font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text)
            Text("Say it in your own words. An advisor looks at your project and helps you find the one number that shows it. Then an agent tries one change after another in a copy, and only what improves the number is kept.")
                .font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ExperimentAdvisor.starters, id: \.self) { starter in
                    Button { send(starter) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.gold)
                            Text(starter).font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.text)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 10)
        }
        .padding(.top, 24)
    }
}

private struct ExperimentMessage: View {
    let message: AgentChatMessage

    var body: some View {
        if message.role == .you {
            HStack {
                Spacer(minLength: 60)
                Text(message.text).font(Tellurion.font(.body, weight: .regular)).foregroundColor(Tellurion.text).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty { AgentChatText(text: message.text).equatable() }
                if let problem = message.problem {
                    Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// What was agreed, in full, before anything runs: first to measure where things stand, then,
/// with that number in hand, to set the limits and start.
struct ExperimentPlanCard: View {
    let plan: ExperimentPlan
    /// Where things stand, once measured.
    let start: ExperimentNumber?
    let preparing: Bool
    let measure: () -> Void
    let begin: () -> Void
    let stop: () -> Void
    let setLimits: ((inout ExperimentPlan) -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                label("The goal")
                Text(plan.goal).font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 10) {
                row("The number") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(plan.number).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                        Label(plan.better == .lower ? "lower is better" : "higher is better", systemImage: plan.better == .lower ? "arrow.down" : "arrow.up")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    }
                    command(plan.measure)
                    if plan.reading == .seconds { note("How long this takes is the number.") }
                }
                if !plan.guards.isEmpty {
                    row("Must still work") {
                        // By place: were two to share a name, one's command would be shown for both.
                        ForEach(Array(plan.guards.enumerated()), id: \.offset) { _, item in
                            Text(item.name).font(Tellurion.font(.body)).foregroundColor(Tellurion.text)
                            command(item.command)
                        }
                    }
                }
                row("May change") {
                    ForEach(Array(plan.mayChange.enumerated()), id: \.offset) { _, path in command(path == "." ? "Anything in the folder" : path) }
                    let exposed = plan.exposed
                    if !exposed.isEmpty {
                        Text("Attempts may change \(exposed.prefix(4).joined(separator: ", ")), which the commands above use. If that's what does the measuring, ask the advisor to leave it out.")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let start {
                    row("Now") {
                        Text(ExperimentFormat.value(start.typical, plan.unit)).font(Tellurion.font(.large, weight: .semibold)).foregroundColor(Tellurion.text)
                        if start.wobble == 0 {
                            note("The same each of \(start.samples.count) times.")
                        } else {
                            Text("Moves by ±\(ExperimentFormat.value(start.wobble, plan.unit)) on its own. " + (start.isSteady
                                 ? "An attempt has to gain more than that." : "That's a lot: only a large gain could be told apart. Ask the advisor for a steadier number."))
                                .font(Tellurion.font(.caption)).foregroundColor(start.isSteady ? Tellurion.muted : Tellurion.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    row("At most") { limits }
                }
            }
            HStack(spacing: 10) {
                if preparing {
                    PixelSpinner()
                    Text("Measuring in a copy of your project").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    Spacer()
                    Button("Stop", action: stop).buttonStyle(TellurionButtonStyle())
                } else if start == nil {
                    Button("Measure Where It Stands", action: measure).buttonStyle(TellurionButtonStyle(prominent: true))
                    note("Runs the commands above in a copy of your last commit. No model is used.")
                } else {
                    Button("Start the Experiment", action: begin).buttonStyle(TellurionButtonStyle(prominent: true))
                    note("Claude Code changes files in the copy, and the commands above run its code on this Mac. Your own folder isn't touched.")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.lineStrong, lineWidth: 1))
    }

    private var limits: some View {
        HStack(spacing: 18) {
            Stepper(value: Binding(get: { plan.attempts }, set: { new in setLimits { $0.attempts = new } }), in: 1...ExperimentPlan.mostAttempts) {
                Text("\(plan.attempts) attempt\(plan.attempts == 1 ? "" : "s")")
            }
            Stepper(value: Binding(get: { plan.minutes }, set: { new in setLimits { $0.minutes = new } }), in: 15...ExperimentPlan.mostMinutes, step: 15) {
                Text("\(plan.minutes) min")
            }
            Stepper(value: Binding(get: { plan.dollars ?? 0 }, set: { new in setLimits { $0.dollars = new > 0 ? new : nil } }), in: 0...1000, step: 1) {
                Text(plan.dollars.map(ExperimentFormat.dollars) ?? "No spending limit")
            }
            .help("At API prices. On a Claude plan, attempts use your plan's limits instead.")
        }
        .font(Tellurion.font(.body)).foregroundColor(Tellurion.text).fixedSize()
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func command(_ text: String) -> some View {
        Text(verbatim: AgentTools.visible(text)).font(Tellurion.mono(.label)).foregroundColor(Tellurion.muted)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        GridRow {
            label(title).frame(width: 100, alignment: .leading).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3, content: content).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// How it's going, or how it went.
struct ExperimentResults: View {
    let run: ExperimentRun
    let problem: String?
    let start: () -> Void
    let stop: () -> Void
    let open: () -> Void
    @State private var selected: Int?

    private func value(_ number: ExperimentNumber) -> String { ExperimentFormat.value(number.typical, run.plan.unit) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.plan.number).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(value(run.bestNumber)).font(Tellurion.font(.display, weight: .semibold)).foregroundColor(Tellurion.text)
                        if run.best != run.base, let change = run.bestNumber.change(from: run.start) {
                            Label("\(abs(change).formatted(.percent.precision(.fractionLength(0)))) \(change < 0 ? "lower" : "higher")",
                                  systemImage: change < 0 ? "arrow.down" : "arrow.up")
                                .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.live)
                        }
                    }
                    Text(run.best == run.base ? "Nothing has beaten the start yet" : "from \(value(run.start))")
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
                Spacer(minLength: 0)
                figure("\(run.spend.attempts) of \(run.plan.attempts)", "attempts")
                figure("\(run.spend.minutes) of \(run.plan.minutes)", "minutes")
                figure(String(format: "$%.2f", run.spend.dollars), run.plan.dollars.map { "of " + ExperimentFormat.dollars($0) } ?? "spent")
            }
            VStack(alignment: .leading, spacing: 8) {
                ExperimentChart(run: run, selected: $selected).frame(height: 230)
                HStack(spacing: 16) {
                    legend(.kept, "Kept")
                    legend(.dropped, "Dropped")
                    legend(.failed, "Failed")
                    HStack(spacing: 5) {
                        Rectangle().fill(Tellurion.gold).frame(width: 14, height: 2)
                        Text("Best so far")
                    }
                }
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
            HStack(spacing: 10) {
                if run.state == .running {
                    PixelSpinner()
                    Text(run.note).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                    Spacer()
                    Button("Stop", action: stop).buttonStyle(TellurionButtonStyle())
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.note).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                        if let verdict { Text(verdict).font(Tellurion.font(.caption)).foregroundColor(run.confirmed?.holds == false ? Tellurion.warn : Tellurion.muted) }
                        if let problem { Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if run.spend.reached(run.plan) == nil { Button("Go On", action: start).buttonStyle(TellurionButtonStyle()) }
                    if run.best != run.base {
                        Button("Open the Result", action: open).buttonStyle(TellurionButtonStyle(prominent: true))
                            .help("A terminal tab in the copy, on the branch \(run.branch), with a commit for each change that was kept")
                    }
                }
            }
            .frame(minHeight: 34)
            if !run.attempts.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(run.attempts.reversed()) { attempt in
                        ExperimentAttemptRow(attempt: attempt, unit: run.plan.unit, open: attempt.id == selected) {
                            selected = selected == attempt.id ? nil : attempt.id
                        }
                        Rectangle().fill(Tellurion.line).frame(height: 1)
                    }
                }
            }
        }
    }

    private var verdict: String? {
        guard let again = run.confirmed else { return run.best == run.base ? nil : "The kept changes are on the branch \(run.branch)." }
        return again.holds
            ? "Measured again at the end: \(value(again.start)) before, \(value(again.best)) after. The gain holds."
            : "Measured again at the end: \(value(again.start)) before, \(value(again.best)) after. The gain can't be told from chance."
    }

    private func figure(_ value: String, _ name: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value).font(Tellurion.mono(.body)).foregroundColor(Tellurion.text)
            Text(name).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
        }
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
    }

    private func legend(_ outcome: ExperimentAttempt.Outcome, _ name: String) -> some View {
        HStack(spacing: 3) {
            ExperimentMark(outcome: outcome)
            Text(name)
        }
    }
}

private struct ExperimentAttemptRow: View {
    let attempt: ExperimentAttempt
    let unit: String
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 10) {
                Text("\(attempt.id)").font(Tellurion.mono(.label)).foregroundColor(Tellurion.dim).frame(width: 24, alignment: .trailing)
                ExperimentMark(outcome: attempt.outcome).frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(attempt.idea).font(Tellurion.font(.body)).foregroundColor(Tellurion.text).lineLimit(open ? nil : 1)
                    Text("\(attempt.outcome.rawValue.capitalized) · \(attempt.reason)").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .lineLimit(open ? nil : 1)
                    if open, !attempt.files.isEmpty {
                        Text(verbatim: attempt.files.prefix(12).joined(separator: "\n")).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(attempt.number.map { ExperimentFormat.value($0.typical, unit) } ?? "–")
                    .font(Tellurion.mono(.body)).foregroundColor(attempt.outcome == .kept ? Tellurion.live : Tellurion.muted)
            }
            .padding(.vertical, 8)
            .background(open ? Tellurion.raised.opacity(0.5) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
