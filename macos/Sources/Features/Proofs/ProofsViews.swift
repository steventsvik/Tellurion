#if os(macOS)
import AppKit
import SwiftUI

/// Proofs, as a page or a window: first what's needed to start and one button that downloads it,
/// then every proof project with its lemmas, the axioms each one rests on and whether it checks.
enum ProofsWindow {
    static func show() {
        guard TellurionSettings.isOn(.proofs) else { return }
        AgentToolWindows.show(id: Proofs.windowID, title: "Proofs", size: NSSize(width: 760, height: 680)) { page }
    }

    static var page: some View { ProofsPage(model: .shared) }

    /// The command palette's entry.
    static func paletteOption() -> CommandOption? {
        guard TellurionSettings.isOn(.proofs) else { return nil }
        return CommandOption(
            title: "Proofs",
            description: "Lean 4 proofs your agents are working on: lemmas, axioms and verification, all on this Mac",
            leadingIcon: "function"
        ) {
            SidebarPages.show(.proofs, or: show)
        }
    }
}

private struct ProofsPage: View {
    @ObservedObject var model: ProofsModel
    @Environment(\.tellurionOnScreen) private var onScreen
    /// The setup and the agents, once there's nothing left to do there.
    @State private var showsTools = false
    private let tick = Timer.publish(every: 3, tolerance: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .target, title: "Proofs", subtitle: "Proved means Lean checked it")
                Spacer()
                if model.setup?.started == true {
                    Button(showsTools ? "Done" : "Tools and Agents…") { showsTools.toggle() }.buttonStyle(TellurionButtonStyle())
                }
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollView {
                ProofsContent(setup: model.setup, projects: model.projects, loaded: model.loaded, working: model.working,
                              failure: model.failure, showsTools: showsTools, model: model)
                    .frame(maxWidth: 900)
                    .padding(16)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 540, minHeight: 380)
        .onAppear { model.reload() }
        // Only while someone can see it: a hidden page does no work.
        .onReceive(tick) { _ in if onScreen { model.reloadIfChanged() } }
    }
}

/// What the page holds, from what it's given, so its states can be drawn without the tools.
struct ProofsContent: View {
    let setup: Proofs.Setup?
    let projects: [Proofs.Project]
    let loaded: Bool
    let working: String?
    let failure: String?
    let showsTools: Bool
    let model: ProofsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let failure {
                Text(failure).font(Tellurion.font(.label)).foregroundColor(Tellurion.danger)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(working).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
            }
            if let setup, !setup.started || showsTools {
                Text("""
                Give an agent the proof tools and it can state a theorem in Lean 4, search Mathlib, split the work \
                into lemmas and submit proofs. A lemma only counts as proved once Lean has built it and it rests on \
                the standard axioms alone. Everything runs and is stored on this Mac.
                """)
                .font(Tellurion.font(.label, weight: .regular)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
                ProofsSetupCard(setup: setup, working: working != nil, setUp: model.setUp, check: model.reload)
                ProofsAgentsCard(setup: setup, working: working != nil, connect: model.setConnected)
            }
            if projects.isEmpty, setup?.started != false {
                Text(loaded ? "No proofs yet. Ask an agent that has the tools to prove something." : "Looking…")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).padding(.vertical, 26)
                    .frame(maxWidth: .infinity)
            }
            ForEach(projects) { project in ProofProjectCard(project: project, model: model) }
        }
    }
}

