#if os(macOS)
import AppKit
import SwiftUI

/// One experiment as it's kept: the talk with the advisor, the plan, and what came of it.
struct ExperimentRecord: Codable, Equatable, Identifiable {
    var id = UUID()
    var folder: String
    var messages: [AgentChatMessage] = []
    /// The advisor's own name for the conversation, to go on with it.
    var session: String?
    var plan: ExperimentPlan?
    var run: ExperimentRun?
    var advisorDollars = 0.0
    var created = Date()
    /// The copy a measurement is being made in, until there's a run to hold it. One that's
    /// still here when the app opens was left behind when it closed.
    var unfinished: Copy?
    /// Copies the experiment is done with that couldn't be taken away yet.
    var leftovers: [Copy]?

    struct Copy: Codable, Equatable {
        var worktree: String
        var branch: String
        var root: String

        /// Takes it away. Whether it's gone.
        func remove() -> Bool { ExperimentRunner.remove(worktree: worktree, branch: branch, root: root) }
    }

    /// Is done with the copy a measurement was being made in, and the run's.
    mutating func leaveCopies() {
        let copies = [unfinished, run.map { Copy(worktree: $0.worktree, branch: $0.branch, root: $0.root) }].compactMap { $0 }
        if !copies.isEmpty { leftovers = (leftovers ?? []) + copies }
        unfinished = nil
        run = nil
    }

    /// Forgets the copies that are gone.
    mutating func forget(_ gone: [Copy]) {
        leftovers?.removeAll { gone.contains($0) }
        if leftovers?.isEmpty == true { leftovers = nil }
    }

    var title: String { plan?.goal ?? messages.first { $0.role == .you }?.text ?? "New experiment" }

    /// As it's safe to pick up again: nothing is running when the app has just opened.
    var restored: ExperimentRecord {
        var record = self
        if record.run?.state == .running {
            record.run?.state = .stopped
            record.run?.note = "Tellurion was closed."
            record.run?.cutOff = true
        }
        return record
    }
}

/// The Experiment Lab: a talk that ends in a plan, then attempts at one number. One experiment
/// runs at a time, and nothing here does any work while none does.
final class ExperimentLab: ObservableObject {
    static let shared = ExperimentLab()

    @Published private(set) var record: ExperimentRecord?
    @Published private(set) var earlier: [ExperimentRecord] = []
    /// The advisor's reply as it comes in.
    @Published private(set) var turn: AgentChatTurn?
    @Published private(set) var preparing = false
    @Published private(set) var problem: String?
    @Published var draft = ""
    @AppStorage("ExperimentLab.model") var model = ""

    private var advisor: Process?
    /// The turn that's being waited for; what an earlier one still says isn't its answer.
    private var asked: UUID?
    private var runner: ExperimentRunner?
    private var loaded = false
    private static let log = StoredFile.logger("Experiments")
    private static var store: URL { AgentTools.root.appendingPathComponent("experiments", isDirectory: true) }

    var isTalking: Bool { turn != nil }
    var isRunning: Bool { record?.run?.state == .running }
    var isBusy: Bool { isTalking || preparing || isRunning }

    /// Reads what's kept, the first time the Lab is looked at.
    func open(folder: String?) {
        guard !loaded else { return }
        loaded = true
        let store = Self.store
        DispatchQueue.global(qos: .userInitiated).async {
            let files = (try? FileManager.default.contentsOfDirectory(at: store, includingPropertiesForKeys: nil)) ?? []
            let records = files.filter { $0.pathExtension == "json" }
                .compactMap { try? JSONDecoder().decode(ExperimentRecord.self, from: Data(contentsOf: $0)).restored }
                .map(Self.withoutLeftover)
                .sorted { $0.created > $1.created }
            DispatchQueue.main.async {
                // One may have been started while these were read.
                self.earlier += records.filter { old in !self.earlier.contains { $0.id == old.id } }
                if self.record == nil { self.record = records.first { $0.run?.state != .finished } }
            }
        }
    }

