#if os(macOS)
import SwiftUI

/// Where the flight rules are written and where what they did is shown.
enum FlightRulesWindow {
    static let windowID = "flight-rules"

    static func show() {
        guard TellurionSettings.isOn(.flightRules) else { return }
        AgentToolWindows.show(id: windowID, title: "Flight Rules", size: NSSize(width: 600, height: 700)) {
            FlightRulesView()
        }
    }

    /// The command palette's entry.
    static func paletteOption() -> CommandOption? {
        guard TellurionSettings.isOn(.flightRules) else { return nil }
        return CommandOption(
            title: "Flight Rules",
            description: "Your rules for every agent: what's stopped, what asks first, what runs without asking",
            leadingIcon: "airplane"
        ) {
            show()
        }
    }
}

/// How an agent's hooks stand with the rules.
enum FlightRuleCoverage: Equatable {
    /// The agent's pre-tool hook is there and sees every tool.
    case ready
    /// Claude Code's hook from before the rules: it only sees shell commands.
    case shellOnly
    /// Tellurion's hooks aren't in the agent's config.
    case notConnected

    /// Reads the agent's config: call it off the main thread.
    static func of(_ agent: HookConfig.Agent) -> FlightRuleCoverage {
        guard let config = try? HookInstaller.readConfig(agent),
              let sees = HookConfig.seesEveryTool(config, agent: agent) else { return .notConnected }
        return sees ? .ready : .shellOnly
    }

    /// What the hooks run with that isn't on this Mac: without `jq` Claude Code's hook
    /// does nothing, and the rules themselves are read by `python3`. Looks through the
    /// login shell's folders: call it off the main thread.
    static func missingTools() -> [String] {
        ["jq", "python3"].filter { ToolPath.find($0) == nil }
    }

    /// What to tell the user about the tools that are missing, or nil when none are.
    static func notice(missing: [String]) -> String? {
        let python = missing.contains("python3"), jq = missing.contains("jq")
        if python {
            return "python3 isn't installed, so no rule can be applied. Apple's command line tools include it: run xcode-select --install in a terminal."
        }
        if jq {
            return "jq isn't installed, so rules don't reach Claude Code (Codex is covered). Install it with: brew install jq"
        }
        return nil
    }
}

private struct FlightRulesView: View {
    @ObservedObject private var rules = FlightRules.shared
    @State private var typed = ""
    @State private var events: [FlightRuleEvent] = []
    @State private var coverage: [HookConfig.Agent: FlightRuleCoverage] = [:]
    @State private var problem: String?
    @State private var missing: [String] = []
    /// The rule that was just added, opened so what it covers can be checked.
    @State private var opened: String?

