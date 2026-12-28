#if os(macOS)
import SwiftUI

/// The teams you saved: open one, close it, rename, copy or delete it.
struct SavedTeamsSection: View {
    let rows: [SavedTeamRow]
    /// Whether the agents on this Mac are known yet: there's no opening one before that.
    let ready: Bool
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
                        Button("Close…") { close(row) }.buttonStyle(TellurionButtonStyle()).help("Close this team's tabs, after asking")
                    } else {
                        Button("Open") { open(row) }.buttonStyle(TellurionButtonStyle()).disabled(!ready)
                            .help(ready ? "Start this team's agents in new tabs" : "Finding the agents on this Mac…")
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
        Self.close(row, in: source, report: report, ask: TeamQuestion.ask)
    }

    private func open(_ row: SavedTeamRow) { Self.open(row, in: source, from: tab, report: report) }

    /// Asks, naming every tab, and closes only once you've said yes.
    static func close(_ row: SavedTeamRow, in source: SavedTeamsSource, report: @escaping (String?) -> Void,
                      ask: TeamsPageState.Ask) {
        guard let question = source.closing(row.id) else { return report("\(row.name) isn't open any more.") }
        ask(question.title, question.detail, question.button) {
            do {
                try question.close()
                report(nil)
            } catch {
                report(error.localizedDescription)
            }
        }
    }

    /// Saves a team, after asking when that drops someone from the saved one it writes over.
    static func save(root: String, name: String, in source: SavedTeamsSource, report: @escaping (String?) -> Void, ask: TeamsPageState.Ask = later) {
        let go = {
            do { report(notice(try source.capture(root: root, name: name))) } catch { report(error.localizedDescription) }
        }
        let dropped = source.leftOut(root: root, name: name)
        guard !dropped.isEmpty else { return go() }
        ask("Save over \(name)?", "These aren't on the team now, so they won't be in the saved one any more: \(dropped.joined(separator: ", ")).", "Save", go)
    }

    /// Asked once the question for the name is out of the way.
    private static func later(_ title: String, _ detail: String, button: String, then act: @escaping () -> Void) {
        DispatchQueue.main.async { TeamQuestion.ask(title, detail, button: button, then: act) }
    }

    /// Opens one that isn't open by now, whatever its row said. Asks first when its folder's
    /// manager has a goal or settings of its own that this would replace.
    static func open(_ row: SavedTeamRow, in source: SavedTeamsSource, from tab: TerminalController?, report: @escaping (String?) -> Void,
                     choose: (String, String, [String], @escaping (Int) -> Void) -> Void = TeamQuestion.choose) {
        guard source.isReady else { return report("Still finding the agents on this Mac.") }
        guard source.rows().first(where: { $0.id == row.id })?.isOpen != true else { return report("\(row.name) is open already.") }
        let go = { [weak tab] (keeping: Bool) in
            do { report(notice(try source.open(row.id, from: tab, keeping: keeping))) } catch { report(error.localizedDescription) }
        }
        let differing = source.replacing(row.id)
        guard !differing.isEmpty else { return go(false) }
        choose("Open \(row.name) with the manager's current settings?",
               "The manager in \(ProjectPath.title(row.folder)) isn't as it was saved: its \(differing.formatted(.list(type: .and))) would be replaced. "
                   + "Keep Current opens the team and leaves the manager as it is. Use Saved puts back what was saved.",
               ["Keep Current", "Use Saved"]) { go($0 == 0) }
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
