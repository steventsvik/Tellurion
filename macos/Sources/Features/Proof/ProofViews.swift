#if os(macOS)
import AppKit
import SwiftUI

/// The row above a review's files that opens its proof.
struct ProofRow: View {
    let item: ReviewItem
    let selected: Bool
    @ObservedObject private var checks = ProjectChecks.shared

    var body: some View {
        let facts = ProofOfWork.shared.facts(for: item)
        HStack(spacing: 7) {
            Image(systemName: ProofStyle.symbol(facts)).font(Tellurion.font(.label)).foregroundColor(ProofStyle.color(facts)).frame(width: 15)
            VStack(alignment: .leading, spacing: 0) {
                Text("Proof of work").font(Tellurion.font(.label)).foregroundColor(Tellurion.text)
                Text(ProofFacts.headline(facts)).font(Tellurion.font(.micro)).foregroundColor(Tellurion.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(selected ? Tellurion.raised : .clear))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

enum ProofStyle {
    static func symbol(_ tone: ProofFact.Tone) -> String {
        switch tone {
        case .good: return "checkmark.circle.fill"
        case .plain: return "circle"
        case .look: return "eye.circle.fill"
        case .bad: return "xmark.octagon.fill"
        }
    }

    static func color(_ tone: ProofFact.Tone) -> Color {
        switch tone {
        case .good: return Tellurion.live
        case .plain: return Tellurion.muted
        case .look: return Tellurion.warn
        case .bad: return Tellurion.danger
        }
    }

    private static func worst(_ facts: [ProofFact]) -> ProofFact.Tone {
        [.bad, .look, .good].first { tone in facts.contains { $0.tone == tone } } ?? .plain
    }

    static func symbol(_ facts: [ProofFact]) -> String { symbol(worst(facts)) }
    static func color(_ facts: [ProofFact]) -> Color { color(worst(facts)) }
}

/// A review's proof page, kept up to date.
struct ProofView: View {
    let item: ReviewItem
    @ObservedObject private var proof = ProofOfWork.shared
    @ObservedObject private var checks = ProjectChecks.shared
    @ObservedObject private var servers = LocalhostSessions.shared
    @AppStorage(ProofOfWork.autoWriteKey) private var autoWrite = false
    @State private var path = ""
    @State private var message: String?

    var body: some View {
        ScrollView {
            ProofPage(facts: proof.facts(for: item), pictures: proof.pictures[item.id], picturing: proof.picturing.contains(item.id),
                      hasPage: ProofOfWork.page(of: item.repoRoot) != nil, writing: proof.writing[item.id],
                      agent: ReviewInbox.shared.surface(for: item) == nil ? nil : item.agent.displayName, message: message,
                      path: $path, autoWrite: $autoWrite,
                      open: { ReviewSelection.shared.filePath = $0 }, ask: { message = proof.ask(about: item) },
                      take: takeAgain, write: { proof.write(item) })
        }
        .onAppear { path = ProofOfWork.path(for: item.repoRoot) }
        .onChange(of: item.repoRoot) { path = ProofOfWork.path(for: $0) }
        .onChange(of: item.id) { _ in message = nil }
    }

    private func takeAgain() {
        ProofOfWork.setPath(path.trimmingCharacters(in: .whitespacesAndNewlines), for: item.repoRoot)
        // Return in the field asks as often as it's pressed.
        if !proof.picturing.contains(item.id) { proof.takeAfter(item) }
    }
}

/// What the proof page shows: what the check and the diff say, the page before and after, and a
/// few lines from a model on this Mac when you ask for them.
struct ProofPage: View {
    let facts: [ProofFact]
    var pictures: ProofOfWork.Pictures?
    var picturing = false
    /// The project's dev server is up, so there's a page to picture.
    var hasPage = false
    var writing: ProofOfWork.Writing?
    /// The agent that did the work, while it can still be asked.
    var agent: String?
    var message: String?
    @Binding var path: String
    @Binding var autoWrite: Bool
    var open: (String?) -> Void = { _ in }
    var ask: () -> Void = {}
    var take: () -> Void = {}
    var write: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            VStack(alignment: .leading, spacing: 2) {
                ForEach(facts) { fact in ProofFactRow(fact: fact) { open(fact.path) } }
            }
            page
            words
        }
        .padding(20)
        .frame(maxWidth: 820, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: ProofStyle.symbol(facts)).font(.system(size: 26)).foregroundColor(ProofStyle.color(facts))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(ProofFacts.headline(facts)).font(Tellurion.font(.title, weight: .semibold)).foregroundColor(Tellurion.text)
                Text(message ?? "Read from the diff and your project's check. No model was asked.")
                    .font(Tellurion.font(.label)).foregroundColor(message == nil ? Tellurion.muted : Tellurion.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if let agent, facts.contains(where: \.needsLooking) {
                Button("Ask \(agent)", action: ask)
                    .help("Sends the things to look at to the agent as one short message. This uses its model.")
            }
        }
    }

    // MARK: The page

    private var page: some View {
        VStack(alignment: .leading, spacing: 8) {
            TellurionSectionLabel("Your page, before and after") {
                HStack(spacing: 6) {
                    TextField("/", text: $path)
                        .textFieldStyle(.plain).font(Tellurion.mono(.caption)).frame(width: 130)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).strokeBorder(Tellurion.line))
                        .onSubmit(take)
                        .help("Which page of this project to picture, such as /pricing. Kept for next time.")
                        .accessibilityLabel("Page to picture")
                    Button("Take again", action: take)
                        .disabled(picturing || !hasPage)
                }
            }
            if let after = pictures?.after {
                ProofImages(before: pictures?.before, after: after).equatable()
                Text(caption(pictures)).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            } else {
                Text(picturing ? "Taking a picture…" : noPicture)
                    .font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            }
        }
    }