    private static let examples = [
        "Never push", "Never force push", "Never touch migrations", "Never read .env files", "Never use sudo",
        "Ask before publishing", "Ask before deploying", "Ask before installing packages", "Ask before rm -rf",
        "Allow running the tests", "Allow lint", "Allow edits in docs",
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TellurionWindowTitle(icon: .target, title: "Flight Rules",
                                     subtitle: "Your rules for every agent, whoever made it")
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 12)
            Rectangle().fill(Tellurion.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    newRule
                    notices
                    VStack(alignment: .leading, spacing: 10) {
                        TellurionSectionLabel("Rules")
                        if rules.rules.isEmpty {
                            Text("No rules yet. Agents ask for permission the way they always have.")
                                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                        }
                        ForEach(rules.rules) { rule in
                            FlightRuleRow(rule: rule, startsOpen: opened == rule.id)
                        }
                    }
                    if !events.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            TellurionSectionLabel("What the rules did")
                            ForEach(events) { FlightRuleEventRow(event: $0) }
                        }
                    }
                    Text("""
                    Rules apply to Claude Code and Codex, in every project unless a rule names one. \
                    The strictest rule that fits wins: Stop over Ask first over Allow. \
                    A Stop is looked for everywhere in a command, through chains, sudo and sh -c. \
                    An Allow only covers a command that is nothing but what you allowed. \
                    Codex can't be made to ask where it wouldn't by itself, so Ask first there only \
                    keeps an Allow from answering for you. \
                    Other agents don't let anything decide for them, so they aren't covered. \
                    Rules catch an agent doing the wrong thing by habit; they aren't a sandbox, and a \
                    command inside a script the agent writes and runs isn't seen.
                    """)
                    .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .frame(minWidth: 500, minHeight: 400)
        .onAppear(perform: refresh)
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private var newRule: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Write a rule: never push, never touch migrations, allow npm test", text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(TellurionButtonStyle(prominent: !typed.trimmingCharacters(in: .whitespaces).isEmpty))
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                Menu("Examples") {
                    ForEach(Self.examples, id: \.self) { example in
                        Button(example) {
                            typed = example
                            add()
                        }
                    }
                }
                .fixedSize()
            }
        }
    }

    @ViewBuilder private var notices: some View {
        if let problem {
            FlightRuleNotice(text: problem, action: nil, run: {})
        }
        if rules.wasUnreadable {
            FlightRuleNotice(
                text: "The saved rules couldn't be read, so none are in force. The file was set aside in Tellurion's flight-rules folder; add your rules again.",
                action: nil, run: {})
        }
        if let text = FlightRuleCoverage.notice(missing: missing) {
            FlightRuleNotice(text: text, action: nil, run: {})
        }
        if coverage[.claude] == .shellOnly {
            FlightRuleNotice(
                text: "Claude Code's hook was set up before flight rules and only sees shell commands, so rules about files don't reach it.",
                action: "Update", run: { connect(.claude) })
        }
        if coverage[.claude] == .notConnected, coverage[.codex] == .notConnected {
            FlightRuleNotice(
                text: "Tellurion's hooks aren't connected to Claude Code or Codex, so no rule can be applied. Check Setup connects them.",
                action: nil, run: {})
        }
    }

    private func add() {
        guard let rule = rules.add(typed) else { return }
        typed = ""
        opened = rule.id
    }

    private func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let events = FlightRuleEvent.recent()
            let coverage: [HookConfig.Agent: FlightRuleCoverage] = [.claude: .of(.claude), .codex: .of(.codex)]
            let missing = FlightRuleCoverage.missingTools()
            DispatchQueue.main.async {
                if self.missing != missing { self.missing = missing }
                if self.events != events { self.events = events }
                if self.coverage != coverage { self.coverage = coverage }
            }
        }
    }

    private func connect(_ agent: HookConfig.Agent) {
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            do {
                try HookInstaller.connect(agent)
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                problem = failure
                refresh()
            }
        }
    }
}

private struct FlightRuleNotice: View {
    let text: String
    let action: String?
    let run: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundColor(Tellurion.warn).font(.system(size: 11))
            Text(text).font(Tellurion.font(.caption)).foregroundColor(Tellurion.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action {
                Button(action, action: run).buttonStyle(TellurionButtonStyle(prominent: true))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tellurionPanel()
    }
}

extension FlightRule.Verdict {
    var color: Color {
        switch self {
        case .deny: return Tellurion.danger
        case .ask: return Tellurion.warn
        case .allow: return Tellurion.live
        }
    }
}

/// One rule: its words, what it does, and what the hooks match for it.
private struct FlightRuleRow: View {
    let rule: FlightRule
    let startsOpen: Bool
    @State private var open = false
    @State private var commands = ""
    @State private var paths = ""

    private var summary: String {
        let parts = rule.commands + rule.paths.map { $0.hasSuffix("/") || $0.contains("*") || $0.contains(".") ? $0 : $0 + "/" }
        return parts.joined(separator: "  ·  ")
    }

