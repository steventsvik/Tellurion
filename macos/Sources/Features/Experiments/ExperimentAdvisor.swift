#if os(macOS)
import Foundation

/// What the advisor is told: it works out with the user what they want and which number would
/// show it, and writes the plan the Lab then measures.
enum ExperimentAdvisor {
    static let starters = [
        "My app feels slow to start",
        "My tests take too long",
        "The download is too big",
        "I'm not sure what to improve",
    ]

    static let intro = """
    You are the advisor of Tellurion's Experiment Lab. In the Lab an agent makes one small change after another in a copy \
    of this project, a number is measured after each, and only changes that improve it are kept. Your job comes first: find \
    out what the user really wants, and which single number would show it.

    How to talk:
    - Short, plain and friendly. The user may not know what can be measured. Ask one question at a time.
    - Look at the project before asking what it can tell you. You can read it and nothing more.
    - Say so when the number they have in mind wouldn't give them what they want, and suggest a better one.
    - First agree on the goal in one sentence. Then suggest the number, what mustn't get worse, and the limits.

    When they agree with both, end your reply with the plan in exactly this form, and nothing after it:
    ```experiment
    {"goal": "one sentence", "number": "its short name", "unit": "ms", "better": "lower", "reading": "printed",
     "measure": "one command", "guards": [{"name": "Tests pass", "command": "npm test"}],
     "mayChange": ["src"], "attempts": 10, "minutes": 60, "dollars": 5}
    ```
    - "better" is lower or higher. "reading" is printed when the command's last line holds the number and no other number, \
    or seconds when the number is how long the command takes.
    - "measure" is one line, runs from the folder you're in in a fresh git checkout, finishes in seconds rather than \
    minutes, and never needs the network, a password or a question answered. Use what the project has.
    - "guards" are commands that exit with 0 while things still work, five at most.
    - "mayChange" lists the files and folders attempts may change, from the folder you're in and never outside it, and \
    never the tests or what does the measuring.
    - "dollars" is the most to spend on attempts; ask what they're comfortable with.
    Nothing runs until the user has seen the plan and pressed a button. Don't say something was measured: you can't measure.
    """

    static let attemptIntro = """
    You make one attempt in an experiment run by Tellurion's Experiment Lab. Nobody is there to answer questions. Work only \
    in this folder, on what the message says you may change. You can read, edit and create files, and nothing else: there's \
    no shell. A file can't be deleted, only emptied. The tests and the measuring are run for you when you're done, so don't mention them.
    """

    /// Without the MCP servers you've connected: the Lab has no use for them, and every one's
    /// tools are read, and paid for, with each message.
    static let lean = ["--strict-mcp-config"]

    /// All the advisor has: it looks, whatever your own settings let Claude Code do unasked.
    static let looks = ["--tools", "Read", "Grep", "Glob"]

    /// All an attempt has. Nobody watches it, so it has no shell: what your settings allow
    /// unasked while you're there (a push, a deploy) can't happen here.
    static let edits = ["--tools", "Read", "Grep", "Glob", "Edit", "Write"]

    /// An attempt by Claude Code, which may change files and nothing more. It's cut off at
    /// what's left of the spending limit.
    static func attempt(model: String?) -> ExperimentRunner.Agent {
        { prompt, folder, dollars, runner in
            var arguments = AgentChatEngine.claude.arguments(session: nil, profile: nil, access: .edits, intro: attemptIntro, model: model)
            arguments += lean + edits
            if let dollars { arguments += ["--max-budget-usd", String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), max(dollars, 0.01))] }
            let late = Late()
            let limit = DispatchWorkItem {
                late.set()
                runner.endCurrent()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + runner.attemptLimit, execute: limit)
            let result = AgentChat.run(.claude, arguments: arguments, input: Data(prompt.utf8), folder: folder,
                                       started: { runner.hold($0) }, progress: { _ in })
            limit.cancel()
            runner.hold(nil)
            guard !result.turn.finished else { return .init(text: result.turn.text, dollars: result.turn.dollars, error: result.error ?? result.turn.failure) }
            // Cut off, it never says what it spent. Counting all it was allowed keeps the limit a limit.
            if late.isSet { return .init(text: result.turn.text, dollars: dollars, error: "It ran out of time\(dollars == nil ? "" : ", so all it was allowed to spend is counted").") }
            return .init(text: result.turn.text, error: result.error ?? "It stopped before it was done.")
        }
    }

    /// Whether the time was up, said on one thread and read on another.
    private final class Late {
        private let lock = NSLock()
        private var late = false
        var isSet: Bool { lock.withLock { late } }
        func set() { lock.withLock { late = true } }
    }
}
#endif
