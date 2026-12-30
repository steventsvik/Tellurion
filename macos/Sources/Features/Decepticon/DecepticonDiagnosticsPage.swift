#if os(macOS)
import AppKit
import SwiftUI

extension DecepticonWorkspaceView {
    // MARK: Diagnostics

    var diagnostics: some View {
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
                                .textSelection(.enabled)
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
#endif
