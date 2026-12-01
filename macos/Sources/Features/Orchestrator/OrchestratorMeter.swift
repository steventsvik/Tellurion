#if os(macOS)
import Foundation

/// What an orchestrator's wired agents use while it works: each agent's own session is read
/// at every turn, and what it used since the last reading belongs to the turn that handed
/// it the work.
///
/// Only what's used from the run's start on is counted. A session that was already going
/// when the run began is measured from where it stood then; one started during the run
/// (an agent the orchestrator started, or a new conversation in a wired pane) counts whole.
/// The reading is the budgets' (`SessionMeter`), which takes numbers out of a transcript and
/// nothing else, off the main thread.
final class OrchestratorMeter {
    /// A wired agent's session.
    struct Source: Equatable {
        /// The agent's name on its tab.
        let name: String
        let transcript: String
        let format: TranscriptMeter.Format
        var prices = BudgetPrices()
    }

    /// What one agent used since the last reading.
    struct Used: Equatable {
        let name: String
        let tokens: Int
        /// Nil when part of it is a model with no known price.
        let dollars: Double?
    }

    /// The most sessions followed for one run: every agent it may have wired, a few times over.
    static let mostSessions = 96

    /// When the run began (or was picked up again): sessions older than this start from
    /// where they stand at their first reading.
    let since: Date
    private let queue = DispatchQueue(label: "com.steventsvik.ghostty-extreme.orchestrator-meter", qos: .utility)
    /// Only on `queue`.
    private var meters: [String: SessionMeter] = [:]
    /// What each session had used at its last reading. Only on `queue`.
    private var counted: [String: BudgetUsage] = [:]

    init(since: Date = Date()) {
        self.since = since
    }

    /// Reads each session and hands back, on the main thread, what each agent used since the
    /// last call. Agents that used nothing are left out.
    func measure(_ sources: [Source], done: @escaping ([Used]) -> Void) {
        guard !sources.isEmpty else { return done([]) }
        queue.async { [self] in
            let used = sources.compactMap(read)
            forgetOthers(than: sources)
            DispatchQueue.main.async { done(used) }
        }
    }

    /// On `queue`.
    private func read(_ source: Source) -> Used? {
        let known = meters[source.transcript]
        var meter = known ?? SessionMeter(transcript: URL(fileURLWithPath: source.transcript), format: source.format)
        let started = meter.start()
        meter.read()
        meters[source.transcript] = meter
        let now = meter.usage(source.prices)
        // First seen, and it was going before the run: its past isn't the run's.
        guard known != nil || (started.map { $0 >= since } ?? false) else {
            counted[source.transcript] = now
            return nil
        }
        let before = counted[source.transcript] ?? BudgetUsage()
        counted[source.transcript] = now
        return Self.used(source.name, from: before, to: now)
    }

    /// What was added between two readings of one session; nil when nothing was.
    static func used(_ name: String, from before: BudgetUsage, to now: BudgetUsage) -> Used? {
        let tokens = now.tokens - before.tokens
        // A transcript that was replaced reads lower than before: nothing to add.
        guard tokens > 0 else { return nil }
        return Used(name: name, tokens: tokens, dollars: now.unpriced.isEmpty ? max(now.dollars - before.dollars, 0) : nil)
    }

    /// On `queue`. Sessions no longer wired are dropped once there are too many to keep.
    private func forgetOthers(than sources: [Source]) {
        guard meters.count > Self.mostSessions else { return }
        let wired = Set(sources.map(\.transcript))
        meters = meters.filter { wired.contains($0.key) }
        counted = counted.filter { wired.contains($0.key) }
    }
}

extension OrchestratorHost {
    /// The sessions of the wired agents whose spend can be read: Claude Code and Codex, once
    /// they've said where their transcript is.
    func meterSources(_ id: UUID) -> [OrchestratorMeter.Source] {
        orchestratorAgents(id).compactMap { agent in
            guard let info = agentInfo(agent.pane), let format = AgentBudgets.format(info.kind),
                  let transcript = info.transcriptPath else { return nil }
            return OrchestratorMeter.Source(name: paneLabel(agent.pane), transcript: transcript, format: format,
                                            prices: AgentBudgets.prices(for: info))
        }
    }
}
#endif
