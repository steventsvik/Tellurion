#if os(macOS)
import SwiftUI

/// The teams you saved: open one, close it, rename, copy or delete it.
struct SavedTeamsSection: View {
    let rows: [SavedTeamRow]
    let source: SavedTeamsSource
    weak var tab: TerminalController?
    /// Told what went wrong or was left out, or nil once all went right.
    let report: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: row.name).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                        Text(verbatim: "\(ProjectPath.title(row.folder)) · \(row.members == 1 ? "1 agent" : "\(row.members) agents")" + (row.isOpen ? " · Open" : ""))
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if row.isOpen {
                        Button("Close…") { close(row) }.buttonStyle(TellurionButtonStyle()).help("Close this team's terminals")
                    } else {
                        Button("Open") { open(row) }.buttonStyle(TellurionButtonStyle())
                            .help("Start this team's agents in new tabs")
                    }
                    Menu {
                        Button("Rename…") {
                            TeamQuestion.text("Rename \(row.name)", "What to call this saved team.", current: row.name, button: "Rename") { name in
                                attempt { try source.rename(row.id, to: name) }
                            }
                        }
                        Button("Duplicate") { attempt { try source.duplicate(row.id) } }
                        Divider()
                        Button("Delete…") {
                            TeamQuestion.ask("Delete the saved team \(row.name)?", "It can't be opened again. No terminal is closed.", button: "Delete") {
                                attempt { try source.delete(row.id) }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).foregroundColor(Tellurion.muted)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26, height: 24)
                    .accessibilityLabel("Actions for \(row.name)")
                }
                .padding(.horizontal, 8).frame(minHeight: 44)
                .accessibilityElement(children: .contain)
                .transition(.opacity)
            }
        }
    }

    private func close(_ row: SavedTeamRow) {
        guard let question = source.closing(row.id) else { return report(nil) }
        TeamQuestion.ask(question.title, question.message, button: question.button) { attempt(question.close) }
    }

    private func open(_ row: SavedTeamRow) {
        do { report(Self.notice(try source.open(row.id, from: tab))) } catch { report(error.localizedDescription) }
    }

    /// The lines an action answered with, as one notice; nil when it had nothing to say.
    static func notice(_ lines: [String]) -> String? { lines.isEmpty ? nil : lines.joined(separator: "\n") }

    private func attempt(_ action: () throws -> Void) {
        do {
            try action()
            report(nil)
        } catch {
            report(error.localizedDescription)
        }
    }
}
#endif
