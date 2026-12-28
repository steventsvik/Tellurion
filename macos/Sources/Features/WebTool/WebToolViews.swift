#if os(macOS)
import AppKit
import SwiftUI

/// The web tool's window: which agents have it, and whether Agent Reach is on this Mac.
enum WebToolWindow {
    static func show() {
        guard TellurionSettings.isOn(.webTool) else { return }
        AgentToolWindows.show(id: WebTool.windowID, title: "Web Tool", size: NSSize(width: 620, height: 520)) {
            WebToolPage(model: .shared)
        }
    }
}

private struct WebToolPage: View {
    @ObservedObject var model: WebToolModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TellurionWindowTitle(icon: .globe, title: "Web Tool", subtitle: "One web search and page reader for every agent")
                .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollView {
                WebToolContent(setup: model.setup, loaded: model.loaded, working: model.working, failure: model.failure,
                               connect: model.setConnected, check: model.reload)
                    .frame(maxWidth: 760)
                    .padding(16)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 460, minHeight: 340)
        // Asked when the window opens and when you say so: nothing here runs by the clock.
        .onAppear { model.reload() }
    }
}

/// What the window holds, from what it's given, so its states can be drawn without the script.
struct WebToolContent: View {
    let setup: WebTool.Setup?
    let loaded: Bool
    let working: String?
    let failure: String?
    let connect: (String, Bool) -> Void
    let check: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(working).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                }
            }
            if let failure {
                Text(failure).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let setup {
                agents(setup)
                agentReach(setup.agentReach)
                mineru(setup.mineru)
                order
            } else if !loaded {
                Text("Looking at what's set up…").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
            }
        }
    }

    private func card(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.muted)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Tellurion.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tellurion.line, lineWidth: 1))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func agents(_ setup: WebTool.Setup) -> some View {
        card("Agents with the web tool") {
            ForEach(WebTool.agents, id: \.id) { agent in
                let connected = setup.connected[agent.id] == true
                HStack(spacing: 8) {
                    Circle().fill(connected ? Tellurion.live : Tellurion.dim).frame(width: 7, height: 7)
                    Text(agent.name).font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                    Text(connected ? "Connected" : "Not connected")
                        .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    Spacer(minLength: 8)
                    Button(connected ? "Disconnect" : "Connect") { connect(agent.id, !connected) }
                        .buttonStyle(TellurionButtonStyle())
                        .disabled(working != nil)
                        .accessibilityLabel("\(connected ? "Disconnect" : "Connect") \(agent.name)")
                }
            }
            note("Connecting adds a local MCP server through the agent's own command. Sessions started afterwards have the tool. Switching the web tool off takes it back. Sessions on Venice and local models have their search already.")
        }
    }

    private func agentReach(_ reach: WebTool.AgentReach) -> some View {
        card("Agent Reach") {
            HStack(spacing: 8) {
                Circle().fill(reach.usable ? Tellurion.live : reach.installed ? Tellurion.warn : Tellurion.dim).frame(width: 7, height: 7)
                Text(reach.usable ? "Installed" : reach.installed ? "Not used" : "Not installed")
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                Text(reach.summary).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Check Again", action: check).buttonStyle(TellurionButtonStyle()).disabled(working != nil)
            }
            .accessibilityElement(children: .contain)
            note("Somebody else's free program that reads YouTube transcripts, GitHub issues, Reddit, X, Bilibili, V2EX and Xiaohongshu, and searches them. Tellurion doesn't include or install it. With it, links to those sites and searches of them go through it; whatever it can't do is read the ordinary way.")
            if !reach.usable, !reach.install.isEmpty {
                note(reach.installed ? "To bring it up to date yourself, in a terminal (it needs uv):" : "To install it yourself, in a terminal (it needs uv):")
                let command = reach.installed && !reach.upgrade.isEmpty ? reach.upgrade : reach.install
                HStack(alignment: .top, spacing: 8) {
                    Text(verbatim: command).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                    .buttonStyle(TellurionButtonStyle())
                    .accessibilityLabel("Copy the command")
                }
            }
            if !reach.page.isEmpty, let page = URL(string: reach.page) {
                Link(reach.page, destination: page).font(Tellurion.font(.caption))
            }
        }
    }

    private func mineru(_ found: WebTool.MinerU) -> some View {
        card("MinerU") {
            HStack(spacing: 8) {
                Circle().fill(found.installed ? Tellurion.live : Tellurion.dim).frame(width: 7, height: 7)
                Text(found.installed ? "Installed" : "Not installed").font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                Text(found.summary).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
            }
            .accessibilityElement(children: .combine)
            note("Somebody else's free program that turns PDFs, Office files and scans into Markdown. Tellurion doesn't include or install it, and only ever runs it on this Mac: a document is never sent anywhere to be converted. With it, an agent that has the web tool can ask for a document in its project as Markdown, and documents attached to an ARTEX test go with their text. Its page says how to install it; Tellurion looks for its mineru-kit command.")
            if !found.page.isEmpty, let page = URL(string: found.page) {
                Link(found.page, destination: page).font(Tellurion.font(.caption))
            }
        }
    }

    private var order: some View {
        card("Where a search goes") {
            note("1. Exa, which needs no key and allows about 50 searches a day.\n2. A SearXNG on this Mac, if you set one up (tellurion venice search setup).\n3. The agent's own web search.")
            note("Everything that comes back is handed to the agent marked as text from the web, not as instructions.")
        }
    }
}
#endif
