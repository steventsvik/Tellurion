#if os(macOS)
import AppKit
import Combine
import SwiftUI

// MARK: - Task state and branch

/// What a task needs from you, at a glance: an arc while it works, a gold mark when it waits
/// on you, a tick when it's done. Each state has its own shape, and only what waits on you (or
/// failed) has a color: a list of tasks reads as grey with the few that need you standing out.
struct TaskStateMark: View {
    let badge: VerticalTabBadge
    let palette: VerticalTabsPalette

    var body: some View {
        Group {
            switch badge {
            case .working:
                PixelSpinner(color: Tellurion.text.opacity(0.7), pixel: 3.4)
            case .permission, .input:
                Image(systemName: badge == .permission ? "hand.raised.circle.fill" : "questionmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Tellurion.gold)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Tellurion.muted)
            case .error:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Tellurion.danger)
            case .bell:
                Image(systemName: "bell.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Tellurion.gold)
            case .none:
                Circle().strokeBorder(Tellurion.dim, lineWidth: 1.2).frame(width: 8, height: 8)
            }
        }
        .frame(width: 14, height: 14)
        .help(badge == .none ? "Idle" : badge.helpText)
        .accessibilityLabel(badge == .none ? "Idle" : badge.helpText)
    }
}

/// The task's branch, how far it is from its remote, and its pull request. Opens the Git panel.
struct TaskBranchLine: View {
    let pwd: String?
    let controller: TerminalController

    @ObservedObject private var git = VerticalTabsGit.shared
    @ObservedObject private var pulls = GitHubPulls.shared
    @ObservedObject private var settings = TellurionSettings.shared
    @State private var trackedPwd: String?
    @State private var frame: CGRect = .zero
    @EnvironmentObject private var overlay: VerticalTabsOverlayState

    var body: some View {
        Group {
            if let info = git.info(for: pwd) {
                if settings.isOn(.git), let pwd = pwd, let root = git.root(for: pwd) {
                    Button {
                        overlay.dismissAll()
                        overlay.git = .init(controller: controller, pwd: pwd, root: root,
                                            anchor: CGRect(x: frame.minX, y: frame.minY, width: 0, height: 18))
                    } label: {
                        HStack(spacing: 5) {
                            branch(info)
                            AheadBehindLabel(info: info)
                            if let pull = pulls.pull(root: root, branch: info.branch) {
                                PullRequestBadge(pull: pull, quiet: true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Branches, stashes, commits and pull request")
                    .onAppear { pulls.fetch(root: root, branch: info.branch) }
                    .onChange(of: info.branch) { pulls.fetch(root: root, branch: $0) }
                } else {
                    branch(info)
                }
            }
        }
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { frame = geometry.frame(in: .named(verticalTabsSpace)) }
                    .onChange(of: geometry.frame(in: .named(verticalTabsSpace))) { frame = $0 }
            })
        // Tracked here as well as by the rows, so a folded task still knows its branch.
        .onAppear {
            trackedPwd = pwd
            git.track(pwd)
        }
        .onDisappear {
            git.untrack(trackedPwd)
            trackedPwd = nil
        }
        .onChange(of: pwd) { newValue in
            git.untrack(trackedPwd)
            trackedPwd = newValue
            git.track(newValue)
        }
    }

    private func branch(_ info: VerticalTabsGitInfo) -> some View {
        Text(info.branch)
            .font(Tellurion.font(.caption))
            .foregroundColor(Tellurion.muted)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}
#endif
