#if os(macOS)
import SwiftUI

/// The lead agent's plan, for you to change before anything is done: reword a step, give it
/// to someone else, move it, take it out, add your own. Nothing is sent from here; **Run**
/// hands the steps back as you left them.
struct OrchestratorPlanSheet: View {
    let goal: String?
    /// Who a step can go to: the wired agents by name, then what may be started.
    let people: [String]
    let accent: Color
    let approve: ([OrchestratorPlan.Step]) -> Void
    let close: () -> Void
    @State private var steps: [OrchestratorPlan.Step]

    init(proposed: [OrchestratorPlan.Step], goal: String?, people: [String], accent: Color,
         approve: @escaping ([OrchestratorPlan.Step]) -> Void, close: @escaping () -> Void) {
        self.goal = goal
        self.people = people
        self.accent = accent
        self.approve = approve
        self.close = close
        _steps = State(initialValue: proposed)
    }

    private var ready: Bool { !OrchestratorPlan.checked(steps).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("The plan").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                if let goal {
                    Text(verbatim: OrchestratorTeams.clip(goal, 160)).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                        row(index, step)
                    }
                    Button {
                        guard steps.count < OrchestratorPlan.mostSteps else { return }
                        steps.append(OrchestratorPlan.Step())
                    } label: {
                        Label("Add a Step", systemImage: "plus")
                    }
                    .buttonStyle(TellurionButtonStyle())
                    .disabled(steps.count >= OrchestratorPlan.mostSteps)
                    .padding(.top, 2)
                }
                .padding(16)
            }
            Rectangle().fill(Tellurion.line).frame(height: 1)
            HStack(spacing: 10) {
                Text("Nothing is sent until you choose Run. The lead agent works to this plan from then on.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Not Now", action: close).keyboardShortcut(.cancelAction)
                    .buttonStyle(TellurionButtonStyle())
                    .help("Closes this; the plan keeps waiting")
                Button("Run") { approve(steps) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(!ready)
            }
            .padding(14)
        }
        .frame(width: 640, height: 520)
        .tint(accent)
        .tellurionWindow()
    }

    private func row(_ index: Int, _ step: OrchestratorPlan.Step) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(verbatim: "\(index + 1)").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.muted)
                .frame(width: 18, alignment: .trailing).padding(.top, 5)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    TextField("Who", text: binding(step.id, \.who))
                        .textFieldStyle(.plain).font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                        .accessibilityLabel("Who does step \(index + 1)")
                    if !people.isEmpty {
                        Menu {
                            ForEach(people, id: \.self) { name in
                                Button(name) { set(step.id) { $0.who = name } }
                            }
                        } label: {
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Give this step to a wired agent, or to one it starts")
                        .accessibilityLabel("Choose who does step \(index + 1)")
                    }
                }
                TextField("What they do", text: binding(step.id, \.task), axis: .vertical)
                    .textFieldStyle(.plain).font(Tellurion.font(.label)).foregroundColor(Tellurion.text).lineLimit(1...8)
                    .accessibilityLabel("What step \(index + 1) is")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
            HStack(spacing: 2) {
                icon("chevron.up", "Move step \(index + 1) up", off: index == 0) { move(index, by: -1) }
                icon("chevron.down", "Move step \(index + 1) down", off: index == steps.count - 1) { move(index, by: 1) }
                icon("xmark", "Take step \(index + 1) out", off: false) { steps.removeAll { $0.id == step.id } }
            }
            .padding(.top, 4)
        }
    }

    private func icon(_ symbol: String, _ label: String, off: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20)
        }
        .buttonStyle(.plain).foregroundColor(off ? Tellurion.dim.opacity(0.4) : Tellurion.muted)
        .disabled(off).help(label).accessibilityLabel(label)
    }

    private func binding(_ id: UUID, _ path: WritableKeyPath<OrchestratorPlan.Step, String>) -> Binding<String> {
        Binding(get: { steps.first { $0.id == id }?[keyPath: path] ?? "" },
                set: { value in set(id) { $0[keyPath: path] = value } })
    }

    private func set(_ id: UUID, _ change: (inout OrchestratorPlan.Step) -> Void) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        change(&steps[index])
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard steps.indices.contains(index), steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }
}

/// Shown in the orchestrator's window while a plan waits: what it is, and the way to it.
struct OrchestratorPlanStrip: View {
    let steps: [OrchestratorPlan.Step]
    let review: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet.clipboard").foregroundColor(Tellurion.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "It has a plan of \(OrchestratorPlan.count(steps))")
                    .font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                Text("Nothing is sent to an agent until you've looked it over.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Set Aside", action: dismiss)
                .buttonStyle(TellurionButtonStyle())
                .help("Stops here without doing any of it")
            Button("Review Plan…", action: review)
                .buttonStyle(TellurionButtonStyle(prominent: true))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.raised))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
    }
}
#endif
