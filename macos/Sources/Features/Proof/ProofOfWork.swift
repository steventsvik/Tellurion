#if os(macOS)
import AppKit
import Combine

/// What there is to show for an agent's finished work, on the Review page: what its diff and the
/// project's check say, the project's page before and after, and, if you like, a few lines about
/// it from a model on this Mac. Off until you turn it on, and nothing in it uses a paid model.
///
/// Everything here is used from the main thread. Pictures are kept in memory, for as long as
/// their review is.
final class ProofOfWork: ObservableObject {
    static let shared = ProofOfWork()

    struct Pictures: Equatable {
        /// The page's address, as pictured.
        var address: String
        var before: Data?
        var after: Data?
        /// How much of the picture changed, from 0 to 1.
        var difference: Double?
    }

    enum Writing: Equatable {
        case working
        case written(ProofWriter.Note)
        case failed(String)
    }

    @Published private(set) var pictures: [UUID: Pictures] = [:]
    @Published private(set) var writing: [UUID: Writing] = [:]
    /// Reviews whose picture is being taken.
    @Published private(set) var picturing: Set<UUID> = []

    static let autoWriteKey = "ProofOfWork.autoWrite"
    private static let pagesKey = "ProofOfWork.pages"

    static var isOn: Bool { TellurionSettings.isOn(.proof) && TellurionSettings.isOn(.review) }

    // MARK: Following the review inbox

    /// An agent started working on what will be the review `id`.
    func workStarted(_ id: UUID, root: String) {
        guard Self.isOn, pictures[id] == nil, let url = Self.page(of: root) else { return }
        pictures[id] = Pictures(address: url.absoluteString)
        take(url, for: id) { $0.before = $1 }
    }

    /// The agent stopped, and `item` is what it changed.
    func workFinished(_ item: ReviewItem) {
        guard Self.isOn else { return }
        // About the work as it was.
        writing[item.id] = nil
        takeAfter(item)
        if UserDefaults.standard.bool(forKey: Self.autoWriteKey) { write(item) }
    }

    /// Lets go of what belongs to reviews that are over.
    func keep(only ids: Set<UUID>) {
        if pictures.keys.contains(where: { !ids.contains($0) }) { pictures = pictures.filter { ids.contains($0.key) } }
        if writing.keys.contains(where: { !ids.contains($0) }) { writing = writing.filter { ids.contains($0.key) } }
    }

    func turnedOff() {
        pictures = [:]
        writing = [:]
    }

    // MARK: Facts

    func facts(for item: ReviewItem) -> [ProofFact] {
        ProofFacts.read(item.files, check: check(for: item))
    }

    private func check(for item: ReviewItem) -> ProofFacts.Check {
        guard ProjectChecks.shared.hasCheck(forFolder: item.repoRoot) else { return .none }
        guard let surface = ReviewInbox.shared.surface(for: item), let result = ProjectChecks.shared.result(for: surface) else { return .notRun }
        switch result.state {
        case .running: return .running(result.command)
        case .passed: return .passed(result.command)
        case .failed, .timedOut: return .failed(result.command, summary: result.summary)
        }
    }

    // MARK: Pictures

    /// The page to picture: the project's live dev server, at the path you gave.
    static func page(of root: String) -> URL? {
        let key = ProjectCheckStore.key(root)
        let server = LocalhostSessions.shared.sessions.first { $0.state == .live && ProjectCheckStore.key($0.project.root) == key }
        guard let url = server?.url, ProofCamera.isAllowed(url) else { return nil }
        return address(url, path: path(for: root))
    }

    /// `path` on the server at `url`. A path can't lead to another server.
    static func address(_ url: URL, path: String) -> URL? {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return url }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let given = URLComponents(string: "/" + path.drop { $0 == "/" }) else { return nil }
        parts.path = given.path
        parts.query = given.query
        parts.fragment = given.fragment
        return parts.url
    }

    static func path(for root: String) -> String {
        (UserDefaults.standard.dictionary(forKey: pagesKey) as? [String: String])?[ProjectCheckStore.key(root)] ?? ""
    }

    static func setPath(_ path: String, for root: String) {
        var paths = UserDefaults.standard.dictionary(forKey: pagesKey) as? [String: String] ?? [:]
        paths[ProjectCheckStore.key(root)] = path.isEmpty ? nil : path
        UserDefaults.standard.set(paths, forKey: pagesKey)
    }

    func takeAfter(_ item: ReviewItem) {
        guard Self.isOn, let url = Self.page(of: item.repoRoot) else { return }
        // Another page than the one before: the two can't be compared.
        if pictures[item.id]?.address != url.absoluteString { pictures[item.id] = Pictures(address: url.absoluteString) }
        take(url, for: item.id) { $0.after = $1 }
    }

    private func take(_ url: URL, for id: UUID, _ store: @escaping (inout Pictures, Data) -> Void) {
        picturing.insert(id)
        Task { @MainActor in
            let data = await ProofCamera.picture(of: url)
            picturing.remove(id)
            guard let data, var entry = pictures[id], entry.address == url.absoluteString else { return }
            store(&entry, data)
            if let before = entry.before, let after = entry.after {
                entry.difference = await Task.detached(priority: .utility) { ProofCamera.difference(before, after) }.value
            }
            guard pictures[id]?.address == entry.address else { return }
            pictures[id] = entry
        }
    }

    // MARK: In words

    func write(_ item: ReviewItem) {
        guard Self.isOn, writing[item.id] != .working else { return }
        writing[item.id] = .working
        let facts = facts(for: item)
        Task { @MainActor in
            let result = await ProofWriter.write(item, facts: facts)
            // Gone, or the agent has changed things since.
            guard writing[item.id] == .working else { return }
            guard ReviewInbox.shared.items.first(where: { $0.id == item.id })?.files == item.files else {
                writing[item.id] = nil
                return
            }
            switch result {
            case .success(let note): writing[item.id] = .written(note)
            case .failure(let error): writing[item.id] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Asking the agent

    /// What asking the agent about the flagged facts sends: short, since its model is paid for.
    static func question(_ facts: [ProofFact]) -> String {
        let lines = facts.filter(\.needsLooking).map { fact in
            "- " + [fact.title, fact.detail].compactMap { $0 }.joined(separator: ": ")
        }
        let text = lines.joined(separator: "\n")
        return "Before I accept this work, look at these. Fix what's wrong, and say briefly why for anything you leave:\n" + text
    }

    @MainActor
    func ask(about item: ReviewItem) -> String? {
        if let refusal = ReviewInbox.shared.feedbackRefusal(item) { return refusal }
        guard let surface = ReviewInbox.shared.surface(for: item) else { return nil }
        AgentInbox.shared.deliver(Self.question(facts(for: item)), to: surface, label: "Proof of work", anyAgent: true)
        ReviewInbox.shared.focusAgent(item)
        return nil
    }
}
#endif
