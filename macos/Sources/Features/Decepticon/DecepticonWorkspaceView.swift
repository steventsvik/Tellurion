#if os(macOS)
import AppKit
import SwiftUI

struct DecepticonWorkspaceView: View {
    @ObservedObject private var model = DecepticonWorkspace.shared

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                Rectangle().fill(Tellurion.line).frame(height: 1)
                HStack(spacing: 0) {
                    sidebar
                    Rectangle().fill(Tellurion.line).frame(width: 1)
                    workspace
                }
            }
            if let alert = model.alert {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Label(alert, systemImage: "exclamationmark.triangle.fill")
                            .font(Tellurion.font(.label))
                            .foregroundColor(Tellurion.warn)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button {
                            model.dismissAlert()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .tellurionPanel(fill: Tellurion.raised)
                    .padding(16)
                }
            }
        }
        .frame(minWidth: 980, minHeight: 680)
        .background(Tellurion.ink)
        .onAppear { model.attach() }
        .onDisappear { model.detach() }
        .sheet(item: $model.opening) { opening in
            DecepticonOpenSheet(opening: opening, model: model)
        }
    }

    private var ready: Bool { model.state == .installed || model.state == .running }

    private var header: some View {
        HStack(spacing: 12) {
            DecepticonMark(size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Decepticon")
                    .font(Tellurion.font(.title, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                Text("Red team engagements for targets you're authorized to test")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
            }
            Spacer()
            statusPill
            if ready {
                Button("Console") { model.openConsole() }
                if model.run != nil {
                    Button("Stop Run") { model.stopRun() }
                        .help("Cancels the engagement's run. The services stay up.")
                }
                Button(model.stopping ? "Stopping…" : "Stop Services") { model.stopServices() }
                    .disabled(model.stopping)
                    .help("Stops Decepticon's services. Engagements and conversations are kept.")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 14)
        .background(Tellurion.ink)
    }

    private var statusPill: some View {
        HStack(spacing: 7) {
            Circle().fill(model.state == .running ? Tellurion.live : Tellurion.dim).frame(width: 7, height: 7)
            Text(statusTitle)
                .font(Tellurion.font(.label, weight: .semibold))
                .foregroundColor(Tellurion.muted)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Tellurion.raised))
        .overlay(Capsule().strokeBorder(Tellurion.line, lineWidth: 1))
    }

    private var statusTitle: String {
        switch model.state {
        case .unknown: return "Checking"
        case .notInstalled: return "Not installed"
        case .otherLauncher: return "Not \(DecepticonPin.version)"
        case .needsFiles: return "Incomplete"
        case .needsSetup: return "Needs setup"
        case .installed: return "Stopped"
        case .running: return "Running"
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("DECEPTICON")
                .font(Tellurion.font(.micro, weight: .semibold))
                .kerning(1.1)
                .foregroundColor(Tellurion.muted)
                .padding(.horizontal, 12)
                .padding(.top, 14)
                .padding(.bottom, 4)
            ForEach(DecepticonWorkspace.Page.allCases.filter { $0.offered(in: model.state) }) { page in
                Button {
                    model.trigger(page: page)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: page.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 20)
                            .foregroundColor(page == model.page ? Tellurion.gold : Tellurion.muted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(page.title).font(Tellurion.font(.label, weight: .semibold))
                            Text(page.detail)
                                .font(Tellurion.font(.micro))
                                .foregroundColor(Tellurion.dim)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(Tellurion.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control)
                        .fill(page == model.page ? Tellurion.raised : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("Pinned to \(DecepticonPin.version)")
                .font(Tellurion.mono(.caption))
                .foregroundColor(Tellurion.dim)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
        }
        .frame(width: 192)
        .background(Tellurion.panel)
    }

    @ViewBuilder
    private var workspace: some View {
        switch model.page.offered(in: model.state) ? model.page : .overview {
        case .overview: overview
        case .new: DecepticonNewEngagement(model: model)
        case .engagements: engagements
        case .console: console
        case .diagnostics: diagnostics
        }
    }

    // MARK: Overview

    private var overview: some View {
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

    private var otherLauncherCard: some View {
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

    private var filesCard: some View {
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

    // MARK: Engagements

    private var engagements: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Engagements")
                    .font(Tellurion.font(.large, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                Text("Each engagement owns its scope, conversations and findings, in ~/.decepticon/workspace. A scope can't be changed once it is set: a different authorization is a new engagement. Opening one shows its scope and asks again that you may test it.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if model.engagements.isEmpty {
                    Text("No engagements yet.")
                        .font(Tellurion.font(.body))
                        .foregroundColor(Tellurion.dim)
                        .padding(.top, 8)
                } else {
                    ForEach(model.engagements) { engagement in
                        HStack(spacing: 10) {
                            Image(systemName: engagement.ready ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                                .font(.system(size: 17))
                                .foregroundColor(engagement.ready ? Tellurion.live : Tellurion.warn)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(engagement.name).font(Tellurion.mono(.body)).foregroundColor(Tellurion.text)
                                Text(engagement.scopeNote)
                                    .font(Tellurion.font(.caption))
                                    .foregroundColor(Tellurion.muted)
                            }
                            Spacer()
                            Button("Open…") { model.ask(toOpen: engagement, continuing: false) }
                            Button("Continue…") { model.ask(toOpen: engagement, continuing: true) }
                        }
                        .padding(13)
                        .tellurionPanel()
                    }
                }
                if DecepticonWorkspace.Page.new.offered(in: model.state) {
                    Button("New Engagement…") { model.trigger(page: .new) }
                        .buttonStyle(TellurionButtonStyle(prominent: true))
                } else if model.state != .unknown {
                    Text("A new engagement can be made once Decepticon \(DecepticonPin.version) is installed and set up: see the Overview.")
                        .font(Tellurion.font(.label))
                        .foregroundColor(Tellurion.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Console

    private var console: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "apple.terminal")
                    .foregroundColor(Tellurion.gold)
                Text("Decepticon's CLI")
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                Text("This is your own terminal. What you type here is yours: Tellurion's form, limits and questions don't apply to it.")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Tellurion.panel)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let surface = model.console {
                DecepticonTerminal(surface: surface).id(ObjectIdentifier(surface))
            } else {
                VStack(spacing: 10) {
                    Text("No console open.").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    Button("Open Console") { model.openConsole() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: Diagnostics

    private var diagnostics: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Version, data and checks")
                    .font(Tellurion.font(.large, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                VStack(alignment: .leading, spacing: 8) {
                    fact("Version", "Decepticon \(DecepticonPin.version) (commit \(DecepticonPin.commit.prefix(9))). Tellurion never updates it by itself: a newer version comes with a Tellurion update.")
                    fact("Launcher", "~/.local/bin/decepticon. \(launcherNote)")
                    fact("Containers", "The images tagged \(DecepticonPin.version), as the release's docker-compose.yml names them. That file, config/litellm.yaml and .version in ~/.decepticon are checked before every start; a tag is not a checksum, so which image it names is Decepticon's makers' to say.")
                    fact("Data", "~/.decepticon: its configuration (.env), and each engagement's scope, transcripts and findings under workspace/. The services' databases are in Docker volumes. None of it is in Tellurion's own folders, and removing Tellurion removes none of it.")
                    HStack {
                        Button("Show Data in Finder") { model.revealHome() }
                        if model.state != .notInstalled { Button("Show Launcher in Finder") { model.revealLauncher() } }
                    }
                }
                .padding(14)
                .tellurionPanel()

                switch model.state {
                case .notInstalled:
                    DecepticonInstallCard(model: model)
                case .otherLauncher:
                    otherLauncherCard
                case .needsFiles:
                    filesCard
                case .unknown:
                    EmptyView()
                case .needsSetup, .installed, .running:
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button(model.checking ? "Checking…" : "Run Decepticon's Diagnostics") { model.runDoctor() }
                                .disabled(model.checking)
                            Button("Logs") { model.showLogs() }
                            Spacer()
                        }
                        if let summary = model.doctorSummary {
                            Text(summary)
                                .font(Tellurion.font(.label))
                                .foregroundColor(Tellurion.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .tellurionPanel()
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var launcherNote: String {
        switch model.state {
        case .notInstalled: return "Not installed."
        case .otherLauncher: return "Not the pinned release's: nothing is run with it."
        case .unknown: return "Checking."
        case .needsFiles, .needsSetup, .installed, .running: return "Its checksum matches the one built into Tellurion, and is checked again before every run."
        }
    }

    private func fact(_ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                .frame(width: 70, alignment: .leading)
            Text(text).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

/// What is shown when there is no Decepticon on this Mac: what it is, what it needs, where
/// it goes, and the one button that installs it.
struct DecepticonInstallCard: View {
    @ObservedObject var model: DecepticonWorkspace

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DecepticonMark(size: 44)
            Text("Install Decepticon \(DecepticonPin.version)")
                .font(Tellurion.font(.large, weight: .semibold))
                .foregroundColor(Tellurion.text)
            Text("Decepticon is an open-source autonomous red-team agent: it runs real attack chains from a sandbox in Docker, against targets you are authorized to test. It needs Docker with 8 GB of memory and about 15 GB of disk.")
                .font(Tellurion.font(.body))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(DecepticonPin.installText)
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(DecepticonPin.risksText)
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("SHA-256 of the launcher (this Mac): \(DecepticonPin.shortHash)")
                .font(Tellurion.mono(.caption))
                .foregroundColor(Tellurion.dim)
                .textSelection(.enabled)
            HStack {
                Button(model.installing ? "Downloading…" : "Install \(DecepticonPin.version)") { model.install() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .disabled(model.installing)
                if let url = URL(string: DecepticonWorkspace.repository) {
                    Link("Decepticon on GitHub", destination: url)
                }
                Spacer()
            }
        }
        .padding(22)
        .frame(maxWidth: 620, alignment: .leading)
        .tellurionPanel(fill: Tellurion.raised)
    }
}

/// The New Engagement form: the one way an engagement starts.
struct DecepticonNewEngagement: View {
    @ObservedObject var model: DecepticonWorkspace

    var body: some View {
        // Running services are not in the way of the button: pressing it asks about them.
        let problems = model.launchProblems(stoppingServices: true)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Engagement")
                    .font(Tellurion.font(.large, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                group("Target") {
                    field("Name", "payments-lab", text: $model.form.name)
                    field("Target", "https://staging.example.com", text: $model.form.target)
                    field("Also in scope", "Hosts, addresses or ranges, separated by commas", text: $model.form.alsoInScope)
                    field("Out of scope", "Hosts, addresses or ranges it must not touch", text: $model.form.outOfScope)
                    field("Goal", "What the engagement is for", text: $model.form.goal)
                    note("Network targets only: web addresses, hosts, addresses and ranges.")
                }
                group("What you authorize") {
                    if model.form.targets.isEmpty {
                        note("Nothing yet: give a target above.")
                    } else {
                        scopeList("In scope", model.form.targets)
                        scopeList("Out of scope", model.form.exclusions.isEmpty ? ["Nothing listed"] : model.form.exclusions)
                    }
                    note("This list, entry for entry, is the scope Tellurion writes into the engagement's folder before anything starts, and Decepticon refuses what is outside it. A web address counts as its host, on every port; a host is that host and not its subdomains. Decepticon also looks a host up in public certificate records, which adds nothing to this list. The scope can't be changed afterwards.")
                }
                group("Limits") {
                    HStack(spacing: 18) {
                        number("Spending cap for this engagement (USD)", value: $model.form.cap)
                        number("Cap per agent (USD)", value: $model.form.perAgentCap)
                        number("Time limit (hours)", value: $model.form.hours)
                    }
                    note("Decepticon warns at 70% of the cap and stops at it. Its own count may be lower than the real cost.")
                    note(DecepticonLaunch.capNote)
                    note("The time limit counts from Launch, starting the services included, and is written into the scope: when it is up Decepticon refuses every further action for this engagement, with Tellurion closed too, and Tellurion stops the run if it is open. To go on after that, make a new engagement.")
                    Toggle("Ask me before high-impact actions", isOn: Binding(get: { model.form.askBefore }, set: setAskBefore))
                        .font(Tellurion.font(.label))
                        .foregroundColor(Tellurion.text)
                    note(DecepticonLaunch.approvalNote)
                    Toggle("Send usage data to Decepticon's makers", isOn: $model.form.telemetry)
                        .font(Tellurion.font(.label))
                        .foregroundColor(Tellurion.text)
                }
                Toggle(DecepticonLaunch.authorizationBox, isOn: $model.form.authorized)
                    .font(Tellurion.font(.label, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                if let problem = problems.first {
                    Text(problem).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button("Launch") { launch() }
                        .buttonStyle(TellurionButtonStyle(prominent: true))
                        .disabled(!problems.isEmpty || model.launchStep != nil)
                    if let step = model.launchStep {
                        ProgressView().controlSize(.small)
                        Text(step).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
    }

    /// Services that run may be in use, from the console for one: a launch stops them only
    /// after the user said so. Cancel is the default answer.
    private func launch() {
        guard model.servicesInUse else { return model.launch() }
        let alert = NSAlert()
        alert.messageText = "Stop Decepticon's services to start this engagement?"
        alert.informativeText = "They are running, perhaps for another engagement. They start again with this engagement's limits; whatever is running in them now stops."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Stop and Launch")
        if alert.runModal() == .alertSecondButtonReturn { model.launch(stoppingServices: true) }
    }

    /// Switching approval off asks first; Keep Asking is the default answer.
    private func setAskBefore(_ on: Bool) {
        guard !on else { return model.form.setAskBefore(true) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Run without asking?"
        alert.informativeText = DecepticonLaunch.approvalOffQuestion
        alert.addButton(withTitle: "Keep Asking")
        alert.addButton(withTitle: "Turn Off")
        if alert.runModal() == .alertSecondButtonReturn { model.form.setAskBefore(false, confirmed: true) }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            TellurionSectionLabel(title)
            content()
        }
        .padding(14)
        .tellurionPanel()
    }

    private func field(_ title: String, _ prompt: String, text: Binding<String>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                .frame(width: 96, alignment: .leading)
            TextField(prompt, text: text)
                .textFieldStyle(.roundedBorder)
                .font(Tellurion.font(.label))
        }
    }

    private func number(_ title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func scopeList(_ title: String, _ items: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                .frame(width: 96, alignment: .leading)
            Text(items.joined(separator: "\n")).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

/// Before a saved engagement is opened or continued: its scope as Decepticon enforces it,
/// and the same box as on the form, unticked every time.
private struct DecepticonOpenSheet: View {
    let opening: DecepticonWorkspace.Opening
    @ObservedObject var model: DecepticonWorkspace
    @State private var authorized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(opening.continuing ? "Continue “\(opening.name)”?" : "Open “\(opening.name)”?")
                .font(Tellurion.font(.heading, weight: .semibold))
                .foregroundColor(Tellurion.text)
            if let scope = opening.scope {
                list("In scope", scope.targets)
                list("Out of scope", scope.exclusions.isEmpty ? ["Nothing listed"] : scope.exclusions)
                if !opening.lacking.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(opening.lacking, id: \.self) { line in
                            Text(line).font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Decepticon's services are then restarted so they read this. Whatever is running in them stops.")
                            .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !scope.authorized() {
                    Text(DecepticonWorkspace.timeOver(opening.name))
                        .font(Tellurion.font(.label)).foregroundColor(Tellurion.warn)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if let until = scope.until() {
                        Text("Its scope authorizes testing until \(until.formatted(date: .abbreviated, time: .shortened)). After that Decepticon refuses every action for it.")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Tellurion lists its approval requests and stops its run after \(DecepticonLaunch.defaultHours) hours, or when that time ends if it is sooner, if Tellurion is open then.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle(DecepticonLaunch.authorizationBox, isOn: $authorized)
                        .font(Tellurion.font(.label, weight: .semibold))
                        .foregroundColor(Tellurion.text)
                }
            } else {
                Text("This engagement has no scope file Tellurion can read (plan/roe.json), so it can't be opened from here. Make a new engagement.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.opening = nil }
                    .keyboardShortcut(.cancelAction)
                if opening.scope?.authorized() == true {
                    Button(opening.continuing ? "Continue" : "Open") { model.open(opening, authorized: authorized) }
                        .buttonStyle(TellurionButtonStyle(prominent: true))
                        .disabled(!authorized)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(Tellurion.panel)
    }

    private func list(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        Text(item).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.text)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
        }
    }
}

private struct DecepticonTerminal: NSViewRepresentable {
    let surface: Ghostty.SurfaceView

    func makeNSView(context: Context) -> SurfaceScrollView {
        let view = SurfaceScrollView(contentSize: .zero, surfaceView: surface)
        DispatchQueue.main.async { Ghostty.moveFocus(to: surface) }
        return view
    }

    func updateNSView(_ view: SurfaceScrollView, context: Context) {
        view.needsLayout = true
    }
}

struct DecepticonMark: View {
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: "shield.lefthalf.filled")
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundColor(Tellurion.ink)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control).fill(Tellurion.gold))
            .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control)
                .strokeBorder(Tellurion.gold.opacity(0.55), lineWidth: 1))
    }
}
#endif
