#if os(macOS)
import AppKit
import SwiftUI

/// Models on Hugging Face that Ollama can run (GGUF files), from its public API: no account
/// is needed to browse or to download a public model. Ollama downloads one by name,
/// `hf.co/<repo>:<quantization>`. Gated models (some official releases) need an account
/// and an accepted license, so they only link to their page.
///
/// Searched once when the window first shows the section, and again only when you pick a
/// filter, search or press refresh. Nothing is polled.
@MainActor
final class HuggingFaceCatalog: ObservableObject {
    static let shared = HuggingFaceCatalog()

    enum Filter: String, CaseIterable, Identifiable {
        case popular = "Popular", coding = "Coding", uncensored = "Uncensored"
        var id: String { rawValue }

        /// What it searches for (nil: the most downloaded overall).
        var search: String? {
            switch self {
            case .popular: return nil
            case .coding: return "coder"
            case .uncensored: return "abliterated"
            }
        }
    }

    struct Model: Identifiable, Equatable {
        let repo: String
        let downloads: Int
        let likes: Int
        let gated: Bool
        /// The file Tellurion would download, once its size is known: a good default
        /// quantization (Q4_K_M if there is one).
        var quantization: String?
        var bytes: Int64?
        /// Its files have been looked up (quantization stays nil if none suits Ollama).
        var checked = false
        var id: String { repo }

        /// What Ollama pulls.
        var ollamaName: String? { quantization.map { "hf.co/\(repo):\($0)" } }
        var page: URL? { URL(string: "https://huggingface.co/\(repo)") }
    }

    @Published private(set) var models: [Model] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published var filter: Filter = .popular
    private var lastQuery: String?
    /// Counts the lists asked for: an answer to an earlier one is dropped.
    private var request = 0
    private var cache: [String: [Model]] = [:]

    /// Asks an address: what it said and its status, or nil when there was no answer.
    typealias Fetch = @Sendable (URL) async -> (Data, Int)?
    private let fetch: Fetch

    /// `fetch`: tests pass a stand-in for Hugging Face.
    init(fetch: @escaping Fetch = HuggingFaceCatalog.ask) { self.fetch = fetch }

    nonisolated static let ask: Fetch = { url in
        guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    nonisolated private static let api = URL(string: "https://huggingface.co/api/models")!

    /// The list for `filter`, or for `text` when there is one. Cached until refresh.
    func load(text: String = "", refresh: Bool = false) {
        let search = text.trimmingCharacters(in: .whitespaces).isEmpty ? filter.search : text.trimmingCharacters(in: .whitespaces)
        let key = search ?? ""
        if !refresh, key == lastQuery, !models.isEmpty { return }
        lastQuery = key
        request += 1
        let request = request
        error = nil
        if !refresh, let cached = cache[key] {
            models = cached
            loading = false
            // Left before all its files were looked up.
            if cached.contains(where: { !$0.checked }) { Task { [weak self] in await self?.fillSizes(for: key, request) } }
            return
        }
        loading = true
        Task { [weak self, fetch] in
            let result = await Self.search(search, fetch)
            guard let self, self.request == request else { return }
            self.loading = false
            switch result {
            case .success(let found):
                self.models = found
                self.cache[key] = found
                await self.fillSizes(for: key, request)
            case .failure(let message):
                self.models = []
                self.error = message
            }
        }
    }

    /// Looks up each model's files (one request each) to pick a quantization and its size.
    private func fillSizes(for key: String, _ request: Int) async {
        guard request == self.request else { return }
        let repos = models.filter { !$0.checked }.map(\.repo)
        await withTaskGroup(of: (String, String?, Int64?).self) { group in
            for repo in repos { group.addTask { [fetch] in await Self.pickFile(repo, fetch) } }
            for await (repo, quantization, bytes) in group {
                guard request == self.request, let index = models.firstIndex(where: { $0.repo == repo }) else { continue }
                models[index].quantization = quantization
                models[index].bytes = bytes
                models[index].checked = true
                cache[key] = models
            }
        }
    }

    // MARK: API

    private enum Result { case success([Model]), failure(String) }

    nonisolated private static func search(_ text: String?, _ fetch: Fetch) async -> Result {
        var components = URLComponents(url: api, resolvingAgainstBaseURL: false)!
        var query = [URLQueryItem(name: "filter", value: "gguf"), URLQueryItem(name: "sort", value: "downloads"),
                     URLQueryItem(name: "direction", value: "-1"), URLQueryItem(name: "limit", value: "40")]
        if let text { query.append(URLQueryItem(name: "search", value: text)) }
        components.queryItems = query
        guard let url = components.url,
              let (data, status) = await fetch(url), status == 200,
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return .failure("Couldn't reach Hugging Face. Check your connection, then refresh.")
        }
        // Only models you chat with: not speech, image or detection models.
        let chat: Set<String> = ["text-generation", "image-text-to-text"]
        let models = list.compactMap { item -> Model? in
            guard let repo = item["id"] as? String else { return nil }
            if let tag = item["pipeline_tag"] as? String, !chat.contains(tag) { return nil }
            let gated = (item["gated"] as? Bool) ?? ((item["gated"] as? String).map { $0 != "false" } ?? false)
            return Model(repo: repo, downloads: item["downloads"] as? Int ?? 0, likes: item["likes"] as? Int ?? 0,
                         gated: gated, quantization: nil, bytes: nil)
        }
        return .success(Array(models.prefix(15)))
    }

