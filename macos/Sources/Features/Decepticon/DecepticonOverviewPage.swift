#if os(macOS)
import AppKit
import SwiftUI

extension DecepticonWorkspaceView {
    // MARK: Overview

    var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let docker = DecepticonDocker.text(model.docker), model.state != .unknown {
                    Label(docker, systemImage: "exclamationmark.triangle.fill")
                        .font(Tellurion.font(.label))
                        .foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: 620, alignment: .leading)
                        .tellurionPanel(fill: Tellurion.raised)
                }
                switch model.state {
                case .unknown:
                    ProgressView().controlSize(.small)
                case .notInstalled:
                    DecepticonInstallCard(model: model)
                case .otherLauncher:
                    otherLauncherCard
                case .needsFiles:
                    filesCard
                case .needsSetup:
                    setupCard
                case .installed, .running:
                    if let step = model.launchStep {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(step).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                                .fixedSize(horizontal: false, vertical: true)
                            if model.downloading {
                                Button("Stop Download") { model.stopDownload() }
                                    .buttonStyle(TellurionButtonStyle())
                            }
                        }
                        .padding(14)
                        .tellurionPanel(fill: Tellurion.raised)
                    }
                    runCard
                    servicesCard
                    recentEngagements
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var otherLauncherCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(DecepticonPin.notPinnedText)
                .font(Tellurion.font(.heading, weight: .semibold))
                .foregroundColor(Tellurion.text)
            Text("The launcher in ~/.local/bin/decepticon is another version, or was changed. Tellurion runs nothing with it: not an engagement, and not a status check.")
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(model.installing ? "Downloading…" : "Replace with \(DecepticonPin.version)…") { confirmReplace() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(model.installing)
                Button("Show in Finder") { model.revealLauncher() }
            }
        }
        .padding(18)
        .tellurionPanel(fill: Tellurion.raised)
    }

    var filesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(DecepticonStack.cardTitle)
                .font(Tellurion.font(.heading, weight: .semibold))
                .foregroundColor(Tellurion.text)
            if let problem = model.stackProblem {
                Text(problem)
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(DecepticonStack.cardText)
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(model.installing ? "Downloading…" : "Finish Installing \(DecepticonPin.version)") { model.install() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(model.installing)
                Button("Show Data in Finder") { model.revealHome() }
            }
        }
        .padding(18)
        .tellurionPanel(fill: Tellurion.raised)
    }

    private func confirmReplace() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Replace your Decepticon launcher with \(DecepticonPin.version)?"
        alert.informativeText = "The file in ~/.local/bin/decepticon is replaced by release \(DecepticonPin.version)'s launcher, downloaded from Decepticon's GitHub releases and checked against the checksum built into Tellurion. Your engagements in ~/.decepticon are not touched."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.install() }
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Decepticon \(DecepticonPin.version) is installed and not set up yet")
                .font(Tellurion.font(.heading, weight: .semibold))
                .foregroundColor(Tellurion.text)
            Text("It has no model and no configuration (no .env in ~/.decepticon). Tellurion doesn't choose a provider or enter a key for you: Decepticon's own setup asks for them, in a terminal. Run Setup in Console opens one here and runs exactly this, the launcher by its full path, since “decepticon” alone isn't found unless ~/.local/bin is on your PATH:")
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(DecepticonWorkspace.setupCommand() ?? DecepticonPin.notPinnedText)
                .font(Tellurion.mono(.caption))
                .foregroundColor(Tellurion.text)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control).fill(Tellurion.ink))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Text("Its answers go to Decepticon's .env; Tellurion doesn't read them. When it is done, come back here: New Engagement is then the way to start.")
                .font(Tellurion.font(.caption))
                .foregroundColor(Tellurion.dim)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Run Setup in Console") { model.runSetup() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                Button("Check Again") { model.poll() }
            }
        }
        .padding(18)
        .tellurionPanel(fill: Tellurion.raised)
    }

    @ViewBuilder
    private var runCard: some View {
        if let run = model.run {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TellurionSectionLabel("Run")
                    Spacer()
                    Text("Time limit \(run.deadline.formatted(date: .omitted, time: .shortened))")
                        .font(Tellurion.font(.caption))
                        .foregroundColor(Tellurion.muted)
                }
                Text(run.name).font(Tellurion.mono(.body)).foregroundColor(Tellurion.text)
                if model.approvals.isEmpty {
                    Text("Nothing is waiting for your answer.")
                        .font(Tellurion.font(.label))
                        .foregroundColor(Tellurion.muted)
                } else {
                    ForEach(model.approvals) { request in
                        approvalRow(request)
                    }
                }
            }
            .padding(15)
            .tellurionPanel(active: !model.approvals.isEmpty)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("No run under way.")
                    .font(Tellurion.font(.heading, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                Text("An engagement starts from the New Engagement form: a target you're authorized to test, what else is in and out of scope, a spending cap and whether Decepticon asks before high-impact actions.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("New Engagement…") { model.trigger(page: .new) }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
            }
            .padding(15)
            .tellurionPanel()
        }
    }

    private func approvalRow(_ request: DecepticonApprovals.Request) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "hand.raised.fill").foregroundColor(Tellurion.gold)
                Text("\(request.agent.isEmpty ? "An agent" : request.agent) wants to use \(request.tool)")
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                Spacer()
                Text("\(request.secondsLeft()) s left")
                    .font(Tellurion.mono(.caption))
                    .foregroundColor(Tellurion.muted)
            }
            if !request.reason.isEmpty {
                Text(request.reason).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !request.arguments.isEmpty {
                Text(request.arguments).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.dim)
                    .lineLimit(4)
            }
            HStack {
                Button("Deny") { model.decide(request, allow: false) }
                Button("Allow") { model.decide(request, allow: true) }
                Spacer()
                Text(request.silenceText)
                    .font(Tellurion.font(.caption))
                    .foregroundColor(request.silence == .refuses ? Tellurion.dim : Tellurion.warn)
            }
        }
        .padding(10)
        .tellurionPanel(fill: Tellurion.raised)
    }

    private var servicesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TellurionSectionLabel("Services")
                Spacer()
                Text("\(model.services.filter(\.running).count) running")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
            }
            if model.services.isEmpty {
                Text("None running. They start with an engagement and keep running, with this window closed too, until you stop them.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.services.prefix(12)) { service in
                    HStack(spacing: 8) {
                        Circle().fill(service.running ? Tellurion.live : Tellurion.dim).frame(width: 6, height: 6)
                        Text(service.name).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text)
                        Spacer()
                        Text(service.health.isEmpty ? service.state : service.health)
                            .font(Tellurion.font(.caption))
                            .foregroundColor(service.running ? Tellurion.muted : Tellurion.dim)
                    }
                }
            }
        }
        .padding(15)
        .tellurionPanel()
    }

    private var recentEngagements: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                TellurionSectionLabel("Engagements")
                Spacer()
                Button("All") { model.trigger(page: .engagements) }
            }
            if model.engagements.isEmpty {
                Text("None yet.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
            } else {
                ForEach(model.engagements.prefix(5)) { engagement in
                    HStack(spacing: 9) {
                        Image(systemName: engagement.ready ? "checkmark.shield.fill" : "shield")
                            .foregroundColor(engagement.ready ? Tellurion.live : Tellurion.warn)
                        Text(engagement.name).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text)
                        Spacer()
                        Button("Open…") { model.ask(toOpen: engagement, continuing: false) }
                    }
                    .padding(9)
                    .tellurionPanel(fill: Tellurion.raised)
                }
            }
        }
    }
}
#endif