    private var scope: String {
        rule.projects.isEmpty ? "Everywhere" : rule.projects.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(rule.verdict.title.uppercased())
                    .font(Tellurion.font(.micro, weight: .bold)).kerning(0.8)
                    .foregroundColor(rule.on ? rule.verdict.color : Tellurion.dim)
                    .frame(width: 62, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.text).font(Tellurion.font(.body, weight: .semibold))
                        .foregroundColor(rule.on ? Tellurion.text : Tellurion.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if rule.covers {
                        Text(summary).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.muted)
                            .lineLimit(2).truncationMode(.tail)
                    } else {
                        Text("Tellurion couldn't tell what this covers. Add a command or a file below.")
                            .font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
                    }
                }
                Spacer(minLength: 8)
                Button(open ? "Done" : "Edit") {
                    if open { commit() }
                    open.toggle()
                }
                Toggle("", isOn: Binding(get: { rule.on }, set: { on in change { $0.on = on } }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
                    .accessibilityLabel(rule.text)
            }
            if open { editor }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tellurionPanel()
        .onAppear {
            fill()
            if startsOpen || !rule.covers { open = true }
        }
        .onChange(of: rule) { _ in fill() }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: Binding(get: { rule.verdict }, set: { verdict in change { $0.verdict = verdict } })) {
                ForEach(FlightRule.Verdict.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 280)
            field("Commands", "git push, npm publish*", $commands,
                  "The program and the words after it, separated by commas. * stands for anything.")
            field("Files", "migrations, .env*, db/schema.sql", $paths,
                  "A plain name covers that file or folder anywhere. A name with a slash is one place.")
            if !rule.paths.isEmpty, rule.verdict != .allow {
                Toggle("Looking at these files counts too, not only changing them",
                       isOn: Binding(get: { rule.reads }, set: { reads in change { $0.reads = reads } }))
                    .font(Tellurion.font(.caption)).toggleStyle(.checkbox)
            }
            HStack(spacing: 8) {
                Text("Applies in").font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                Menu(scope) {
                    Button("Everywhere") { change { $0.projects = [] } }
                    Button("Choose a Project Folder…", action: chooseProject)
                }
                .fixedSize()
                Spacer()
                Button("Delete") { FlightRules.shared.remove(rule) }
            }
        }
        .padding(.leading, 72)
    }

    private func field(_ title: String, _ placeholder: String, _ text: Binding<String>, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(title).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).frame(width: 70, alignment: .leading)
                TextField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder).font(Tellurion.mono(.caption))
                    .onSubmit(commit)
            }
            Text(help).font(Tellurion.font(.micro, weight: .regular)).foregroundColor(Tellurion.dim).padding(.leading, 78)
        }
    }

    private func fill() {
        commands = rule.commands.joined(separator: ", ")
        paths = rule.paths.joined(separator: ", ")
    }

    private static func list(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func commit() {
        change {
            $0.commands = Self.list(commands)
            $0.paths = Self.list(paths)
            if $0.paths.isEmpty { $0.reads = false }
        }
    }

    private func change(_ edit: (inout FlightRule) -> Void) {
        var changed = rule
        edit(&changed)
        FlightRules.shared.update(changed)
    }

    private func chooseProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "The rule will only apply to agents working in this folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        change { $0.projects = [url.path] }
    }
}

private struct FlightRuleEventRow: View {
    let event: FlightRuleEvent

    private static let ago = RelativeDateTimeFormatter()

    private var did: String {
        switch event.verdict {
        case .deny: return "Stopped"
        case .ask: return "Asked"
        case .allow: return "Allowed"
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(did.uppercased()).font(Tellurion.font(.micro, weight: .bold)).kerning(0.8)
                .foregroundColor(event.verdict.color).frame(width: 62, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.what).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.text)
                    .lineLimit(2).truncationMode(.tail)
                Text([event.rule, VerticalTabAgentKind(id: event.agent).displayName,
                      event.cwd.map { ($0 as NSString).lastPathComponent }].compactMap { $0 }.joined(separator: " · "))
                    .font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Self.ago.localizedString(for: event.date, relativeTo: Date())).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.dim)
        }
        .padding(.vertical, 2)
    }
}
#endif
