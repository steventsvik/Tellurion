#if os(macOS)
import AppKit
import SwiftUI

struct DecepticonWorkspaceView: View {
    @ObservedObject private var model = DecepticonWorkspace.shared
    @EnvironmentObject private var ghostty: Ghostty.App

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
            if let alert = model.alert, model.page != .console {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Label(alert, systemImage: "exclamationmark.triangle.fill")
                            .font(Tellurion.font(.label))
                            .foregroundColor(Tellurion.warn)
                        Spacer()
                        Button("Diagnostics") {
                            model.trigger(page: .diagnostics)
                        }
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
            if model.shownPage == .overview, model.state == .notInstalled {
                installPrompt
            }
        }
        .frame(minWidth: 980, minHeight: 680)
        .background(Tellurion.ink)
        .onAppear { model.attach(host: ghostty) }
        .onDisappear { model.detach() }
        .onReceive(NotificationCenter.default.publisher(for: VerticalTabsAgents.didChange)) { notification in
            guard let surface = notification.object as? Ghostty.SurfaceView,
                  surface === model.cli,
                  let info = VerticalTabsAgents.shared.info(for: surface),
                  info.activity == .ready || info.activity == .done || info.activity == .failed else { return }
            model.consoleReturned()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            DecepticonMark(size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Decepticon")
                    .font(Tellurion.font(.title, weight: .semibold))
                    .foregroundColor(Tellurion.text)
                Text("Autonomous red team engagements")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
            }
            Spacer()
            statusPill
            if model.state != .notInstalled {
                Button(model.cli == nil ? "Console" : "Command ↔") { model.openConsole() }
                Button("Home") { model.revealHome() }
                Button(model.stopping ? "Stopping…" : "Stop") { model.stopServices() }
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
            Circle().fill(statusColor).frame(width: 7, height: 7)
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

    private var statusColor: Color {
        switch model.state {
        case .running: return Tellurion.live
        case .notInstalled, .installed, .unknown: return Tellurion.dim
        }
    }

    private var statusTitle: String {
        switch model.state {
        case .unknown: return "Checking"
        case .notInstalled: return "Launcher needed"
        case .installed: return model.services.isEmpty ? "Ready" : "Stopped"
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
            ForEach(DecepticonWorkspace.Page.allCases) { page in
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
                .disabled(model.state == .notInstalled)
                .opacity(model.state == .notInstalled ? 0.48 : 1)
            }
            Spacer()
            if !model.version.isEmpty {
                Text(model.version)
                    .font(Tellurion.mono(.caption))
                    .foregroundColor(Tellurion.dim)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .frame(width: 192)
        .background(Tellurion.panel)
    }

    @ViewBuilder
    private var workspace: some View {
        switch model.page {
        case .overview:
            overview
        case .engagements:
            engagements
        case .console:
            console
        case .diagnostics:
            diagnostics
        }
    }

    private var installPrompt: some View {
        VStack(alignment: .leading, spacing: 16) {
            DecepticonMark(size: 56)
            Text("Install Decepticon")
                .font(Tellurion.font(.large, weight: .semibold))
                .foregroundColor(Tellurion.text)
            Text("Decepticon runs an isolated Docker stack and its own autonomous red-team CLI. Tellurion hosts the full console and keeps the engagement workflow in front of you.")
                .font(Tellurion.font(.body))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("The official installer adds the launcher. Setup then asks for a provider, model profile and credentials in this console.")
                .font(Tellurion.font(.caption))
                .foregroundColor(Tellurion.dim)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Install Decepticon") { model.install() }
                .buttonStyle(TellurionButtonStyle(prominent: true))
                Link("Decepticon on GitHub", destination: URL(string: DecepticonWorkspace.repository)!)
                Spacer()
            }
        }
        .padding(24)
        .frame(width: 470)
        .tellurionPanel(fill: Tellurion.raised)
        .shadow(color: .black.opacity(0.45), radius: 26)
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.services.contains(where: \.running) ? "Your red-team stack is live." : "Start an authorized engagement.")
                            .font(Tellurion.font(.large, weight: .semibold))
                            .foregroundColor(Tellurion.text)
                        Text("Red, Plan and Blue are Decepticon's own modes. The console keeps every slash command and live stream.")
                            .font(Tellurion.font(.label))
                            .foregroundColor(Tellurion.muted)
                    }
                    Spacer()
                }

                HStack(spacing: 12) {
                    action("Launch", "New engagement, setup and service start", "play.fill") {
                        model.launch()
                    }
                    action("Resume", "Latest session in the current engagement", "arrow.clockwise") {
                        model.resumeLatest()
                    }
                    action("Command", "The complete Decepticon CLI", "apple.terminal") {
                        model.openConsole()
                    }
                }

                servicesCard
                recentEngagements
            }
            .padding(24)
        }
    }

    private func action(_ title: String, _ detail: String, _ symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(alignment: .leading, spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Tellurion.gold)
                Text(title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                Text(detail)
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 98, alignment: .topLeading)
            .padding(14)
            .tellurionPanel(fill: Tellurion.raised)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                Text("Core services start with Launch. Specialist services come up inside Decepticon on demand.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
            } else {
                ForEach(model.services.prefix(8)) { service in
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
                Button("All") {
                    model.trigger(page: .engagements)
                }
            }
            if model.engagements.isEmpty {
                Text("Creating an engagement in Launch asks for its scope and writes the machine RoE Decepticon enforces.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
            } else {
                ForEach(model.engagements.prefix(5)) { engagement in
                    HStack(spacing: 9) {
                        Image(systemName: engagement.ready ? "checkmark.shield.fill" : "shield")
                            .foregroundColor(engagement.ready ? Tellurion.live : Tellurion.warn)
                        Text(engagement.name).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text)
                        Spacer()
                        Button("Attach") { model.attach(engagement) }
                    }
                    .padding(9)
                    .tellurionPanel(fill: Tellurion.raised)
                }
            }
        }
    }

    private var engagements: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Engagements")
                    .font(Tellurion.font(.large, weight: .semibold))
                Text("Each engagement owns its target scope, conversations and findings. A started scope is immutable; use a new engagement to test a different authorization.")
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
                            Button("Open") { model.attach(engagement) }
                            Button("Continue") { model.attach(engagement, continuing: true) }
                        }
                        .padding(13)
                        .tellurionPanel()
                    }
                }
                Button("Launch Decepticon") { model.launch() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
            }
            .padding(24)
        }
    }

    private var console: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "apple.terminal")
                    .foregroundColor(Tellurion.gold)
                Text("Full Decepticon CLI")
                    .font(Tellurion.font(.label, weight: .semibold))
                Text("All modes, commands and live streams")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.muted)
                Spacer()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Tellurion.panel)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            if let cli = model.cli {
                DecepticonTerminal(surface: cli)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var diagnostics: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Install and diagnostics")
                    .font(Tellurion.font(.large, weight: .semibold))
                Text("The official launcher installs Decepticon and its Compose stack. Setup and credential entry happen in the first-run wizard.")
                    .font(Tellurion.font(.label))
                    .foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Checked against Decepticon \(DecepticonWorkspace.checkedRelease).")
                    .font(Tellurion.font(.caption))
                    .foregroundColor(Tellurion.dim)

                if let binary = DecepticonWorkspace.executable() {
                    HStack {
                        Label(binary, systemImage: "checkmark.circle.fill")
                            .font(Tellurion.mono(.caption))
                            .foregroundColor(Tellurion.live)
                        Spacer()
                        Button("Onboard") { model.onboard() }
                        Button("Console") { model.openConsole() }
                        Button("Logs") { model.showLogs() }
                    }
                    .padding(12)
                    .tellurionPanel()
                    if let summary = model.doctorSummary {
                        Text(summary)
                            .font(Tellurion.font(.label))
                            .foregroundColor(Tellurion.muted)
                    }
                } else {
                    installCard
                }
            }
            .padding(24)
        }
    }

    private var installCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Installer")
                .font(Tellurion.font(.heading, weight: .semibold))
            Text("Run this in the console. The launcher is installed under your home folder; Tellurion keeps Decepticon's engagement data in this app's private support folder.")
                .font(Tellurion.font(.label))
                .foregroundColor(Tellurion.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("curl -fsSL https://decepticon.red/install | bash")
                .font(Tellurion.mono(.label))
                .foregroundColor(Tellurion.text)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control).fill(Tellurion.ink))
                .textSelection(.enabled)
            HStack {
                Button("Install") { model.install() }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                Button("Start") { model.launch() }
            }
        }
        .padding(16)
        .tellurionPanel(fill: Tellurion.raised)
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

private struct DecepticonMark: View {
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