    private var noPicture: String {
        !hasPage
            ? "Pictures come from the project's dev server. Start it from New → Localhost Server and the next piece of work has them."
            : "No picture of this work. Take again pictures the page as it is now."
    }

    private func caption(_ pictures: ProofOfWork.Pictures?) -> String {
        guard let pictures else { return "" }
        guard pictures.before != nil else { return "\(pictures.address) · there's no picture from before the agent started" }
        guard let difference = pictures.difference else { return pictures.address }
        if difference < 0.0005 { return "\(pictures.address) · looks the same" }
        return "\(pictures.address) · \(difference < 0.01 ? "less than 1" : String(Int((difference * 100).rounded())))% of the picture changed"
    }

    // MARK: In words

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            TellurionSectionLabel("In words, from a model on this Mac") {
                Toggle("Write it every time", isOn: $autoWrite)
                    .toggleStyle(.checkbox).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .help("Each time an agent finishes, a model on this Mac writes this. Never a paid model.")
            }
            switch writing {
            case .written(let note):
                Text(note.text).font(Tellurion.font(.body)).foregroundColor(Tellurion.text).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Written by \(note.model). It can be wrong. Go by the facts above and the diff.")
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
            case .working:
                HStack(spacing: 8) {
                    PixelSpinner()
                    Text("A model on this Mac is reading the change…").font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                }
                .frame(minHeight: 28)
            case .failed(let why):
                HStack(spacing: 10) {
                    Text(why).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Try again", action: write)
                }
            case nil:
                Button("Describe this change", action: write)
                    .help("Asks Apple's model on this Mac, or yours in Ollama or LM Studio. Costs nothing.")
            }
        }
    }
}

private struct ProofFactRow: View {
    let fact: ProofFact
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: ProofStyle.symbol(fact.tone)).font(Tellurion.font(.body)).foregroundColor(ProofStyle.color(fact.tone))
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(fact.title).font(Tellurion.font(.body)).foregroundColor(Tellurion.text)
                    if let detail = fact.detail {
                        Text(detail).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted).lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                if fact.path != nil {
                    Image(systemName: "chevron.right").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).opacity(hovering ? 1 : 0.4)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous)
                .fill(hovering && fact.path != nil ? Tellurion.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Not `disabled`, which would dim the facts that have no file to open.
        .allowsHitTesting(fact.path != nil)
        .onHover { hovering = $0 }
    }
}

/// The pictures, read again only when they are others: not on each key typed in the page's path.
private struct ProofImages: View, Equatable {
    let before: Data?
    let after: Data

    var body: some View {
        if let after = NSImage(data: after) { ProofCompare(before: before.flatMap(NSImage.init(data:)), after: after) }
    }
}

/// Two pictures of one page with a line to drag between them. Nothing moves unless you move it.
struct ProofCompare: View {
    let before: NSImage?
    let after: NSImage
    @State private var split: CGFloat = 0.5

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                Image(nsImage: after).resizable().frame(width: size.width, height: size.height)
                if let before {
                    Image(nsImage: before).resizable().frame(width: size.width, height: size.height)
                        .mask(alignment: .leading) { Rectangle().frame(width: size.width * split) }
                    label("Before").padding(8)
                    label("After").padding(8).frame(maxWidth: .infinity, alignment: .trailing)
                    Rectangle().fill(Tellurion.gold).frame(width: 2, height: size.height).offset(x: size.width * split - 1)
                    Circle().fill(Tellurion.gold).frame(width: 22, height: 22)
                        .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundColor(Tellurion.ink))
                        .offset(x: size.width * split - 11, y: size.height / 2 - 11)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { split = min(1, max(0, $0.location.x / max(1, size.width))) },
                     including: before == nil ? .none : .all)
        }
        .aspectRatio(ProofCamera.size.width / ProofCamera.size.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous).strokeBorder(Tellurion.line))
        .accessibilityElement()
        .accessibilityLabel(before == nil ? "Picture of the page now" : "The page before and after")
        .accessibilityValue(before == nil ? "" : "\(Int(split * 100))% before")
        .accessibilityAdjustableAction { split = min(1, max(0, split + ($0 == .increment ? 0.1 : -0.1))) }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Tellurion.font(.micro, weight: .semibold)).foregroundColor(Tellurion.text)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Tellurion.Radius.small, style: .continuous).fill(Tellurion.ink.opacity(0.85)))
    }
}
#endif