/// Settings, while Proofs is off and its downloads are still here: the space they take, and
/// giving it back.
struct ProofsDownloadsBlock: View {
    @ObservedObject private var settings = TellurionSettings.shared
    @State private var size: Int64 = 0
    @State private var deleting = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !settings.isOn(.proofs), size > 0 {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Proofs left \(Housekeeping.bytes(size)) of downloads").font(Tellurion.font(.body, weight: .semibold))
                            .foregroundColor(Tellurion.text)
                        Text(failure ?? "Lean's Mathlib and the proof engine. Your proofs aren't part of it and stay.")
                            .font(Tellurion.font(.caption, weight: .regular))
                            .foregroundColor(failure == nil ? Tellurion.muted : Tellurion.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    if deleting { ProgressView().controlSize(.small) }
                    Button("Delete Downloads…", action: confirm).disabled(deleting)
                }
                .padding(10)
                .tellurionPanel()
            }
        }
        .task(id: settings.isOn(.proofs)) { if !settings.isOn(.proofs) { measure() } }
    }

    private func measure() {
        DispatchQueue.global(qos: .utility).async {
            let found = ProofsDownloads().size()
            DispatchQueue.main.async { size = found }
        }
    }

    private func confirm() {
        let alert = NSAlert()
        alert.messageText = "Delete the downloads for Proofs?"
        alert.informativeText = "This frees \(Housekeeping.bytes(size)). Your proofs stay, but checking or continuing one needs the download again."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        alert.buttons.first?.keyEquivalent = ""
        alert.buttons.last?.keyEquivalent = "\r"
        guard alert.runModal() == .alertFirstButtonReturn, !settings.isOn(.proofs) else { return }
        deleting = true
        failure = nil
        DispatchQueue.global(qos: .utility).async {
            let problem = Result { try ProofsDownloads().delete() }
            DispatchQueue.main.async {
                deleting = false
                if case .failure(let error) = problem { failure = "They couldn't all be deleted: " + error.localizedDescription }
                measure()
            }
        }
    }
}

private struct ProofsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.muted)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tellurion.line, lineWidth: 1))
    }
}

private struct ProofsStatusRow: View {
    let ok: Bool
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(ok ? Tellurion.live : Tellurion.warn).frame(width: 7, height: 7)
            Text(title).font(Tellurion.font(12)).foregroundColor(Tellurion.text)
            Text(detail).font(Tellurion.font(11, weight: .regular)).foregroundColor(Tellurion.muted)
                .lineLimit(1).truncationMode(.tail).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ProofsSetupCard: View {
    let setup: Proofs.Setup
    let working: Bool
    let setUp: () -> Void
    let check: () -> Void

    /// What Homebrew has and Tellurion doesn't install by itself.
    private var missing: String? {
        let names = [setup.lean ? nil : "elan-init", setup.tools["rg"] == true ? nil : "ripgrep"].compactMap { $0 }
        return names.isEmpty ? nil : "brew install " + names.joined(separator: " ")
    }

    var body: some View {
        ProofsCard(title: "What it needs") {
            ProofsStatusRow(ok: setup.lean, title: "Lean", detail: setup.lean ? "Installed" : "The proof checker. Not installed")
            ProofsStatusRow(ok: setup.tools["rg"] == true, title: "ripgrep",
                            detail: setup.tools["rg"] == true ? "Installed" : "Searches Mathlib. Not installed")
            ProofsStatusRow(ok: setup.engine, title: "Proof engine", detail: setup.engine ? "Downloaded" : "About 2 MB")
            ProofsStatusRow(ok: setup.mathlib, title: "Mathlib",
                            detail: setup.mathlib ? "Downloaded" : "Lean's library of mathematics. A\(ProofsDownloads.expected.dropFirst())")
            if let missing {
                Text("Install \(setup.lean ? "ripgrep" : setup.tools["rg"] == true ? "Lean" : "Lean and ripgrep") first, with Homebrew in a terminal:")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).padding(.top, 4)
                HStack(spacing: 8) {
                    Text(verbatim: missing).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text).textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(missing, forType: .string)
                    }
                    .buttonStyle(TellurionButtonStyle())
                    Button("Check Again", action: check).buttonStyle(TellurionButtonStyle())
                }
            }
            if !setup.mathlib || !setup.engine {
                Button("Download and Set Up", action: setUp)
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(!setup.lean || working)
                    .padding(.top, 4)
                    .help(setup.lean ? "Downloads the proof engine and a prebuilt Mathlib into ~/.ghostty-extreme/proofs"
                                     : "Install Lean first")
            }
        }
    }
}

private struct ProofsAgentsCard: View {
    let setup: Proofs.Setup
    let working: Bool
    let connect: (String, Bool) -> Void

