#if os(macOS)
import AppKit
import Combine

/// Lean 4 proofs: what the proof tools have recorded, and whether they're set up.
///
/// The tools are a local MCP server (`agent-hooks/proofs-mcp.py`) that any agent can be given.
/// It keeps a ledger of proof projects, their lemmas and verification runs under
/// `~/.ghostty-extreme/proofs`; this reads it through the same script (`ledger`, `doctor`),
/// so the app never depends on the ledger's tables. Nothing here leaves the Mac.
enum Proofs {
    static let windowID = "proofs"

    /// The agents that can be given the tools, by the name their CLI goes by.
    static let agents: [(id: String, name: String)] = [("claude", "Claude Code"), ("codex", "Codex"), ("hermes", "Hermes")]

    static var folder: URL { AgentTools.root.appendingPathComponent("proofs", isDirectory: true) }

    /// The installed script, or the one inside the app before the hooks are installed.
    static var script: URL? {
        let installed = HookInstaller.hooksFolder.appendingPathComponent("proofs-mcp.py")
        if FileManager.default.fileExists(atPath: installed.path) { return installed }
        return HookInstaller.bundled?.appendingPathComponent("proofs-mcp.py")
    }

    struct Setup: Decodable, Equatable {
        var engine = false
        var mathlib = false
        var tools: [String: Bool] = [:]
        var connected: [String: Bool] = [:]
        var problem: String?

        /// Lean itself: elan's `lake` and `lean`.
        var lean: Bool { tools["lake"] == true && tools["lean"] == true }
        var ready: Bool { engine && lean && mathlib }
        /// Ready, and some agent can use it: from here on the page is about the proofs.
        var started: Bool { ready && connected.values.contains(true) }
    }

    struct Ledger: Decodable, Equatable {
        var projects: [Project] = []
    }

    struct Project: Decodable, Equatable, Identifiable {
        let id: String
        let title: String
        let status: String
        let workspace: String
        let theorems: [String]
        let lemmas: [Lemma]
        let verification: Verification?
        /// Tellurion's own check of the finished proof, if it ran.
        let gate: Gate?

        /// The lemmas top down, each with how deep it sits under a root. One that several
        /// lemmas depend on is listed under the first.
        var tree: [(lemma: Lemma, depth: Int)] {
            let byID = Dictionary(lemmas.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let children = Set(lemmas.flatMap(\.children))
            var seen = Set<String>()
            var rows: [(lemma: Lemma, depth: Int)] = []
            func walk(_ lemma: Lemma, _ depth: Int) {
                guard seen.insert(lemma.id).inserted else { return }
                rows.append((lemma, depth))
                for child in lemma.children { if let next = byID[child] { walk(next, depth + 1) } }
            }
            for lemma in lemmas where lemma.root || !children.contains(lemma.id) { walk(lemma, 0) }
            for lemma in lemmas { walk(lemma, 0) }
            return rows
        }

        var closed: Int { lemmas.filter { $0.status == "proved" || $0.status == "verified" }.count }
    }

    struct Lemma: Decodable, Equatable, Identifiable {
        let id: String
        let name: String
        let status: String
        let root: Bool
        let module: String
        let statement: String
        let axioms: [String]
        let attempts: Int
        let error: String
        let children: [String]
    }

    struct Verification: Decodable, Equatable {
        let mode: String
        let status: String
        let kernels: [String]
    }

    /// Tellurion's own verdict: the solution builds, each target theorem has exactly the locked
    /// statement, and each proof rests on the standard axioms only.
    struct Gate: Decodable, Equatable {
        let ok: Bool
        let problems: [String]
        /// False once the solution or the challenge changed after the check.
        let current: Bool
    }

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Runs the script through the login shell, so `python3`, `git` and `lake` are found even
    /// when the app was opened from the Dock. Blocks: call off the main thread.
    static func run(_ arguments: [String], timeout: TimeInterval, as process: Process = Process()) -> Result<Data, Failure> {
        guard let script else { return .failure(Failure(message: "This build of Tellurion doesn't include the proof tools.")) }
        process.executableURL = URL(fileURLWithPath: CheckRunner.loginShell)
        process.arguments = ["-lc", #"exec python3 "$0" "$@""#, script.path] + arguments
        let output = ProcessRunner.run(process, timeout: timeout)
        if output.ok { return .success(output.stdout) }
        if output.timedOut { return .failure(Failure(message: "It took too long and was stopped.")) }
        let said = (output.launchError ?? output.errorText).trimmingCharacters(in: .whitespacesAndNewlines)
        let last = said.split(separator: "\n").last.map(String.init) ?? "It failed without saying why."
        return .failure(Failure(message: last.hasPrefix("proofs-mcp: ") ? String(last.dropFirst(12)) : last))
    }

    static func decode<T: Decodable>(_ type: T.Type, from arguments: [String], timeout: TimeInterval = 30) -> Result<T, Failure> {
        run(arguments, timeout: timeout).flatMap { data in
            Result { try JSONDecoder().decode(T.self, from: data) }
                .mapError { _ in Failure(message: "The proof tools answered with something unreadable.") }
        }
    }
}

/// What the Proofs page shows. One for the app, so a download goes on while the page is closed
/// and still says so when it's opened again. Used from the main thread; the script runs off it.
final class ProofsModel: ObservableObject {
    static let shared = ProofsModel()

