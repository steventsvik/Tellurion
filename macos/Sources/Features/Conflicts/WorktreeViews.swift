#if os(macOS)
import AppKit
import SwiftUI

/// The Worktrees list: every worktree made for a group's agents, with its folder, what its
/// agent changed, and removing it.
enum AgentWorktreesWindow {
    static let windowID = "agent-worktrees"

    static func show() {
        AgentToolWindows.show(id: windowID, title: "Worktrees", size: NSSize(width: 680, height: 520)) {
            AgentWorktreesView()
        }
    }

    /// Whether there's anything to show it for: the feature is on, or worktrees it made are
    /// still around to clean up.
    static var isOffered: Bool {
        TellurionSettings.isOn(.conflicts) || !AgentWorktreeList.shared.records.isEmpty
    }

    /// The command palette's entry.
    static func paletteOption() -> CommandOption? {
        guard isOffered else { return nil }
        return CommandOption(
            title: "Worktrees",
            description: "The copies of a repository made for a group's agents: open, compare or remove them",
            leadingIcon: "arrow.triangle.branch"
        ) {
            show()
        }
    }

    /// A group's menu gets "Worktrees…".
    static func addMenuItem(to menu: NSMenu) {
        guard isOffered else { return }
        menu.addItem(ClosureMenuItem("Worktrees…", image: nil) { show() })
    }

    /// Everything a worktree's agent changed since it started, in a window of its own.
    static func showDiff(_ record: AgentWorktrees.Record) {
        AgentToolWindows.show(id: "worktree-diff-\(record.id.uuidString)", title: "\(record.agent) · \(record.branch)",
                              size: NSSize(width: 760, height: 560)) {
            WorktreeDiffView(record: record)
        }
    }
}

private let worktreeQueue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.worktree-list", qos: .userInitiated)

private struct AgentWorktreesView: View {
    @ObservedObject private var list = AgentWorktreeList.shared
    @State private var standings: [UUID: AgentWorktrees.Standing] = [:]
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: nil, title: "Worktrees", subtitle: "A copy of the repository for each agent of a group, on its own branch")
                Spacer()
                Button("Refresh", action: reload).controlSize(.small)
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if list.records.isEmpty {
                VStack(spacing: 6) {
                    Text("No worktrees yet").font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                    Text("When a night shift or an agent's task starts in a worktree of its own, it appears here.")
                        .font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let failure {
                            Text(failure).font(Tellurion.font(.label)).foregroundColor(Tellurion.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(list.records.reversed()) { record in row(record) }
                    }
                    .padding(16)
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func row(_ record: AgentWorktrees.Record) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(record.agent).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                    Text("\(record.group) · \(record.repoName)").font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted)
                        .lineLimit(1)
                }
                Text(record.branch).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.bronze).lineLimit(1).truncationMode(.middle)
                Text(standings[record.id]?.summary ?? "Checking…")
                    .font(Tellurion.font(.caption, weight: .regular))
                    .foregroundColor(standings[record.id]?.hasWork == true ? Tellurion.warn : Tellurion.dim)
            }
            Spacer(minLength: 12)
            Button("Open Folder") { ProjectFileOpen.open(record.path) }
                .disabled(standings[record.id]?.missing == true)
            Button("Diff") { AgentWorktreesWindow.showDiff(record) }
                .disabled(standings[record.id]?.missing == true)
                .help("What its agent changed since it started")
            Button("Remove…") {
                failure = nil
                AgentWorktreeRemoval.confirm(record) { problem in
                    failure = problem
                    reload()
                }
            }
        }
        .controlSize(.small)
        .padding(10)
        .tellurionPanel()
    }

    private func reload() {
        let records = list.records
        worktreeQueue.async {
            var found: [UUID: AgentWorktrees.Standing] = [:]
            for record in records { found[record.id] = AgentWorktrees.standing(of: record) }
            DispatchQueue.main.async { standings = found }
        }
    }
}

private struct WorktreeDiffView: View {
    let record: AgentWorktrees.Record
    @State private var text = ""
    @State private var error: String? = "Comparing…"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: nil, title: record.agent,
                                     subtitle: "\(record.branch), since it started from \(record.baseBranch ?? String(record.base.prefix(8)))")
                Spacer()
                Button("Refresh", action: load).controlSize(.small)
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            AgentDiffView(text: text, error: error)
        }
        .onAppear(perform: load)
    }

    private func load() {
        worktreeQueue.async {
            let diff = AgentWorktrees.diff(of: record)
            DispatchQueue.main.async {
                text = diff.text
                error = diff.error
            }
        }
    }
}

/// Removing a worktree always asks first, and never discards work that isn't merged unless
/// that's the button the user pressed.
enum AgentWorktreeRemoval {
    /// Asks, removes, and takes the worktree off the list. `completion` gets what went
    /// wrong, or nil (also when the user cancelled).
    static func confirm(_ record: AgentWorktrees.Record, completion: @escaping (String?) -> Void) {
        worktreeQueue.async {
            let standing = AgentWorktrees.standing(of: record)
            DispatchQueue.main.async {
                guard let how = ask(record, standing) else {
                    completion(nil)
                    return
                }
                worktreeQueue.async {
                    let result = AgentWorktrees.remove(record, how: how)
                    DispatchQueue.main.async {
                        switch result {
                        case .success:
                            AgentWorktreeList.shared.forget(record.id)
                            completion(nil)
                        case .failure(let failure):
                            completion("\(record.agent): \(failure.message)")
                        }
                    }
                }
            }
        }
    }

    /// The question, by what removing would lose. Nil: cancelled.
    private static func ask(_ record: AgentWorktrees.Record, _ standing: AgentWorktrees.Standing) -> AgentWorktrees.Removal? {
        let inUse = TerminalWindows.surfaces.contains { entry in
            entry.surface.pwd.map { $0 == record.path || $0.hasPrefix(record.path + "/") } ?? false
        }
        let open = inUse ? "\n\nA terminal is still open in it. Close it first, or its folder disappears under it." : ""
        let alert = NSAlert()
        if standing.hasWork {
            alert.alertStyle = .warning
            alert.messageText = "\(record.agent)'s worktree has work that isn't merged"
            alert.informativeText = """
            \(standing.summary.prefix(1).uppercased() + standing.summary.dropFirst()) on \(record.branch). Merge or commit it first, \
            or choose what to do with it.\(open)
            """
            alert.addButton(withTitle: "Cancel")
            var choices: [AgentWorktrees.Removal] = []
            if !standing.uncommitted {
                alert.addButton(withTitle: "Remove Folder, Keep Branch")
                choices.append(.keepingBranch)
            }
            alert.addButton(withTitle: "Discard Work and Remove")
            alert.buttons.last?.hasDestructiveAction = true
            choices.append(.discardingWork)
            let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue - 1
            return choices.indices.contains(index) ? choices[index] : nil
        }
        alert.messageText = "Remove \(record.agent)'s worktree?"
        alert.informativeText = standing.missing
            ? "Its folder is already gone. Its branch \(record.branch) is removed too; everything on it is merged.\(open)"
            : "Its folder and its branch \(record.branch) are removed. Everything on the branch is already merged, and nothing in the folder is uncommitted.\(open)"
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        // Return cancels: removing isn't something to do by accident.
        alert.buttons.first?.keyEquivalent = ""
        alert.buttons.last?.keyEquivalent = "\r"
        return alert.runModal() == .alertFirstButtonReturn ? .ifNothingIsLost : nil
    }
}
#endif
