#if os(macOS)
import SwiftUI

/// What the agent wants to do and may not without you: the exact command or change, and
/// your answer. It waits as long as it takes.
struct AgentAskCard: View {
    let ask: ProtocolAsk
    let name: String
    let more: Int
    let answer: (ProtocolAsk.Answer) -> Void
    @State private var tall: CGFloat?
    /// The next question takes this one's place: the second click of two would allow it unread.
    @State private var settled = false

    private static let tallest: CGFloat = 220

    /// The height before it has been measured.
    private static func guess(_ detail: String) -> CGFloat {
        CGFloat(detail.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + 1 + $1.count / 72 }) * 15 + 18
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Needs you").font(Tellurion.font(.caption, weight: .semibold)).foregroundColor(Tellurion.gold)
                Text(verbatim: "\(name) wants to: \(ask.title)").font(Tellurion.font(.label, weight: .medium)).foregroundColor(Tellurion.text)
                    .fixedSize(horizontal: false, vertical: true)
                if more > 0 { Text("\(more) more after this").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted) }
            }
            if let detail = ask.detail {
                ScrollView {
                    Text(verbatim: detail).font(Tellurion.mono(.label)).foregroundColor(Tellurion.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(9)
                        .background(GeometryReader { box in
                            Color.clear.onAppear { tall = box.size.height }.onChange(of: box.size.height) { tall = $0 }
                        })
                }
                .frame(height: min(tall ?? Self.guess(detail), Self.tallest))
                .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(Tellurion.ink))
            }
            // What doesn't fit is said, so nobody allows a command whose end they never saw.
            if let detail = ask.detail, (tall ?? Self.guess(detail)) > Self.tallest {
                Text("There is more: \(detail.split(separator: "\n", omittingEmptySubsequences: false).count) lines in all. Scroll to read the rest.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.gold)
            }
            if let choice = ask.choice {
                Text(verbatim: "\(name) offers more than one way to go on. Allow Once picks “\(choice)”.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.gold).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if ask.allow != nil {
                    Button("Allow Once") { if settled { answer(.once) } }.buttonStyle(TellurionButtonStyle(prominent: true))
                    Button("Allow Until It Answers") { if settled { answer(.restOfTurn) } }.buttonStyle(TellurionButtonStyle())
                        .help("Allows this and everything else it asks until this answer is done. The next message asks again.")
                }
                Button("Don't Allow") { answer(.no) }.buttonStyle(TellurionButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: 620, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.gold.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card).stroke(Tellurion.gold.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .task { settled = (try? await Task.sleep(nanoseconds: 500_000_000)) != nil }
    }
}
#endif