    /// Takes away the copy of a measurement the app was closed in the middle of, and any that
    /// couldn't be taken away before. One that's still there stays in the record.
    private static func withoutLeftover(_ record: ExperimentRecord) -> ExperimentRecord {
        let copies = (record.leftovers ?? []) + [record.unfinished].compactMap { $0 }
        guard !copies.isEmpty else { return record }
        var changed = record
        changed.unfinished = nil
        changed.leftovers = copies
        changed.forget(cleaning.sync { copies.filter { $0.remove() } })
        if changed != record { save(changed) }
        return changed
    }

    /// Copies are taken away one after another: two tries at the same one would each find the
    /// other's half done.
    private static let cleaning = DispatchQueue(label: "com.steventsvik.ghostty-extreme.experiment-copies", qos: .utility)

    // MARK: Which experiment

    func new() {
        guard !isBusy else { return }
        record = nil
        problem = nil
        draft = ""
    }

    func show(_ id: UUID) {
        guard !isBusy, let found = earlier.first(where: { $0.id == id }) else { return }
        record = found
        problem = nil
    }

    /// Forgets the experiment and takes away its copy of the project and its branch.
    func delete() {
        guard !isBusy, let record else { return }
        earlier.removeAll { $0.id == record.id }
        new()
        var left = record
        left.leaveCopies()
        // One the app didn't make isn't touched, and doesn't keep the experiment either.
        let copies = (left.leftovers ?? []).filter {
            ExperimentRunner.isOurs(worktree: $0.worktree, branch: $0.branch, root: $0.root, directory: AgentWorktrees.directory)
        }
        Self.cleaning.async {
            // Its file goes last: until then it's what says that there is a copy.
            guard let kept = copies.first(where: { !$0.remove() }) else {
                StoredFile.remove(Self.store.appendingPathComponent("\(record.id.uuidString).json"), what: "an experiment", log: Self.log)
                return
            }
            DispatchQueue.main.async {
                self.earlier.append(record)
                self.earlier.sort { $0.created > $1.created }
                self.problem = "The experiment's copy of the project couldn't be removed, so the experiment is kept. "
                    + "Delete the copy in the Finder, then delete the experiment again: \(kept.worktree)"
            }
        }
    }

    /// Takes away what the open experiment is done with.
    private func cleanUp() {
        guard let id = record?.id, let copies = record?.leftovers else { return }
        Self.cleaning.async {
            let gone = copies.filter { $0.remove() }
            // When another experiment is open by now, the next launch finds that these are gone.
            DispatchQueue.main.async { if self.record?.id == id { self.change { $0.forget(gone) } } }
        }
    }

    private func change(_ edit: (inout ExperimentRecord) -> Void) {
        guard var changed = record else { return }
        edit(&changed)
        record = changed
        if let index = earlier.firstIndex(where: { $0.id == changed.id }) { earlier[index] = changed } else { earlier.insert(changed, at: 0) }
        Self.save(changed)
    }

