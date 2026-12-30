#if os(macOS)
import AppKit
import SwiftUI

extension DecepticonWorkspaceView {
    // MARK: Engagements

    var engagements: some View {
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
}
#endif
