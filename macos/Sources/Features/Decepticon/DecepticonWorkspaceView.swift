#if os(macOS)
import AppKit
import SwiftUI

struct DecepticonWorkspaceView: View {
    @ObservedObject var model = DecepticonWorkspace.shared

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