    /// Preferred quantizations, best balance first; files split into parts are skipped.
    nonisolated private static let preferred = ["Q4_K_M", "UD-Q4_K_XL", "Q4_K_S", "IQ4_XS", "Q4_0", "Q5_K_M", "Q8_0"]

    nonisolated private static func pickFile(_ repo: String, _ fetch: Fetch) async -> (String, String?, Int64?) {
        guard let url = URL(string: "https://huggingface.co/api/models/\(repo)?blobs=true"),
              let (data, _) = await fetch(url),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (repo, nil, nil) }
        let files = (info["siblings"] as? [[String: Any]] ?? []).compactMap { file -> (String, Int64)? in
            guard let name = file["rfilename"] as? String, name.hasSuffix(".gguf"), !name.contains("-of-"),
                  !name.lowercased().contains("mmproj") else { return nil }
            return (name, (file["size"] as? NSNumber)?.int64Value ?? 0)
        }
        for quantization in preferred {
            if let file = files.first(where: { $0.0.uppercased().hasSuffix("-\(quantization).GGUF") || $0.0.uppercased().hasSuffix(".\(quantization).GGUF") }) {
                return (repo, quantization, file.1)
            }
        }
        return (repo, nil, nil)
    }
}

/// The Hugging Face part of the Local Models window.
struct HuggingFaceSection: View {
    /// Ollama's model names, to show what's already downloaded.
    let installed: Set<String>
    @ObservedObject private var catalog = HuggingFaceCatalog.shared
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TellurionSectionLabel("Hugging Face") {
                Button { catalog.load(text: text, refresh: true) } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10))
                }
                .buttonStyle(.plain).foregroundColor(Tellurion.dim).help("Search again")
            }
            Text("Any public GGUF model on Hugging Face, downloaded through Ollama. No account needed.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim)
            HStack(spacing: 8) {
                Picker("Show", selection: $catalog.filter) {
                    ForEach(HuggingFaceCatalog.Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                TextField("Search Hugging Face", text: $text, onCommit: { catalog.load(text: text) })
                    .textFieldStyle(.roundedBorder).font(Tellurion.font(.label))
            }
            if catalog.loading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Searching…").font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim) }
                    .padding(.vertical, 6)
            } else if let error = catalog.error {
                Text(error).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
            } else {
                VStack(spacing: 2) {
                    ForEach(catalog.models) { HuggingFaceRow(model: $0, installed: isInstalled($0)) }
                }
            }
        }
        .onAppear { catalog.load(text: text) }
        .onChange(of: catalog.filter) { _ in
            text = ""
            catalog.load()
        }
    }

    private func isInstalled(_ model: HuggingFaceCatalog.Model) -> Bool {
        let prefix = "hf.co/\(model.repo)".lowercased()
        return installed.contains { $0.lowercased().hasPrefix(prefix) }
    }
}

private struct HuggingFaceRow: View {
    let model: HuggingFaceCatalog.Model
    let installed: Bool
    @ObservedObject private var models = LocalModelsModel.shared
    @State private var hovering = false

    private var fits: Bool {
        guard let bytes = model.bytes else { return true }
        return Double(bytes) * 1.2 + 6_000_000_000 <= Double(LocalModelsModel.memory)
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.repo).font(Tellurion.mono(.label)).foregroundColor(fits ? Tellurion.text : Tellurion.dim)
                    .lineLimit(1).truncationMode(.middle)
                Text(detail).font(Tellurion.font(.caption)).foregroundColor(Tellurion.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(model.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? (model.checked ? "" : "…"))
                    .font(Tellurion.font(.caption, weight: .medium)).foregroundColor(fits ? Tellurion.muted : Tellurion.warn)
                Text("\(Self.short(model.downloads)) downloads").font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
            }
            .frame(width: 96, alignment: .trailing)
            action.frame(width: 96)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.control, style: .continuous).fill(hovering ? Tellurion.raised : .clear))
        .onHover { hovering = $0 }
    }

    private var detail: String {
        if model.gated { return "Needs a Hugging Face account and its license accepted" }
        if let quantization = model.quantization { return "\(quantization) · \(model.likes) likes" }
        return model.checked ? "No file Ollama can run: see its page" : "\(model.likes) likes"
    }

    @ViewBuilder
    private var action: some View {
        if installed {
            Text("Downloaded").font(Tellurion.font(.caption)).foregroundColor(Tellurion.live)
        } else if !model.checked && !model.gated {
            ProgressView().controlSize(.small)
        } else if model.gated || model.ollamaName == nil {
            Button("Open page") { if let page = model.page { NSWorkspace.shared.open(page) } }
                .buttonStyle(TellurionButtonStyle())
        } else if let name = model.ollamaName, let progress = models.downloads[name] {
            VStack(spacing: 2) {
                ProgressView(value: progress ?? 0).progressViewStyle(.linear).tint(Tellurion.gold)
                Text(progress.map { "\(Int($0 * 100))%" } ?? "Starting…").font(Tellurion.font(.micro)).foregroundColor(Tellurion.dim)
            }
        } else if let name = model.ollamaName {
            Button("Download") { models.download(name) }
                .buttonStyle(TellurionButtonStyle())
                .help(fits ? "Download \(name) through Ollama" : "Probably too big for this Mac's memory")
        }
    }

    private static func short(_ count: Int) -> String {
        switch count {
        case 1_000_000...: return String(format: "%.1fM", Double(count) / 1_000_000)
        case 1_000...: return "\(count / 1_000)K"
        default: return "\(count)"
        }
    }
}
#endif
