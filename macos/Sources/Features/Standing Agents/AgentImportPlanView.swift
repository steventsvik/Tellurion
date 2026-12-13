#if os(macOS)
import SwiftUI

/// The plan for bringing an agent over from another app, to look over before anything is
/// made: what comes, each line to tick or leave, and what stays behind with why.
struct AgentImportPlanView: View {
    let source: AgentImports.Found
    @State var task: ScheduledTask
    let cancel: () -> Void
    /// The agent to make, and the lines that were ticked.
    let done: (ScheduledTask, Set<String>) -> Void

    @State private var chosen: Set<String> = []
    @State private var tried = false

    private var plan: (items: [AgentImports.Item], behind: [(title: String, detail: String)]) { AgentImports.plan(for: source) }

    var body: some View {
        let plan = plan
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 12) {
                        AgentCharacterView(character: task.look, pixel: 4)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.raised))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Import from \(source.app)").font(Tellurion.font(.title, weight: .semibold)).foregroundColor(Tellurion.text)
                            Text("This makes a new agent here from your \(source.app) one\(source.profile.map { " (\($0))" } ?? ""). The old one is only read: nothing in it changes, and it keeps working where it is.")
                                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Name").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                            TextField(source.name, text: $task.name).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Runs on").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                            Picker("", selection: $task.agent) {
                                ForEach(StartableAgent.offered(keeping: task.agent)) { agent in
                                    Text(agent.title).tag(agent.id)
                                }
                            }
                            .labelsHidden().pickerStyle(.menu).fixedSize()
                        }
                    }
                    if task.agent == AgentImports.engineID(ofApp: source.app) {
                        Text(source.app == "Hermes"
                             ? "On \(source.app) itself it keeps its own persona, memory and skills in every chat, so only its notes are worth bringing."
                             : "On \(source.app) itself it starts as this agent, with the tools and model its own file gives it. On another agent, its instructions come over as its persona.")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        TellurionSectionLabel("Comes over")
                        if plan.items.isEmpty {
                            Text("Nothing to bring: this agent has no persona, notes or abilities of its own yet. It still comes over by name.")
                                .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(plan.items) { item in
                            Toggle(isOn: Binding(get: { chosen.contains(item.id) },
                                                 set: { if $0 { chosen.insert(item.id) } else { chosen.remove(item.id) } })) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: item.title).font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                                    Text(verbatim: item.detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.leading, 4)
                            }
                            .toggleStyle(.checkbox)
                            .padding(.vertical, 3)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        TellurionSectionLabel("Stays behind")
                        ForEach(Array(plan.behind.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "minus").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.muted).frame(width: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: line.title).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                                    Text(verbatim: line.detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(Tellurion.line).frame(height: 1)
            HStack(spacing: 8) {
                if tried, let problem = task.problem {
                    Text(verbatim: problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                } else {
                    Text("\(chosen.count) of \(plan.items.count) selected. Keys and logins are never copied.")
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
                Spacer()
                Button("Not Now", action: cancel).buttonStyle(TellurionButtonStyle()).keyboardShortcut(.cancelAction)
                Button(chosen.isEmpty ? "Import" : chosen.count == 1 ? "Import 1 Item" : "Import \(chosen.count) Items") {
                    tried = true
                    var saved = task
                    saved.name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard saved.problem == nil else { return }
                    done(saved, chosen)
                }
                .buttonStyle(TellurionButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .onAppear { chosen = Set(plan.items.map(\.id)) }
    }
}
#endif
