#if os(macOS)
import SwiftUI

/// The inbox's window: what's waiting on you on GitHub, and a button to put an agent on it.
enum IssueInboxWindow {
    static let windowID = "issue-inbox"

    static func show() {
        guard TellurionSettings.isOn(.inbox) else { return }
        AgentToolWindows.show(id: windowID, title: "Inbox", size: NSSize(width: 620, height: 680)) {
            IssueInboxView()
        }
    }

    /// The command palette's entry.
    static func paletteOption() -> CommandOption? {
        guard TellurionSettings.isOn(.inbox) else { return nil }
        return CommandOption(
            title: "Inbox",
            description: "Issues assigned to you and reviews asked of you, in the projects you have open",
            leadingIcon: "tray"
        ) {
            show()
        }
    }
}

extension IssueInboxWindow {
    /// The inbox as a page in the terminal window.
    static var page: some View { IssueInboxView() }
}

private struct IssueInboxView: View {
    @ObservedObject private var inbox = IssueInbox.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .inbox, title: "Inbox", subtitle: inbox.list.subtitle)
                Spacer()
                Button(inbox.state == .loading ? "Checking…" : "Refresh") { inbox.refresh(force: true) }
                    .buttonStyle(TellurionButtonStyle())
                    .disabled(inbox.state == .loading)
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 10)
            HStack {
                Picker("List", selection: $inbox.list) {
                    ForEach(InboxList.allCases) { list in
                        let count = inbox.items(in: list).count
                        Text(count > 0 ? "\(list.title)  \(count)" : list.title).tag(list)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let problem = inbox.problem {
                        Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    content
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 480, minHeight: 360)
        .onAppear { inbox.refresh() }
    }

    private var emptyNotice: (String, String) {
        switch inbox.list {
        case .needsYou:
            return ("Nothing is waiting on you",
                    "Issues assigned to you and pull requests whose review was asked of you appear here, for the GitHub projects you have a session open in, along with your Linear issues once Linear is connected.")
        case .mine:
            return ("You have no open pull requests",
                    "The pull requests you opened appear here with their checks and reviews, for the GitHub projects you have a session open in.")
        case .all:
            return ("Nothing is open", "Every open pull request and issue appears here, for the GitHub projects you have a session open in.")
        }
    }

    @ViewBuilder private var content: some View {
        let items = inbox.items(in: inbox.list)
        if items.isEmpty {
            switch inbox.state {
            case .noGH:
                notice("GitHub's command line tool isn't installed",
                       "The inbox reads GitHub through gh, signed in as you. Install it with brew install gh, run gh auth login, then press Refresh.")
            case .signedOut:
                notice("gh isn't signed in", "Run gh auth login in a terminal, then press Refresh.")
            case .loading:
                Text("Asking GitHub…").font(Tellurion.font(.body)).foregroundColor(Tellurion.muted).padding(.top, 24)
            case .idle:
                notice(emptyNotice.0, emptyNotice.1
                       + (inbox.skipped.isEmpty ? "" : " GitHub couldn't be read for: \(inbox.skipped.joined(separator: ", "))."))
            }
        } else {
            ForEach(items) { item in
                InboxRow(item: item, session: inbox.session(for: item))
            }
            if inbox.state == .noGH || inbox.state == .signedOut {
                Text(inbox.state == .noGH ? "GitHub isn't listed: gh isn't installed." : "GitHub isn't listed: gh isn't signed in.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
            if !inbox.skipped.isEmpty {
                Text("GitHub couldn't be read for: \(inbox.skipped.joined(separator: ", ")).")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            }
        }
        if inbox.list == .needsYou { LinearConnection().padding(.top, 14) }
    }

    private func notice(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
            Text(text).font(Tellurion.font(.body)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 24)
        .frame(maxWidth: 460, alignment: .leading)
    }
}

/// Linear's part of the inbox: connect it with a key, or disconnect it.
private struct LinearConnection: View {
    @ObservedObject private var inbox = IssueInbox.shared
    @State private var entering = false
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if inbox.linearConnected {
                HStack(spacing: 8) {
                    Text("Linear is connected.").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    Button("Disconnect") { inbox.disconnectLinear() }.buttonStyle(.plain)
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).underline()
                        .help("Removes the key from your Keychain")
                }
            } else if entering {
                Text("Connect Linear").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                Text("Paste a personal API key (Linear: Settings, Security & access, Personal API keys). It is kept in your Keychain and used only to read the issues assigned to you.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SecureField("Linear API key", text: $key).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    Button("Connect") {
                        inbox.connectLinear(key: key)
                        key = ""
                        entering = !inbox.linearConnected
                    }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") {
                        key = ""
                        entering = false
                    }
                    .buttonStyle(TellurionButtonStyle())
                }
            } else {
                Button("Connect Linear…") { entering = true }.buttonStyle(.plain)
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).underline()
            }
            if let problem = inbox.linearProblem {
                Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InboxRow: View {
    let item: InboxItem
    let session: Ghostty.SurfaceView?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.kind == .pull ? "arrow.triangle.pull" : item.kind == .linear ? "checklist" : "smallcircle.filled.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Tellurion.gold)
                .frame(width: 16).padding(.top, 2)
                .accessibilityLabel(item.kind == .pull ? "Pull request" : item.kind == .linear ? "Linear issue" : "Issue")
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(1)
                if !status.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: failed ? "xmark.circle.fill" : running ? "clock" : "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
                            .opacity(item.checksLine.isEmpty ? 0 : 1).frame(width: item.checksLine.isEmpty ? 0 : nil)
                        Text(status).font(Tellurion.font(.label)).lineLimit(1)
                    }
                    .foregroundColor(failed ? Tellurion.warn : Tellurion.muted)
                    .help(failed ? "Failed: " + item.failing.joined(separator: ", ") : "")
                }
                if !item.labels.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(item.labels, id: \.self) { label in
                            Text(label).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Tellurion.text.opacity(0.06)))
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                if let session {
                    Button("Open Session") {
                        NotificationCenter.default.post(name: Ghostty.Notification.ghosttyPresentTerminal, object: session)
                    }
                    .buttonStyle(TellurionButtonStyle())
                } else if item.kind == .linear {
                    // A Linear issue belongs to no repository: say which project it's for.
                    let projects = Array(IssueInbox.openProjects().prefix(6))
                    Menu("Start Task") {
                        if projects.isEmpty { Text("Open a session in its project first") }
                        ForEach(projects, id: \.self) { root in
                            let name = (root as NSString).lastPathComponent
                            ForEach(StartableAgent.offered()) { agent in
                                Button("In \(name), with \(agent.title)") { IssueInbox.shared.start(item, agent: agent.id, in: root) }
                            }
                        }
                    }
                    .fixedSize()
                    .help("Starts an agent on the issue in a branch and worktree named for it, in the project you choose")
                } else if failed {
                    Menu("Fix Checks") {
                        ForEach(StartableAgent.offered()) { agent in
                            Button("With \(agent.title)") { IssueInbox.shared.start(item, agent: agent.id, fixingChecks: true) }
                        }
                        Divider()
                        ForEach(StartableAgent.offered()) { agent in
                            Button("Review with \(agent.title)") { IssueInbox.shared.start(item, agent: agent.id) }
                        }
                    }
                    .fixedSize()
                    .help("Starts an agent in a new worktree on the pull request's branch, to find why its checks fail and fix them. It doesn't push.")
                } else {
                    Menu(item.kind == .issue ? "Start Task" : "Review") {
                        ForEach(StartableAgent.offered()) { agent in
                            Button("With \(agent.title)") { IssueInbox.shared.start(item, agent: agent.id) }
                        }
                    }
                    .fixedSize()
                    .help(item.kind == .issue
                          ? "Starts an agent on the issue in its own branch and worktree"
                          : "Starts an agent that reads the pull request and tells you what it found")
                }
                if let url = URL(string: item.url), !item.url.isEmpty {
                    Button(item.kind == .linear ? "On Linear" : "On GitHub") { NSWorkspace.shared.open(url) }.buttonStyle(.plain)
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                }
            }
        }
        .padding(12)
        .background(shape.fill(Tellurion.raised))
        .overlay(shape.strokeBorder(Tellurion.line, lineWidth: 1))
    }

    private var failed: Bool { !item.failing.isEmpty }
    private var running: Bool { (item.pull?.pending ?? 0) > 0 }
    /// "2 of 5 checks failed, Review required".
    private var status: String { [item.checksLine, item.reviewLine].filter { !$0.isEmpty }.joined(separator: ", ") }

    private var detail: String {
        var parts = ["\(item.project) \(item.reference)"]
        // A Linear issue says where it stands; a GitHub one who opened it.
        if !item.author.isEmpty { parts.append(item.kind == .linear ? item.author : "by \(item.author)") }
        if let updated = item.updated {
            parts.append("updated \(Self.ages.localizedString(for: updated, relativeTo: Date()))")
        }
        return parts.joined(separator: ", ")
    }

    /// Made once: every row asks each time the list is drawn.
    private static let ages: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()
}
#endif
