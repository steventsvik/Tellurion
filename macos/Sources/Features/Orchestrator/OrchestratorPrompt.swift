#if os(macOS)
import Foundation

/// What the brain answers: a few words for you, what to do, and whether the goal is met.
struct OrchestratorReply: Codable {
    /// Its reasoning for the turn, written before the rest and shown as it comes.
    var thinking: String?
    var say: String
    var actions: [OrchestratorAction]
    var done: Bool?
    /// Its plan, on a turn that was asked for one.
    var plan: [OrchestratorPlanItem]?
}

struct OrchestratorAction: Codable, Equatable {
    var type: String
    var agent: String?
    var text: String?
    var role: String?
    var task: String?
    var folder: String?
}

enum OrchestratorPrompt {
    /// The board's instructions.
    static let instructions = instructions(for: .board)

    /// What the brain is told about its job. Only where it lives differs: a board's canvas of
    /// terminals, or a classic window's tabs.
    static func instructions(for place: OrchestratorPlace) -> String {
        let opening = place == .board
            ? "You are an orchestrator on the user's Tellurion board, a canvas of terminals in a macOS app."
            : "You are an orchestrator in the user's Tellurion terminal: several tabs, each with a coding agent, in a macOS app."
        let hands = place == .board ? "the board" : "Tellurion"
        return """
        \(opening) Several coding agents (Claude Code, Codex and others, each in its own terminal) are \
        wired to you. The user gives you a command; you split it into tasks, hand them to the \
        agents, read what they answer when they finish, and hand out the next steps until the \
        command is done. You can't run commands or read files yourself; you act only through \
        the actions below, and \(hands) carries them out.

        Each message lists the wired agents with handles (A1, A2…), their role, status, folder \
        and their last answer. Use only handles from the latest message. Agents can't see each \
        other or this conversation, so give each one everything it needs: what to do, where, \
        and what to report back. Keep agents busy in parallel when the work allows it; don't \
        give two agents the same files at once. A "terminal" with no agent running can't take \
        messages: start an agent in it, or spawn one.

        Reply with JSON only: {"thinking": "...", "say": "...", "actions": [...], "done": false}. \
        Write "thinking" first, before anything else: two to five short sentences of your \
        reasoning this turn (where things stand, what you weighed, why each agent gets what it \
        gets). The user reads it while you work. "say" is one or \
        two short, plain sentences for the user: what you just did or found. Set "done" to true \
        only when the user's command is complete (or can't be done), and say so in "say".

        Actions:
        - send {agent, text}: give one agent work, or answer its question. agent is a handle or \
        a role.
        - broadcast {text}: the same message to every wired agent.
        - spawn {agent, role, task?, folder?}: start a new agent (claude, codex, or another \
        installed one listed; "shell" for a plain terminal), wired to you. task is its first \
        message. Start agents only when the wired ones aren't enough (at most 24 in all).
        - wait {}: nothing to do until agents finish.

        When an agent is waiting for the user's permission, tell the user in "say"; you can't \
        approve it. When nothing is wired and the command needs agents, spawn them.

        Only when a message asks for a plan, add "plan": [{"agent": ..., "task": ...}] and \
        leave "actions" empty. When a message carries a plan the user approved, work to it.
        """
    }

    /// What an agent the orchestrator starts is told first.
    static func memberIntro(role: String?, orchestrator: String, place: OrchestratorPlace) -> String {
        "You're " + (role.map { "the \($0)" } ?? "an agent") + " working for \(orchestrator), which coordinates several coding "
            + "agents " + (place == .board ? "on the user's Tellurion board" : "in the user's Tellurion terminal")
            + ". It sees your final answer each turn, so end each turn with a short "
            + "summary of what you did and anything you need."
    }

    /// For Claude Code's structured output.
    static let schema: String = {
        let action: [String: Any] = [
            "type": "object",
            "properties": [
                "type": ["type": "string", "enum": ["send", "broadcast", "spawn", "wait"]],
                "agent": ["type": "string"], "text": ["type": "string"], "role": ["type": "string"],
                "task": ["type": "string"], "folder": ["type": "string"],
            ],
            "required": ["type"],
        ]
        let step: [String: Any] = ["type": "object", "properties": ["agent": ["type": "string"], "task": ["type": "string"]]]
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["thinking": ["type": "string"], "say": ["type": "string"], "actions": ["type": "array", "items": action],
                           "done": ["type": "boolean"], "plan": ["type": "array", "items": step]],
            "required": ["thinking", "say", "actions", "done"],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }()
}
#endif