    var body: some View {
        ProofsCard(title: "Agents with the proof tools") {
            ForEach(Proofs.agents, id: \.id) { agent in
                let connected = setup.connected[agent.id] == true
                HStack(spacing: 8) {
                    Circle().fill(connected ? Tellurion.live : Tellurion.dim).frame(width: 7, height: 7)
                    Text(agent.name).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                    Text(connected ? "Connected" : "Not connected")
                        .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    Spacer(minLength: 8)
                    Button(connected ? "Disconnect" : "Connect") { connect(agent.id, !connected) }
                        .buttonStyle(TellurionButtonStyle())
                        .disabled(working)
                        .accessibilityLabel("\(connected ? "Disconnect" : "Connect") \(agent.name)")
                }
            }
            Text("Connecting adds a local MCP server through the agent's own command. Sessions started afterwards have the tools. Switching Proofs off takes them back.")
                .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ProofProjectCard: View {
    let project: Proofs.Project
    @ObservedObject var model: ProofsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(project.title).font(Tellurion.font(13, weight: .semibold)).foregroundColor(Tellurion.text)
                ProofBadge(text: project.status, color: ProofColors.status(project.status))
                if let verification = project.verification {
                    ProofBadge(text: verificationText(verification), color: ProofColors.verification(verification.status))
                }
                if let gate = project.gate {
                    ProofBadge(text: !gate.current ? "changed since verified" : gate.ok ? "verified by Tellurion" : "verification failed",
                               color: !gate.current ? Tellurion.warn : gate.ok ? Tellurion.live : Tellurion.danger)
                }
                Spacer(minLength: 8)
                Text("\(project.closed) of \(project.lemmas.count) proved")
                    .font(Tellurion.font(11)).foregroundColor(Tellurion.muted)
                Button("Verify") { model.verify(project.id) }
                    .buttonStyle(TellurionButtonStyle(prominent: project.gate?.current != true))
                    .disabled(model.working != nil)
                    .help("Tellurion builds the proof itself and checks that it proves exactly the locked statement, on the standard axioms only")
                Button("Show in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.workspace)
                }
                .buttonStyle(TellurionButtonStyle())
            }
            if let gate = project.gate, gate.current, !gate.ok {
                ForEach(gate.problems, id: \.self) { problem in
                    Text(problem).font(Tellurion.font(11.5)).foregroundColor(Tellurion.danger)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            ForEach(project.tree, id: \.lemma.id) { row in
                ProofLemmaRow(lemma: row.lemma, depth: row.depth)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tellurion.line, lineWidth: 1))
    }

    private func verificationText(_ verification: Proofs.Verification) -> String {
        switch verification.status {
        case "accepted": return verification.kernels.isEmpty ? "kernel check passed" : "passed: " + verification.kernels.joined(separator: ", ")
        case "running": return "kernel check running"
        case "rejected": return "kernel check rejected"
        default: return "kernel check failed to run"
        }
    }
}

private struct ProofLemmaRow: View {
    let lemma: Proofs.Lemma
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Circle().fill(ProofColors.status(lemma.status)).frame(width: 7, height: 7)
                Text(lemma.name).font(Tellurion.mono(12)).foregroundColor(Tellurion.text).lineLimit(1)
                Text(lemma.status).font(Tellurion.font(10.5)).foregroundColor(ProofColors.status(lemma.status))
                if lemma.attempts > 0 {
                    Text("\(lemma.attempts) attempt\(lemma.attempts == 1 ? "" : "s")")
                        .font(Tellurion.font(10.5, weight: .regular)).foregroundColor(Tellurion.dim)
                }
                Spacer(minLength: 8)
                if !lemma.axioms.isEmpty {
                    Text(lemma.axioms.joined(separator: ", ")).font(Tellurion.mono(10.5)).foregroundColor(Tellurion.muted)
                        .lineLimit(1).help("The axioms this proof rests on")
                }
            }
            if !lemma.error.isEmpty, lemma.status != "proved", lemma.status != "verified" {
                Text(lemma.error).font(Tellurion.mono(10.5)).foregroundColor(Tellurion.warn)
                    .lineLimit(2).padding(.leading, 14)
            }
        }
        .padding(.leading, CGFloat(min(depth, 8)) * 16)
        .help(lemma.statement)
        .accessibilityElement(children: .combine)
    }
}

private struct ProofBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text).font(Tellurion.font(10.5)).foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(Tellurion.ink))
            .overlay(Capsule().strokeBorder(color.opacity(0.5), lineWidth: 1))
    }
}

private enum ProofColors {
    static func status(_ status: String) -> Color {
        switch status {
        case "proved", "verified": return Tellurion.live
        case "working": return Tellurion.gold
        case "disproved", "failed": return Tellurion.danger
        case "blocked": return Tellurion.warn
        default: return Tellurion.dim
        }
    }

    static func verification(_ status: String) -> Color {
        switch status {
        case "accepted": return Tellurion.live
        case "running": return Tellurion.gold
        default: return Tellurion.danger
        }
    }
}
#endif
