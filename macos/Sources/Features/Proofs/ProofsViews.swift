#if os(macOS)
import AppKit
import SwiftUI

/// The Proofs window: whether the Lean proof tools are set up, which agents have them, and
/// every proof project with its lemmas, the axioms each one rests on and its last verification.
enum ProofsWindow {
    static func show() {
        AgentToolWindows.show(id: Proofs.windowID, title: "Proofs", size: NSSize(width: 760, height: 680)) {
            ProofsWindowView()
        }
    }

    /// The command palette's entry.
    static func paletteOption() -> CommandOption {
        CommandOption(
            title: "Proofs",
            description: "Lean 4 proofs your agents are working on: lemmas, axioms and verification, all on this Mac",
            leadingIcon: "function"
        ) {
            show()
        }
    }
}

private struct ProofsWindowView: View {
    @StateObject private var model = ProofsModel()
    private let tick = Timer.publish(every: 3, tolerance: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .target, title: "Proofs",
                                     subtitle: "Proved means Lean checked it")
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("""
                    Give an agent the proof tools and it can state a theorem in Lean 4, search Mathlib, split the work \
                    into lemmas and submit proofs. A lemma only counts as proved once Lean has built it and it rests on \
                    the standard axioms alone. Everything runs and is stored on this Mac.
                    """)
                    .font(Tellurion.font(11.5, weight: .regular)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    if let failure = model.failure {
                        Text(failure).font(Tellurion.font(11.5)).foregroundColor(Tellurion.danger)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    if let working = model.working, model.setup?.mathlib == true {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(working).font(Tellurion.font(11.5)).foregroundColor(Tellurion.muted)
                        }
                    }
                    if let setup = model.setup {
                        ProofsSetupCard(setup: setup, model: model)
                        ProofsAgentsCard(setup: setup, model: model)
                    }
                    if model.projects.isEmpty {
                        Text(model.loaded ? "No proofs yet. Connect an agent above, then ask it to prove something."
                                          : "Looking…")
                            .font(Tellurion.font(12)).foregroundColor(Tellurion.dim).padding(.vertical, 26)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(model.projects) { project in
                        ProofProjectCard(project: project, model: model)
                    }
                }
                .padding(16)
            }
        }
        .frame(minWidth: 560, minHeight: 380)
        .tellurionWindow()
        .onAppear { model.reload() }
        .onReceive(tick) { _ in
            // Only while someone can see it: a hidden window does no work.
            if NSApp.windows.contains(where: { $0.title == "Proofs" && $0.occlusionState.contains(.visible) }) {
                model.reloadIfChanged()
            }
        }
    }
}

private struct ProofsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title.uppercased()).font(Tellurion.font(10, weight: .semibold)).foregroundColor(Tellurion.dim)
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
    @ObservedObject var model: ProofsModel

    var body: some View {
        ProofsCard(title: "Setup") {
            ProofsStatusRow(ok: setup.lean, title: "Lean",
                            detail: setup.lean ? "Installed" : "Not installed · brew install elan-init")
            ProofsStatusRow(ok: setup.tools["rg"] == true, title: "ripgrep",
                            detail: setup.tools["rg"] == true ? "Installed" : "Not installed · brew install ripgrep")
            ProofsStatusRow(ok: setup.engine, title: "Proof engine",
                            detail: setup.engine ? "Downloaded" : "Downloaded the first time the tools are used")
            ProofsStatusRow(ok: setup.mathlib, title: "Mathlib",
                            detail: setup.mathlib ? "Ready" : "Not downloaded yet: several gigabytes, once")
            if let working = model.working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(working).font(Tellurion.font(11.5)).foregroundColor(Tellurion.muted)
                }
            } else if !setup.mathlib {
                Button("Set Up Mathlib") { model.setUp() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(!setup.lean)
                    .help(setup.lean ? "Downloads the Lean toolchain and a prebuilt Mathlib into ~/.ghostty-extreme/proofs"
                                     : "Install Lean first")
            }
        }
    }
}

private struct ProofsAgentsCard: View {
    let setup: Proofs.Setup
    @ObservedObject var model: ProofsModel

    var body: some View {
        ProofsCard(title: "Agents with the proof tools") {
            ForEach(Proofs.agents, id: \.id) { agent in
                let connected = setup.connected[agent.id] == true
                HStack(spacing: 8) {
                    Circle().fill(connected ? Tellurion.live : Tellurion.dim).frame(width: 7, height: 7)
                    Text(agent.name).font(Tellurion.font(12)).foregroundColor(Tellurion.text)
                    Text(connected ? "Connected" : "Not connected")
                        .font(Tellurion.font(11, weight: .regular)).foregroundColor(Tellurion.muted)
                    Spacer(minLength: 8)
                    Button(connected ? "Disconnect" : "Connect") { model.setConnected(agent.id, !connected) }
                        .buttonStyle(TellurionButtonStyle())
                        .disabled(model.working != nil)
                        .accessibilityLabel("\(connected ? "Disconnect" : "Connect") \(agent.name)")
                }
            }
            Text("Connecting adds a local MCP server through the agent's own command. Sessions started afterwards have the tools.")
                .font(Tellurion.font(10.5, weight: .regular)).foregroundColor(Tellurion.dim)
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
