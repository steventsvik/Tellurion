#if os(macOS)
import Foundation

/// An automation a standing agent asked for from its chat (`tellurion automation propose`):
/// what to do and when. It is only a proposal. Nothing is scheduled until the user approves
/// it on the agent's page, where they see the exact prompt, so a scheduled prompt stays one
/// the user accepted. An agent can't approve, switch on or change an automation.
struct AutomationProposal: Identifiable, Equatable {
    var id = UUID()
    let agent: UUID
    let prompt: String
    let trigger: ScheduledTask.Trigger
    var date = Date()

    /// The times an agent may ask for: "daily 09:00", "weekdays 09:00" or "every 6" (hours).
    /// GitHub triggers are set by the user, in the form.
    static func trigger(from when: String) -> ScheduledTask.Trigger? {
        let words = when.split(separator: " ").map(String.init)
        guard words.count == 2 else { return nil }
        var trigger = ScheduledTask.Trigger()
        switch words[0] {
        case "daily", "weekdays":
            guard words[1].range(of: #"^[0-9]{1,2}:[0-9]{2}\z"#, options: .regularExpression) != nil else { return nil }
            let parts = words[1].split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
            trigger.kind = .daily
            trigger.hour = parts[0]
            trigger.minute = parts[1]
            trigger.weekdays = words[0] == "weekdays" ? [2, 3, 4, 5, 6] : []
        case "every":
            guard words[1].count <= 3, let hours = Int(words[1]), ScheduledTask.Trigger.hoursRange.contains(hours) else { return nil }
            trigger.kind = .every
            trigger.hours = hours
        default:
            return nil
        }
        return trigger
    }

    /// Why this can't be proposed as written, or nil.
    static func problem(prompt: String?, when: String?) -> String? {
        let prompt = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.isEmpty { return "Say what the automation should do each time." }
        if prompt.count > ScheduledTask.promptLimit {
            return "That is too long (\(prompt.count) characters; the most is \(ScheduledTask.promptLimit))."
        }
        // It becomes a prompt the user reads before approving: text only.
        if prompt.unicodeScalars.contains(where: {
            ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t") || $0.value == 0x2028 || $0.value == 0x2029
        }) {
            return "The prompt has control characters in it. Send plain text."
        }
        guard let when, trigger(from: when) != nil else {
            return "Say when: --daily HH:MM, --weekdays HH:MM or --every <hours> (1 to \(ScheduledTask.Trigger.hoursRange.upperBound))."
        }
        return nil
    }

    /// The agent with this as its automation, switched on. Everything else is as the user set it.
    func applied(to task: ScheduledTask) -> ScheduledTask {
        var task = task
        task.prompt = prompt
        task.trigger = trigger
        task.enabled = true
        return task
    }
}
#endif