    @Published private(set) var setup: Proofs.Setup?
    @Published private(set) var projects: [Proofs.Project] = []
    @Published private(set) var loaded = false
    /// What's being done now, in words: "Downloading Mathlib…".
    @Published private(set) var working: String?
    @Published private(set) var failure: String?
    /// What's running for `working`, to stop it when Proofs is switched off.
    private var process: Process?
    /// `failure` is about reading the setup, so reading it without trouble takes it away.
    private var couldNotRead = false
    /// Reads of the setup and the ledger that haven't come back.
    private var reading = 0

    private var ledgerStamp: [Date?] = []
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.proofs", qos: .userInitiated)

    func reload() {
        reading += 1
        queue.async { [weak self] in
            let setup = Proofs.decode(Proofs.Setup.self, from: ["doctor"])
            let ledger = Proofs.decode(Proofs.Ledger.self, from: ["ledger"])
            let stamp = Self.stamp()
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading -= 1
                if case .success(let value) = setup {
                    if value != self.setup { self.setup = value }
                    if self.couldNotRead { (self.failure, self.couldNotRead) = (nil, false) }
                }
                if case .success(let value) = ledger, value.projects != self.projects { self.projects = value.projects }
                if case .failure(let error) = setup, self.failure == nil || self.couldNotRead {
                    (self.failure, self.couldNotRead) = (error.message, true)
                }
                self.ledgerStamp = stamp
                self.loaded = true
            }
        }
    }

    /// Reloads when the ledger's files changed since they were last read. Cheap enough to
    /// call every few seconds while the window shows: two `stat`s, no program started. One that
    /// takes longer than that is waited for: an agent at work changes the ledger all the time.
    func reloadIfChanged() {
        if working == nil, reading == 0, Self.stamp() != ledgerStamp { reload() }
    }

    private static func stamp() -> [Date?] {
        ["data.db", "data.db-wal"].map { name in
            let path = Proofs.folder.appendingPathComponent(name).path
            return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        }
    }

    /// Fetches the engine and builds the shared Mathlib workspace: a download of several
    /// gigabytes the first time, so it gets hours rather than seconds.
    func setUp() {
        perform("Downloading Lean and Mathlib. This takes a while the first time…", ["mathlib"], timeout: 3 * 3600)
    }

    func setConnected(_ agent: String, _ connected: Bool) {
        perform(connected ? "Connecting…" : "Disconnecting…", [connected ? "connect" : "disconnect", agent], timeout: 150)
    }

    /// Tellurion's own check of a project. Builds it, so it can take minutes.
    func verify(_ project: String) {
        perform("Verifying \(project)…", ["gate", project], timeout: 2 * 3600)
    }

    /// Switched off: stops what it's doing and takes the tools back from every agent that has
    /// them. The proofs, and what was downloaded, stay.
    func turnedOff() {
        quitting()
        // One that was just being started when that looked.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if !TellurionSettings.isOn(.proofs) { self.quitting() } }
        queue.async {
            guard case .success(let setup) = Proofs.decode(Proofs.Setup.self, from: ["doctor"]) else { return }
            for (agent, connected) in setup.connected where connected && !TellurionSettings.isOn(.proofs) {
                _ = Proofs.run(["disconnect", agent], timeout: 150)
            }
        }
    }

    /// The app is closing, or Proofs is switched off: a download of hours doesn't go on with
    /// nobody to say so. Setting up again goes on from what is there.
    func quitting() { if let process { Self.end(process) } }

    /// Ends `process` and what it started: the download itself runs in programs of the script's.
    static func end(_ process: Process) {
        guard process.isRunning else { return }
        for pid in LocalhostSessions.descendants(of: process.processIdentifier, in: LocalhostSessions.processTable()) {
            kill(pid, SIGTERM)
        }
        process.terminate()
    }

    private func perform(_ label: String, _ arguments: [String], timeout: TimeInterval) {
        guard working == nil else { return }
        working = label
        (failure, couldNotRead) = (nil, false)
        let process = Process()
        self.process = process
        queue.async { [weak self] in
            // Switched off before its turn came: it never starts.
            let result = TellurionSettings.isOn(.proofs) ? Proofs.run(arguments, timeout: timeout, as: process)
                : .failure(Proofs.Failure(message: "Proofs was switched off."))
            DispatchQueue.main.async {
                guard let self else { return }
                self.working = nil
                self.process = nil
                // Switched off meanwhile: it was stopped on purpose.
                if case .failure(let error) = result, TellurionSettings.isOn(.proofs) { self.failure = error.message }
                self.reload()
            }
        }
    }
}
#endif