    private static func save(_ record: ExperimentRecord) {
        do {
            try StoredFile.writePrivately(StoredFile.encoder.encode(record), to: store.appendingPathComponent("\(record.id.uuidString).json"))
        } catch {
            log.error("Couldn't save an experiment: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Talking

    func send(_ text: String, folder: String?) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy else { return }
        if record == nil {
            guard let folder, !folder.isEmpty else {
                problem = "Open a terminal in your project first: the advisor looks at the folder you're in."
                return
            }
            record = ExperimentRecord(folder: folder)
        }
        guard let record else { return }
        problem = nil
        draft = ""
        change { $0.messages.append(AgentChatMessage(role: .you, text: text)) }
        turn = AgentChatTurn()
        let id = UUID()
        asked = id
        let arguments = AgentChatEngine.claude.arguments(session: record.session, profile: nil, access: .looks,
                                                         intro: ExperimentAdvisor.intro, model: model.isEmpty ? nil : model)
            + ExperimentAdvisor.lean + ExperimentAdvisor.looks
        let begun = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = AgentChat.run(.claude, arguments: arguments, input: Data(text.utf8), folder: record.folder, started: { process in
                DispatchQueue.main.async { if self.asked == id { self.advisor = process } else { process.terminate() } }
            }, progress: { turn in
                DispatchQueue.main.async { if self.asked == id { self.turn = turn } }
            })
            DispatchQueue.main.async { self.answered(id, result.turn, error: result.error, seconds: Date().timeIntervalSince(begun)) }
        }
    }

    private func answered(_ id: UUID, _ done: AgentChatTurn, error: String?, seconds: Double) {
        guard asked == id else { return }
        advisor = nil
        asked = nil
        turn = nil
        let (text, found) = ExperimentPlan.find(in: done.text, whole: true)
        var message = AgentChatMessage(role: .agent, text: text)
        message.work = done.work
        message.seconds = seconds
        message.problem = error ?? done.failure
        var plan: ExperimentPlan?
        switch found {
        case .success(let proposed):
            // A new plan takes the place of one that hasn't been started, and of no other.
            if let run = record?.run, run.state != .ready {
                message.problem = "This experiment has already been run, so it keeps its plan. Start a new experiment for another one."
            } else {
                plan = proposed
            }
        case .failure(let failure): message.problem = "\(failure.message) Ask the advisor to write it again."
        case nil: break
        }
        change {
            $0.session = done.session ?? $0.session
            $0.advisorDollars += done.dollars ?? 0
            $0.messages.append(message)
            if let plan {
                $0.leaveCopies()
                $0.plan = plan
            }
        }
        if plan != nil { cleanUp() }
    }

    // MARK: Running

    /// Runs the plan's commands on the project as it is. The user has seen them in the card
    /// this is pressed on.
    func measure() {
        guard !isBusy, let record, let plan = record.plan, record.run == nil else { return }
        problem = nil
        preparing = true
        let runner = ExperimentRunner()
        self.runner = runner
        DispatchQueue.global(qos: .userInitiated).async {
            let result = runner.prepare(plan, folder: record.folder, made: { copy in
                // Before anything runs in it, so that closing the app now doesn't lose track of it.
                DispatchQueue.main.async {
                    if self.preparing { self.change { $0.unfinished = .init(worktree: copy.path, branch: copy.branch, root: copy.root) } }
                }
            })
            DispatchQueue.main.async {
                self.preparing = false
                self.runner = nil
                switch result {
                case .success(let run): self.change {
                    $0.run = run
                    $0.unfinished = nil
                }
                case .failure(let failure):
                    // The runner took its copy away; if it couldn't, that's tried again.
                    self.change { $0.leaveCopies() }
                    self.cleanUp()
                    self.problem = failure.message
                }
            }
        }
    }

    func setLimits(_ edit: (inout ExperimentPlan) -> Void) {
        guard !isRunning else { return }
        change {
            if var plan = $0.run?.plan {
                edit(&plan)
                $0.run?.plan = plan
                $0.plan = plan
            }
        }
    }

    /// Starts the attempts, or goes on with ones that were stopped.
    func start() {
        guard !isBusy, let run = record?.run, let id = record?.id else { return }
        guard run.isSound() else {
            problem = "This experiment's file doesn't name a copy that Tellurion made, so nothing is run."
            return
        }
        problem = nil
        change {
            $0.run?.state = .running
            $0.run?.confirmed = nil
        }
        let runner = ExperimentRunner()
        self.runner = runner
        let agent = ExperimentAdvisor.attempt(model: model.isEmpty ? nil : model)
        DispatchQueue.global(qos: .utility).async {
            let show: (ExperimentRun) -> Void = { run in
                DispatchQueue.main.async { if self.record?.id == id { self.change { $0.run = run } } }
            }
            _ = runner.run(run, agent: agent, update: show)
            DispatchQueue.main.async { if self.runner === runner { self.runner = nil } }
        }
    }

    func stop() {
        advisor?.terminate()
        advisor = nil
        runner?.stop()
        asked = nil
        if turn != nil {
            turn = nil
            change { $0.messages.append(AgentChatMessage(role: .agent, text: "", problem: "Stopped.")) }
        }
    }

    /// The app is closing, or the Lab was turned off.
    func quitting() {
        runner?.quit()
        stop()
    }

    /// A tab in the experiment's copy, on the branch that holds what was kept.
    func openCopy() {
        guard let run = record?.run, FileManager.default.fileExists(atPath: run.folder),
              let ghostty = (NSApp.delegate as? AppDelegate)?.ghostty else {
            problem = "The experiment's copy is gone."
            return
        }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = run.folder
        SidebarPages.shared.close()
        TerminalWindows.newTerminal(ghostty, from: TerminalWindows.front, config: config)
    }
}
#endif
