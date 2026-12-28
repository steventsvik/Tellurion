#if os(macOS)
import AppKit
import SwiftUI

/// A team about to be made.
struct TeamDraft: Identifiable {
    let id = UUID()
    /// Its folder, or nil until one is picked.
    var root: String?
    /// The agents to start with, already ticked.
    var agents: Set<UUID> = []
}

/// Asks for a new team's folder, its manager's name and which open agents join it. Only the
/// ones ticked do.
struct NewTeamSheet: View {
    @ObservedObject var state: TeamsPageState
    let close: () -> Void
    @State private var root: String
    @State private var name = ""
    @State private var picked: Set<UUID>
    @State private var folders: [String]
    @State private var problem: String?
    /// The agents that were picked to come, wherever they are.
    private let brought: Set<UUID>

    init(state: TeamsPageState, draft: TeamDraft, close: @escaping () -> Void) {
        self.state = state
        self.close = close
        var folders = state.all.foldersWithoutTeam()
        if let root = draft.root, !folders.contains(root), !state.all.has(root: root) { folders.insert(root, at: 0) }
        let root = draft.root.flatMap { folders.contains($0) ? $0 : nil } ?? folders.first ?? ""
        brought = draft.agents
        _folders = State(initialValue: folders)
        _root = State(initialValue: root)
        _picked = State(initialValue: draft.agents.isEmpty ? Self.ticked(in: root, of: state) : draft.agents)
    }

    private static func agents(in root: String, of state: TeamsPageState) -> [TeamMember] {
        state.folders.first { $0.root == root }?.agents ?? []
    }

    /// The ones ticked to begin with: as many of the folder's as a team holds.
    private static func ticked(in root: String, of state: TeamsPageState) -> Set<UUID> {
        Set(agents(in: root, of: state).prefix(OrchestratorTeams.maxAgents).map(\.id))
    }

    private var agents: [TeamMember] {
        let here = Self.agents(in: root, of: state)
        return here + brought.filter { id in !here.contains { $0.id == id } }.compactMap(state.member).sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New team").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            VStack(alignment: .leading, spacing: 5) {
                Text("Folder").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                HStack(spacing: 8) {
                    if !folders.isEmpty {
                        Picker("Folder", selection: $root) {
                            ForEach(folders, id: \.self) { Text(verbatim: ProjectPath.title($0)).tag($0) }
                        }
                        .labelsHidden()
                    }
                    Button("Choose…", action: choose).buttonStyle(TellurionButtonStyle())
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Manager's name").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                TextField(root.isEmpty ? "Manager" : ManagerName.standard(folder: root), text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: name) { if $0.count > ManagerName.longest { name = String($0.prefix(ManagerName.longest)) } }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Agents").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
                if agents.isEmpty {
                    Text("No open agents here without a team. The manager can start its own.")
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(agents) { agent in
                                Toggle(isOn: Binding(get: { picked.contains(agent.id) }, set: { on in if on { picked.insert(agent.id) } else { picked.remove(agent.id) } })) {
                                    Text(verbatim: [agent.name, agent.worktree].compactMap { $0 }.joined(separator: " · "))
                                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.text).lineLimit(1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
                }
            }
            if picked.count > OrchestratorTeams.maxAgents {
                Text("A team holds \(OrchestratorTeams.maxAgents) agents, and \(picked.count) are ticked.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
            }
            if let problem { Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: close).buttonStyle(TellurionButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Create Team", action: create).buttonStyle(TellurionButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(root.isEmpty || picked.count > OrchestratorTeams.maxAgents)
            }
        }
        .padding(20).frame(width: 380)
        .tellurionWindow()
        .onChange(of: root) { next in picked = brought.isEmpty ? Self.ticked(in: next, of: state) : brought }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let chosen = state.all.root(of: url.path)
            if state.all.has(root: chosen) {
                problem = "\(ProjectPath.title(chosen)) already has a team. A folder has one."
                return
            }
            problem = nil
            if !folders.contains(chosen) { folders.insert(chosen, at: 0) }
            root = chosen
        }
    }

    private func create() {
        if !state.create(root: root, name: name, agents: agents.map(\.id).filter(picked.contains), made: close) {
            problem = "\(ProjectPath.title(root)) already has a team. A folder has one."
        }
    }
}
#endif
