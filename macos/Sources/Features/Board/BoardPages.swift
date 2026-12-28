#if os(macOS)
import SwiftUI

/// The Teams page on a board. A board's orchestrators are cards on it, each wired to the
/// tiles it directs, so the page lists them and takes you to one; it doesn't keep a second kind.
struct BoardOrchestratorsPage: View {
    let controller: BoardController
    @ObservedObject var model: BoardModel

    /// What the Tools and command palette searches say of it. They search these words too, so
    /// "orchestrator" still finds the page.
    static let summary = "This board's managers (orchestrators), and a new one"

    var body: some View {
        let cards = model.cards.filter { $0.kind == .orchestrator }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("This board's managers (orchestrators)").font(Tellurion.font(.heading, weight: .semibold)).foregroundColor(Tellurion.text)
                Spacer()
                Button("New Orchestrator…") { add() }.buttonStyle(TellurionButtonStyle(prominent: true))
            }
            if cards.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: BoardCard.Kind.orchestrator.symbol).font(.system(size: 26)).foregroundColor(Tellurion.muted)
                    Text("No orchestrator on this board yet").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
                    Text("An orchestrator is a card on the board. Wire it to the terminals it should direct, then tell it what you want done.")
                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        .multilineTextAlignment(.center).frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(cards) { card in
                            let wired = controller.orchestrator(card.id).map { controller.wiredAgents($0).count } ?? 0
                            Button { show(card.id) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: card.kind.symbol).foregroundColor(Tellurion.gold).frame(width: 20)
                                    Text(card.title).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                                    Spacer()
                                    Text(wired == 0 ? "Nothing wired" : wired == 1 ? "1 terminal" : "\(wired) terminals")
                                        .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Tellurion.muted)
                                }
                                .padding(.horizontal, 12).frame(height: 38)
                                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).fill(Tellurion.panel))
                                .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Go to this orchestrator on the board")
                        }
                    }
                }
            }
        }
        .padding(18)
    }

    private func add() {
        SidebarPages.shared.close()
        model.showOrchestratorComposer = true
    }

    private func show(_ id: UUID) {
        SidebarPages.shared.close()
        controller.raise(id: id)
        controller.zoom(toNode: id)
    }
}
#endif
