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
    - "mayChange" lists the files and folders attempts may change, never the tests or what does the measuring.
    - "dollars" is the most to spend on attempts; ask what they're comfortable with.
    Nothing runs until the user has seen the plan and pressed a button. Don't say something was measured: you can't measure.
    """

    static let attemptIntro = """
    You make one attempt in an experiment run by Tellurion's Experiment Lab. Nobody is there to answer questions. Work only \
    in this folder, on what the message says you may change. The tests and the measuring are run for you when you're done: \
    don't run them, and don't mention them.
    """

    /// Without the MCP servers you've connected: the Lab has no use for them, and every one's
    /// tools are read, and paid for, with each message.
    static let lean = ["--strict-mcp-config"]

    /// An attempt by Claude Code: it may change files, and anything that would ask is turned
    /// down. It's cut off at what's left of the spending limit.
    static func attempt(model: String?) -> ExperimentRunner.Agent {
        { prompt, folder, dollars, runner in
            var arguments = AgentChatEngine.claude.arguments(session: nil, profile: nil, access: .edits, intro: attemptIntro, model: model)
            arguments += lean
            if let dollars { arguments += ["--max-budget-usd", String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), max(dollars, 0.01))] }
            let limit = DispatchWorkItem { runner.endCurrent() }
            DispatchQueue.global().asyncAfter(deadline: .now() + ExperimentRunner.attemptLimit, execute: limit)
            let result = AgentChat.run(.claude, arguments: arguments, input: Data(prompt.utf8), folder: folder,
                                       started: { runner.hold($0) }, progress: { _ in })
            limit.cancel()
            runner.hold(nil)
            let failure = result.error ?? result.turn.failure ?? (result.turn.finished ? nil : "It ran out of time.")
            return .init(text: result.turn.text, dollars: result.turn.dollars, error: failure)
        }
    }
}
#endif
