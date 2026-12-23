#if os(macOS)
import Foundation

/// What the lead agent means to do, step by step, before it does any of it. With "Show me
/// the plan first" on, its first turn only plans; you change the steps, take some out, add
/// your own or put them in another order, and what you approve goes with every turn after.
///
/// A plan is words for the lead agent and for you, and nothing else: no step is ever run,
/// used as a path or typed anywhere by Tellurion. Whoever wrote it (the lead agent, you, or
/// a run's file that any program running as you can write), it's cut to size here.
enum OrchestratorPlan {
    struct Step: Codable, Equatable, Identifiable {
        var id = UUID()
        /// Who does it: a wired agent's name, a role, or an agent to start ("codex").
        var who: String
        var task: String

        private enum CodingKeys: String, CodingKey { case who, task }

        init(who: String = "", task: String = "") {
            self.who = who
            self.task = task
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            who = try container.decodeIfPresent(String.self, forKey: .who) ?? ""
            task = try container.decodeIfPresent(String.self, forKey: .task) ?? ""
        }
    }

    /// A plan as a run's file keeps it: as the lead agent proposed it, or as you approved it.
    struct Record: Codable, Equatable {
        var steps: [Step]
        var approved: Bool
    }

    static let mostSteps = 24
    static let longestWho = 80
    static let longestTask = 2000

    /// The steps worth keeping, cut to size: a step says what to do, and there are only so many.
    static func checked(_ steps: [Step]) -> [Step] {
        steps.compactMap { step -> Step? in
            let task = step.task.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !task.isEmpty else { return nil }
            var kept = step
            kept.who = OrchestratorTeams.clip(oneLine(step.who), longestWho)
            kept.task = OrchestratorTeams.clip(task, longestTask)
            return kept
        }
        .prefix(mostSteps).map { $0 }
    }

    private static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether two plans say the same, step for step.
    static func same(_ a: [Step], _ b: [Step]) -> Bool {
        a.map(\.who) == b.map(\.who) && a.map(\.task) == b.map(\.task)
    }

    /// The steps as the lead agent reads them, numbered.
    static func text(_ steps: [Step]) -> String {
        steps.enumerated().map { index, step in
            "\(index + 1). " + (step.who.isEmpty ? "" : "\(step.who): ") + step.task.replacingOccurrences(of: "\n", with: " ")
        }
        .joined(separator: "\n")
    }

    /// The plan in a reply. `name` gives a handle's agent ("A1" is "Ada"), so the plan reads
    /// by name and still makes sense when the handles have moved. A lead agent that acted
    /// instead of planning has what it asked for turned into the plan: nothing is done
    /// before you've seen it either way.
    static func steps(from reply: OrchestratorReply, name: (String) -> String?) -> [Step] {
        func who(_ agent: String?) -> String {
            let asked = oneLine(agent ?? "")
            return name(asked) ?? asked
        }
        let planned = (reply.plan ?? []).map { Step(who: who($0.agent), task: $0.task ?? "") }
        if !checked(planned).isEmpty { return checked(planned) }
        let acted = reply.actions.compactMap { action -> Step? in
            switch action.type {
            case "send": return Step(who: who(action.agent), task: action.text ?? "")
            case "broadcast": return Step(who: "Everyone", task: action.text ?? "")
            case "spawn":
                let agent = oneLine(action.agent ?? "") .isEmpty ? "agent" : oneLine(action.agent ?? "")
                let role = action.role.map(oneLine).flatMap { $0.isEmpty ? nil : $0 }
                return Step(who: "A new \(agent)" + (role.map { " as \($0)" } ?? ""), task: action.task ?? "Stand by for work")
            default: return nil
            }
        }
        return checked(acted)
    }

    /// What the planning turn is asked for.
    static let ask = """
        The user wants to see your plan before anything is done. This turn, don't act: reply with an empty \
        "actions" list, "done": false, and a "plan": the steps in order, each {"agent": who does it (a wired \
        agent's handle, or an agent to start, such as claude or codex), "task": what they do}. Keep it to the \
        steps that matter, \(mostSteps) at most. The user may change it; your next message carries the plan \
        they approved.
        """

    /// What every turn after the approval carries.
    static func reminder(_ steps: [Step]) -> String {
        "The plan the user approved (they may have changed yours). Follow it, in this order where the order matters, "
            + "and say so if a step can't be done:\n" + text(steps)
    }

    /// "3 steps", "1 step".
    static func count(_ steps: [Step]) -> String { "\(steps.count) step\(steps.count == 1 ? "" : "s")" }
}

/// One step of a plan as the lead agent writes it.
struct OrchestratorPlanItem: Codable, Equatable {
    var agent: String?
    var task: String?
}
#endif
