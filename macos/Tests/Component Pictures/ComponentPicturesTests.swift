import AppKit
import SwiftUI
import Testing
@testable import Ghostty

/// Pictures of single views, drawn without opening a window: the quick way to look at a
/// component in a state that is slow to reach in the running app.
///
///     ./pictures.sh              every component, into macos/build/pictures/
///     ./pictures.sh setup-card   the ones whose name contains "setup-card"
///
/// To add one, add a line to `all`. A component must draw from what it is given: one that
/// reads a shared object shows whatever that object holds in the test process.
@MainActor
enum ComponentPictures {
    struct Component {
        let name: String
        let width: CGFloat
        let view: AnyView

        init(_ name: String, width: CGFloat = 320, @ViewBuilder _ view: () -> some View) {
            self.name = name
            self.width = width
            self.view = AnyView(view())
        }
    }

    private static func proofs(_ setup: Proofs.Setup, projects: [Proofs.Project] = [], working: String? = nil, showsTools: Bool = false) -> some View {
        ProofsContent(setup: setup, projects: projects, loaded: true, working: working, failure: nil, showsTools: showsTools, model: ProofsModel())
            .padding(16)
    }

    private static let webToolInstall = "uv tool install https://github.com/Panniantong/Agent-Reach/releases/latest/download/agent-reach.zip && agent-reach setup"

    private static func webTool(_ reach: WebTool.AgentReach, connected: [String: Bool] = [:]) -> some View {
        let mineru = WebTool.MinerU(installed: reach.usable, version: reach.usable ? "4.5.6" : nil, page: "https://github.com/opendatalab/MinerU")
        return WebToolContent(setup: WebTool.Setup(agentReach: reach, mineru: mineru, connected: connected), loaded: true, working: nil, failure: nil,
                       connect: { _, _ in }, check: {})
            .padding(16)
    }

    private static let proofsReady = Proofs.Setup(engine: true, mathlib: true, tools: ["rg": true, "lake": true, "lean": true], connected: ["claude": true])

    private static var primes: Proofs.Project {
        func lemma(_ name: String, _ status: String, _ attempts: Int, _ children: [String] = [], root: Bool = false) -> Proofs.Lemma {
            Proofs.Lemma(id: name, name: name, status: status, root: root, module: "Main", statement: "", axioms: status == "proved" ? ["propext"] : [],
                         attempts: attempts, error: "", children: children)
        }
        return Proofs.Project(id: "primes", title: "There are infinitely many primes", status: "working", workspace: "/work/primes", theorems: ["infinitely_many_primes"],
                              lemmas: [lemma("infinitely_many_primes", "open", 0, ["exists_prime_factor", "factor_exceeds_bound"], root: true),
                                       lemma("exists_prime_factor", "proved", 2), lemma("factor_exceeds_bound", "working", 3)],
                              verification: nil, gate: nil)
    }

    /// The Settings window on its Dark Side page, with every tool there off or on. The other
    /// groups count what is on with nothing chosen, so the picture is the same on any Mac.
    private static func darkSide(on: Bool) -> some View {
        TellurionSettingsView(picture: .init(page: .features(.darkSide), isOn: { DarkSide.features.contains($0) ? on : TellurionSettings.isOn($0, stored: nil) }))
            .frame(width: 800, height: 640)
    }

    /// ARTEX's line of steps at a page's width, before its engine is installed.
    private static func artexSteps(_ width: CGFloat) -> some View {
        ArtexStepsBar(flow: ArtexFlow(), destination: .overview) { _ in }.frame(width: width)
    }

    /// Decepticon's window on one of its pages, from a state made up here: nothing of
    /// Decepticon's is installed, read or started.
    /// 700 points is the window as it opens; a taller one shows a long page to its end.
    private static func decepticon(_ picture: DecepticonWorkspace.Picture, height: CGFloat = 700) -> some View {
        DecepticonWorkspaceView(model: DecepticonWorkspace(picture: picture)).frame(width: 980, height: height)
    }

    private static var decepticonRunning: DecepticonWorkspace.Picture {
        let started = Date(timeIntervalSince1970: 1_798_000_000)
        let service = { DecepticonWorkspace.Service(name: $0, state: "running", health: $1) }
        return .init(state: .running, services: [service("litellm", "healthy"), service("langgraph", "healthy"), service("neo4j", "starting")],
                     run: .init(name: "acme-shop", thread: "thread-1", started: started, deadline: started.addingTimeInterval(7200)),
                     engagements: [.init(name: "acme-shop", ready: true), .init(name: "old-portal", ready: false)], docker: .running)
    }

    private static func decepticonAsk(_ id: String, _ tool: String, _ arguments: String, _ silence: DecepticonApprovals.Silence) -> DecepticonApprovals.Request {
        DecepticonApprovals.Request(id: id, agent: "recon", tool: tool, reason: "Needed for the next step of the plan.", arguments: arguments,
                                    created: Date(timeIntervalSince1970: 1_798_000_000), timeout: 300, silence: silence)
    }

    private static func titleBar(_ room: TitleBarTools.Room) -> some View {
        TitleBarTools(controller: nil, fixedRoom: room)
    }

    static var all: [Component] {
        // The app's own code font, before any view asks for it: a view drawn before the font
        // was loaded got the system's, so a picture depended on which were drawn before it.
        Tellurion.registerFonts()
        return [
            Component("settings-darkside-off", width: 824) { darkSide(on: false) },
            Component("settings-darkside-on", width: 824) { darkSide(on: true) },
            Component("settings-moved-note", width: 560) {
                SettingsMovedNote(text: "ARTEX Pentest is now under Dark Side, at the foot of the list, with the other security tools. Whether it is on did not change.",
                                  button: "Show Dark Side") {}
            },
            Component("settings-start-from", width: 560) { FeaturePresetPicker() },
            Component("settings-edition", width: 560) { EditionPicker() },
            Component("artex-steps-page", width: 824) { artexSteps(800) },
            Component("artex-steps-narrow", width: 724) { artexSteps(700) },
            Component("artex-steps-smallest", width: 384) { artexSteps(360) },
            Component("artex-steps-window", width: 1204) { artexSteps(1180) },
            Component("decepticon-install", width: 1004) { decepticon(.init(state: .notInstalled, docker: .missing)) },
            Component("decepticon-other-launcher", width: 1004) { decepticon(.init(state: .otherLauncher, docker: .stopped)) },
            Component("decepticon-needs-files", width: 1004) {
                decepticon(.init(state: .needsFiles, docker: .running, stackProblem: "docker-compose.yml is not the release's file."))
            },
            Component("decepticon-needs-setup", width: 1004) { decepticon(.init(state: .needsSetup, docker: .running)) },
            Component("decepticon-stopped", width: 1004) { decepticon(.init(state: .installed, docker: .running)) },
            Component("decepticon-run", width: 1004) { decepticon(decepticonRunning) },
            Component("decepticon-run-asks", width: 1004) {
                var picture = decepticonRunning
                picture.approvals = [decepticonAsk("a", "bash", "nmap -sV app.example.test", .runs), decepticonAsk("b", "dump_credentials", "", .refuses)]
                picture.alert = "The run could not be stopped. Trying again in 20 seconds."
                return decepticon(picture, height: 1000)
            },
            Component("decepticon-new-engagement", width: 1004) {
                var picture = decepticonRunning
                picture.run = nil
                picture.page = .new
                picture.form.name = "acme-shop"
                picture.form.target = "https://app.example.test"
                picture.form.goal = "Find an authorization flaw and prove it"
                return decepticon(picture, height: 1500)
            },
            Component("decepticon-engagements", width: 1004) {
                var picture = decepticonRunning
                picture.page = .engagements
                return decepticon(picture)
            },
            Component("decepticon-console", width: 1004) {
                var picture = decepticonRunning
                picture.page = .console
                return decepticon(picture)
            },
            Component("decepticon-diagnostics", width: 1004) {
                var picture = decepticonRunning
                picture.page = .diagnostics
                picture.doctorSummary = "All checks passed."
                return decepticon(picture)
            },
            Component("title-bar-full", width: 560) { titleBar(.full) },
            Component("title-bar-short", width: 560) { titleBar(.short) },
            Component("title-bar-icon", width: 560) { titleBar(.icon) },
            Component("title-bar-least", width: 560) { titleBar(.least) },
            Component("setup-card") {
                ProjectSetupCard(ask: .init(root: "/work/acme-shop", command: "npm install && npm run db:migrate"))
            },
            Component("agent-characters", width: 260) {
                HStack(spacing: 14) {
                    ForEach(AgentCharacter.allCases, id: \.self) { AgentCharacterView(character: $0, pixel: 4) }
                }
            },
            Component("web-tool-missing", width: 620) { webTool(WebTool.AgentReach(install: webToolInstall, page: "https://github.com/Panniantong/Agent-Reach")) },
            Component("web-tool-old", width: 620) {
                webTool(WebTool.AgentReach(installed: true, version: "1.5.0", problem: "Agent Reach 1.5.0 is too old", install: webToolInstall, upgrade: webToolInstall.replacingOccurrences(of: "install ", with: "install --force ")), connected: ["claude": true])
            },
            Component("web-tool-ready", width: 620) {
                webTool(WebTool.AgentReach(installed: true, usable: true, version: "1.6.3", install: webToolInstall), connected: ["claude": true, "codex": true])
            },
            Component("proofs-setup", width: 760) { proofs(Proofs.Setup(tools: ["rg": true])) },
            Component("proofs-download", width: 760) {
                proofs(Proofs.Setup(tools: ["rg": true, "lake": true, "lean": true]), working: "Downloading Lean and Mathlib. This takes a while the first time…")
            },
            Component("proofs-page", width: 760) { proofs(proofsReady, projects: [primes]) },
            Component("proofs-tools", width: 760) { proofs(proofsReady, projects: [primes], showsTools: true) },
            Component("journal-today", width: 720) {
                JournalToday(counts: [(.asked, 14), (.finished, 11), (.failed, 1), (.run, 4)])
            },
            Component("experiment-welcome", width: 720) { ExperimentWelcome { _ in } },
            Component("experiment-plan", width: 720) { planCard(measured: false) },
            Component("experiment-ready", width: 720) { planCard(measured: true) },
            Component("experiment-results", width: 860) {
                ExperimentResults(run: experiment, problem: nil, start: {}, stop: {}, open: {})
            },
            Component("ask-command", width: 660) {
                AgentAskCard(ask: ask(["kind": "execute", "rawInput": ["command": "npm run db:migrate && npm test"]]), name: "Scout", more: 2) { _ in }
            },
            Component("ask-change", width: 660) {
                AgentAskCard(ask: ask(["kind": "edit", "content": [["type": "diff", "path": "/work/acme-shop/src/cart.ts",
                                                                      "oldText": "const tax = 0.2\nexport default tax", "newText": "const tax = rate(country)\nexport default tax"]]]),
                             name: "Scout", more: 0) { _ in }
            },
            Component("ask-long", width: 420) {
                AgentAskCard(ask: ask(["kind": "execute", "rawInput": ["command": (1...30).map { "echo step \($0)" }.joined(separator: "\n")]]), name: "Scout", more: 0) { _ in }
            },
            Component("studio-home", width: 780) {
                StudioHome(projects: [StudioProject(kind: .scene, name: "A small reading corner")], picture: { _ in nil }, busy: { _ in true }, make: { _ in }, open: { _ in }, delete: { _ in })
            },
            Component("studio-adjust", width: 330) {
                StudioAdjustPanel(project: StudioProject(kind: .image, name: "A"), asset: StudioAsset(file: "a.png", title: "A"), studio: Studio(root: URL(fileURLWithPath: "/nowhere")),
                                  adjust: .constant(.init(light: 0.2, warmth: -0.3))).frame(height: 520)
            },
            Component("studio-voice", width: 330) {
                StudioVoicePanel(project: StudioProject(kind: .sound, name: "A"), studio: Studio(root: URL(fileURLWithPath: "/nowhere"))).frame(height: 400)
            },
            Component("studio-trim", width: 330) {
                StudioTrimPanel(project: StudioProject(kind: .sound, name: "A"), asset: StudioAsset(file: "a.wav", media: .sound, title: "A", seconds: 4),
                                studio: Studio(root: URL(fileURLWithPath: "/nowhere")), trim: .constant(.init(from: 0.1, to: 0.8, fadeIn: 0.2)))
            },
            Component("move-to-applications", width: 290) {
                VStack {
                    MoveToApplicationsCard(place: .copy, move: {}, later: {})
                    MoveToApplicationsCard(place: .diskImage, problem: "It couldn't be moved: the disk is full.", move: {}, later: {})
                }
            },
            Component("dream-welcome", width: 760) { dream(DreamProject(root: "/work/acme-shop"), report: nil) },
            Component("dream-page", width: 920) { dream(dreamt) },
            Component("dream-open", width: 920) { dream(dreamt, open: dreamt.accepted.last?.id) },
            Component("dream-narrow", width: 660) { dream(dreamt, open: dreamt.waiting.last?.id, ago: 2) },
            Component("dream-quiet", width: 920) { dream(calm, ago: 2) },
            Component("buttons", width: 260) {
                HStack(spacing: 8) {
                    Button("Allow") {}.buttonStyle(TellurionButtonStyle(prominent: true))
                    Button("Don't run") {}.buttonStyle(TellurionButtonStyle())
                }
            },
            Component("proof-page", width: 860) { proofPage },
            Component("teams-wide", width: 820) { teams(.wide) },
            Component("teams-narrow", width: 400) { teams(.narrow) },
            Component("teams-welcome", width: 460) { TeamsWelcome(waiting: 3) {} },
            Component("teams-picked", width: 620) {
                TeamSelectionBar(count: 3, anyInTeam: true, actions: TeamMemberActions(), clear: {})
            },
            Component("teams-page-many", width: 900) { teamsPage(teams: 9, idleTeams: 6, sessions: 3, idleSessions: 17).frame(height: 1100) },
            Component("teams-page-idle-open", width: 900) { teamsPage(teams: 2, idleTeams: 3, sessions: 2, idleSessions: 17, open: true).frame(height: 1500) },
            Component("teams-page-folded", width: 900) { teamsPage(teams: 9, idleTeams: 6, sessions: 0, idleSessions: 4, folded: true).frame(height: 560) },
            Component("teams-page-narrow", width: 430) { teamsPage(teams: 4, idleTeams: 2, sessions: 2, idleSessions: 5, width: 430).frame(height: 900) },
            Component("teams-page-empty", width: 900) { teamsPage(teams: 0, idleTeams: 0, sessions: 0, idleSessions: 0).frame(height: 360) },
        ]
    }

    /// A finished piece of work with something to look at, its page pictured both times.
    private static var proofPage: some View {
        func page(_ button: NSColor, _ title: String) -> Data? {
            let image = NSImage(size: ProofCamera.size, flipped: true) { rect in
                NSColor(white: 0.97, alpha: 1).setFill(); rect.fill()
                (title as NSString).draw(at: CGPoint(x: 90, y: 180), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 64), .foregroundColor: NSColor.black])
                button.setFill(); NSBezierPath(roundedRect: CGRect(x: 90, y: 320, width: 260, height: 72), xRadius: 14, yRadius: 14).fill()
                NSColor(white: 0.88, alpha: 1).setFill()
                for x in [90, 480, 870] { NSBezierPath(roundedRect: CGRect(x: x, y: 480, width: 330, height: 220), xRadius: 18, yRadius: 18).fill() }
                return true
            }
            return image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
        }
        return ProofPage(
            facts: [
                ProofFact(id: "check", tone: .good, title: "The check passed", detail: "npm test"),
                ProofFact(id: "tests", tone: .plain, title: "1 test file changed", detail: "24 lines added", path: "a"),
                ProofFact(id: "dependencies", tone: .look, title: "What the project depends on changed", detail: "package.json", path: "a"),
            ],
            pictures: .init(address: "http://localhost:3000/pricing", before: page(.systemGray, "Plans"), after: page(.systemBlue, "Simple pricing"),
                            difference: 0.07),
            hasPage: true,
            writing: .written(.init(text: "- Renames the pricing heading and restyles its main button.\n- Look at package.json: a new icon library was added.",
                                    model: "Apple's model")),
            agent: "Claude Code", path: .constant("/pricing"), autoWrite: .constant(false))
    }

    /// The whole Teams page over made-up teams: `teams` with something going on, `idleTeams` quiet
    /// for days, and in no team `sessions` from today and `idleSessions` older than a day.
    private static func teamsPage(teams: Int, idleTeams: Int, sessions: Int, idleSessions: Int, open: Bool = false, folded: Bool = false, width: CGFloat = 900) -> some View {
        let now = Date(), hour: TimeInterval = 3600
        let names = ["Vega", "Nova", "Orion", "Lyra", "Atlas", "Juno", "Iris", "Hale", "Rhea", "Cleo", "Otis", "Wren", "Sol", "Faye", "Pax"]
        let folders = ["shop", "api", "docs", "mobile", "billing", "search", "infra", "design", "data", "auth", "mail", "admin", "site", "cli", "sdk"]
        let goals = ["Ship the new checkout by Friday", "Move the API to the new auth", "Bring the docs up to date with 3.0", "Fix the crash on older phones", "Cut the invoice run to under a minute"]
        func agent(_ name: String, _ activity: VerticalTabAgentActivity, _ doing: String, role: String? = nil, quiet: Double? = nil) -> TeamMember {
            TeamMember(id: UUID(), name: name, kind: name.count % 2 == 0 ? .claude : .codex, role: role, activity: activity, now: doing,
                       since: activity == .working ? now.addingTimeInterval(-340) : nil, quietSince: quiet.map { now.addingTimeInterval(-$0 * hour) })
        }
        var all: [Team] = (0..<teams).map { index in
            var team = Team(root: "/work/" + folders[index], name: names[index], folder: folders[index], goal: index % 4 == 3 ? nil : goals[index % goals.count], lastActive: now)
            switch index % 3 {
            case 0:
                team.members = [agent("Ada", .working, "Editing Checkout.tsx", role: "Coder"), agent("Otto", .needsPermission, "Wants to run npm test", role: "Reviewer"),
                                agent("Max", .done, "Finished", role: "Tester", quiet: 3)]
                team.status = OrchestratorStatus(running: true, turn: 3, working: 1, needPermission: ["Otto"], wired: 3)
                team.says = "Ada has the form working. I've asked Otto to review it before the payment step."
            case 1:
                team.members = [agent("Bea", .working, "Running the tests", role: "Coder"), agent("Finn", .working, "Reading the schema"), agent("Gus", .ready, "Waiting for a prompt", quiet: 30)]
                team.status = OrchestratorStatus(running: true, busy: true, turn: 5, working: 2, wired: 3)
            default:
                team.members = [agent("Kit", .ready, "Waiting for a prompt", quiet: 2), TeamMember(id: UUID(), name: "Iris", role: "Tester", isMissing: true, missingSince: now.addingTimeInterval(-70 * hour))]
                team.status.ending = .done
            }
            return team
        }
        all += (0..<idleTeams).map { index in
            let place = teams + index
            return Team(root: "/work/" + folders[place], name: names[place], folder: folders[place], goal: goals[place % goals.count], isOpen: index % 2 == 0,
                        lastActive: now.addingTimeInterval(-Double(30 + index * 40) * hour),
                        members: index % 2 == 0 ? [agent("Pip", .done, "Finished", quiet: Double(30 + index * 40))] : [TeamMember(id: UUID(), name: "Sam", isMissing: true, missingSince: now.addingTimeInterval(-100 * hour))])
        }
        func loose(_ count: Int, quiet: (Int) -> Double) -> [LooseFolder] {
            let agents = (0..<count).map { index -> (String, TeamMember) in
                var member = agent(["Claude Code", "Codex"][index % 2] + (index < 2 ? "" : " \(index / 2 + 1)"), index % 5 == 4 ? .failed : index % 2 == 0 ? .done : .ready,
                                   index % 5 == 4 ? "Stopped on an error" : index % 2 == 0 ? "Finished" : "Waiting for a prompt", quiet: quiet(index))
                member.loose = TeamMember.Loose()
                member.task = ["Fix the flaky login test", "Why is the build slow?", "Write the release notes", "Try the new parser"][index % 4]
                return (folders[(index * 2) % 5], member)
            }
            return Dictionary(grouping: agents, by: \.0).map { LooseFolder(root: "/work/" + $0, name: $0, agents: $1.map(\.1)) }.sorted { $0.name < $1.name }
        }
        let fresh = loose(sessions) { Double($0) * 2 + 1 }, old = loose(idleSessions) { Double($0) * 19 + 26 }
        let folders2 = Dictionary(grouping: fresh + old, by: \.root).map { LooseFolder(root: $0, name: $1[0].name, agents: $1.flatMap(\.agents)) }.sorted { $0.name < $1.name }
        let suite = UserDefaults(suiteName: "pictures-" + UUID().uuidString) ?? .standard
        let state = TeamsPageState(all: ClassicOrchestrators(store: ClassicOrchestratorStore(file: URL(fileURLWithPath: "/nowhere/orchestrators.json"))),
                                   defaults: suite, clock: { now }, read: { (all, folders2) })
        state.refresh()
        if open {
            state.open(.idleTeams, true)
            state.open(.idleSessions, true)
        }
        if folded { for team in all { state.fold(team.root, true) } }
        return TeamsColumn(state: state, width: TeamsWidth(width - 24), newTeam: { _ in })
    }

    private static func teams(_ width: TeamsWidth) -> some View {
        func row(_ member: TeamMember, picked: Bool = false) -> TeamMemberRow {
            TeamMemberRow(member: member, width: width, picked: picked, actions: TeamMemberActions())
        }
        func agent(_ name: String, _ kind: VerticalTabAgentKind, _ role: String?, _ activity: VerticalTabAgentActivity, _ now: String, worktree: String? = nil) -> TeamMember {
            TeamMember(id: UUID(), name: name, kind: kind, role: role, activity: activity, now: now, worktree: worktree)
        }
        var shop = Team(root: "/work/shop", name: "Vega", folder: "shop", goal: "Ship the new checkout by Friday",
                        says: "Ada has the form working. I've asked Otto to review it before the payment step.", members: [
                            agent("Ada", .claude, "Coder", .working, "Editing Checkout.tsx"),
                            agent("Otto", .codex, "Reviewer", .needsPermission, "Wants to run npm test", worktree: "shop-review"),
                            TeamMember(id: UUID(), name: "Claude Code", kind: .claude, activity: .working, now: "Running the tests",
                                       starter: .init(pane: UUID().uuidString, name: "Otto"), isNested: true),
                            TeamMember(id: UUID(), name: "Iris", role: "Tester", isMissing: true),
                        ])
        shop.status = OrchestratorStatus(running: true, turn: 3, working: 1, needPermission: ["Otto"], wired: 2)
        let docs = Team(root: "/work/docs", name: "docs manager", folder: "docs", members: [agent("Max", .claude, nil, .done, "Finished")])
        var loose = agent("Claude Code", .claude, nil, .ready, "Waiting for a prompt")
        loose.loose = TeamMember.Loose(root: "/work/shop", manager: "Vega")
        let new = Team(root: "/work/api", name: "Nova", folder: "api")
        return VStack(alignment: .leading, spacing: 10) {
            TeamCard(team: shop, showing: true, width: width, actions: TeamCardActions()) { row($0, picked: $0.name == "Ada") }
            TeamCard(team: docs, folded: true, width: width, actions: TeamCardActions()) { row($0) }
            TeamCard(team: new, width: width, actions: TeamCardActions()) { row($0) }
            LooseFolderSection(folder: LooseFolder(root: "/work/shop", name: "shop", agents: [loose]), manager: "Vega") { row($0) }
        }
        .padding(16)
    }

    private static func planCard(measured: Bool) -> some View {
        ExperimentPlanCard(plan: experiment.plan, start: measured ? experiment.start : nil, preparing: false,
                           measure: {}, begin: {}, stop: {}, setLimits: { _ in })
    }

    private static var experiment: ExperimentRun {
        func number(_ values: Double...) -> ExperimentNumber { ExperimentNumber(values)! }
        let plan = ExperimentPlan(goal: "The shop's first page shows up faster on a phone", number: "Page weight", unit: "KB", better: .lower,
                                  measure: "node scripts/weigh.mjs", guards: [.init(name: "Tests pass", command: "npm test")],
                                  mayChange: ["src", "public"], attempts: 12, dollars: 5)
        var run = ExperimentRun(id: UUID(), plan: plan, root: "/work/shop", worktree: "/work/copy", folder: "/work/copy", branch: "agents/experiment/lab",
                                base: "a", best: "b", start: number(1204, 1210, 1198), bestNumber: number(702))
        func tried(_ outcome: ExperimentAttempt.Outcome, _ value: Double?, _ idea: String, _ reason: String) {
            run.attempts.append(ExperimentAttempt(id: run.attempts.count + 1, outcome: outcome, idea: idea, reason: reason,
                                                  number: value.map { number($0) }, seconds: 90))
        }
        tried(.kept, 1012, "Loaded the reviews only when they scroll into view.", "Better than the best so far.")
        tried(.dropped, 1008, "Swapped the date library for a smaller one.", "Too close to the best so far to tell apart.")
        tried(.dropped, nil, "Removed the size check from the weighing script.", "It changed scripts/weigh.mjs, which wasn't agreed to.")
        tried(.kept, 741, "Served the hero picture as AVIF in three sizes.", "Better than the best so far.")
        tried(.failed, nil, "Split the checkout into its own bundle.", "The measuring command failed: exit status 1")
        tried(.dropped, 803, "Inlined the icon font.", "Worse than the best so far.")
        tried(.kept, 702, "Dropped two unused weights of the text font.", "Better than the best so far.")
        run.spend = ExperimentSpend(attempts: 7, seconds: 1500, dollars: 2.41)
        run.state = .stopped
        run.note = "Stopped."
        return run
    }

    /// `ago`: how many seconds before the picture's own clock the last dream was. The clock
    /// isn't the Mac's, so "Last dream 1 second ago" doesn't depend on how long drawing took.
    private static func dream(_ project: DreamProject, report: DreamReport? = worked, open: UUID? = nil, ago: TimeInterval = 1) -> some View {
        DreamPage(project: project, report: report, projects: ["/work/other"], now: lastDream.addingTimeInterval(ago), thinker: .sonnet, act: .init(), open: open)
    }

    private static let lastDream = Date(timeIntervalSince1970: 1_798_600_000)

    private static let calm: DreamProject = {
        var project = dreamt
        project.root = DreamScope.everywhere
        project.ideas = Array(project.ideas.filter { $0.state == .accepted }.prefix(1))
        return project
    }()

    private static let worked = DreamReport(
        sessions: 31,
        stats: [DreamReport.Stat(kind: .waiting, now: 50_400, before: 73_000), DreamReport.Stat(kind: .corrected, now: 0.12, before: 0.19),
                DreamReport.Stat(kind: .allowed, now: 41, before: 40), DreamReport.Stat(kind: .undone, now: 9, before: 5)],
        days: [3, 5, 0, 0, 8, 4, 6, 2, 9, 0, 1, 5, 7, 3, 4, 0, 0, 6, 2, 3, 1, 4, 0, 2, 1, 0, 2, 1],
        habits: [
            DreamMoment(id: "", kind: .redoing, text: "You stopped an agent, or had its work put back, 9 times in two weeks.", times: 9, date: Date(), examples: ["Stopped after: I'll rewrite the cart from scratch"], key: "redoing"),
            DreamMoment(id: "", kind: .approving, text: "npm test", times: 17, date: Date(), projects: ["acme-shop"], key: "npm test"),
            DreamMoment(id: "", kind: .routine, text: "“run all the tests”, then “commit and push it”, then “open a pull request”", times: 9, date: Date(), projects: ["acme-shop"], key: "r"),
        ])

    private static let dreamt: DreamProject = {
        let date = Date(timeIntervalSince1970: 1_798_000_000)
        func said(_ text: String, _ kind: DreamMoment.Kind = .correction, times: Int = 1) -> DreamMoment {
            DreamMoment(id: text, kind: kind, text: text, times: times, date: date)
        }
        func taken(_ kind: DreamIdea.Kind, _ title: String, _ proof: DreamProof, again: [DreamMoment] = []) -> DreamIdea {
            DreamIdea(kind: kind, title: title, why: "", name: "a", text: "Prices are stored in cents. Divide by 100 only when showing one.", moments: [said("cents, not dollars")],
                      state: .accepted, accepted: date.addingTimeInterval(Double(proof.sinceSessions)), proof: proof, again: again)
        }
        var project = DreamProject(root: "/work/acme-shop", nightlySince: date)
        project.dreams = [DreamRecord(date: lastDream, sessions: 14, moments: 9, ideas: 3, thinker: "Claude Sonnet", dollars: 0.03)]
        project.ideas = [
            taken(.rule, "Run the type check before saying it's done", DreamProof(before: 6, beforeSessions: 14, since: 0, sinceSessions: 11)),
            taken(.habit, "Start a new session after about twenty messages", DreamProof(before: 21, beforeSessions: 18, since: 4, sinceSessions: 9)),
            taken(.memory, "Prices are stored in cents", DreamProof(before: 4, beforeSessions: 14, since: 3, sinceSessions: 8), again: [said("that's dollars again, it's cents")]),
            taken(.skill, "Write release notes from merged pull requests", DreamProof(before: 5, beforeSessions: 14, since: 0, sinceSessions: 2)),
            DreamIdea(kind: .task, title: "Let the morning run do your tests, commit and pull request", why: "You asked for these three in the same order in 9 sessions, nearly always first thing.", name: "a",
                      text: "Run all the tests. If they pass, commit what's there and open a pull request.", moments: [said("“run all the tests”, then “commit and push it”", .routine, times: 9)], tool: .scheduled, found: date),
            DreamIdea(kind: .habit, title: "Look at a rule for npm test", why: "You allowed it by hand 17 times in two weeks, and never said no.", name: "b", text: "Open Flight Rules and decide whether npm test should run without asking.",
                      moments: [said("npm test", .approving, times: 17)], tool: .flightRules, found: date),
            DreamIdea(kind: .memory, title: "Use pnpm, not npm", why: "You corrected this three times in two weeks.", name: "use-pnpm",
                      text: "This project uses pnpm. Never run npm install: it writes a second lockfile, and the deploy then fails.",
                      moments: [said("No, always use pnpm here"), said("you used npm again, the lockfile is broken"), said("npm install", .failing, times: 5)], found: date),
        ]
        return project
    }()

    private static func ask(_ call: [String: Any]) -> ProtocolAsk {
        ProtocolAsk(id: 1, call: call, options: [["optionId": "y", "kind": "allow_once"], ["optionId": "n", "kind": "reject_once"]])
    }

    /// The view at `width`, as tall as it wants to be, on the app's background, at 2x.
    static func png(_ component: Component) -> Data? {
        let content = component.view.padding(12).frame(width: component.width).background(Tellurion.ink)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: .darkAqua)
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return nil }
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        image.size = size
        host.cacheDisplay(in: host.bounds, to: image)
        return image.representation(using: .png, properties: [:])
    }
}

@MainActor
struct ComponentPicturesTests {
    /// A picture is the same whatever was drawn before it: one with code text, drawn first
    /// and again after the Settings page (which loads the app's font), is the same picture.
    @Test func aPictureDoesNotDependOnWhatWasDrawnBefore() throws {
        func picture(_ name: String) throws -> Data {
            let component = try #require(ComponentPictures.all.first { $0.name == name })
            return try #require(ComponentPictures.png(component))
        }
        let first = try picture("ask-command")
        _ = try picture("settings-darkside-on")
        #expect(try picture("ask-command") == first)
        #expect(Tellurion.fontRegistered)
    }

    /// Writes the pictures when `TELLURION_PICTURES` names a folder; otherwise only checks
    /// that every component draws something.
    @Test func everyComponentDraws() throws {
        let folder = ProcessInfo.processInfo.environment["TELLURION_PICTURES"]
        let only = ProcessInfo.processInfo.environment["TELLURION_PICTURES_ONLY"] ?? ""
        // What `all` does, said here too: no picture is drawn before the font is there.
        Tellurion.registerFonts()
        if let folder { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        #expect(Set(ComponentPictures.all.map(\.name)).count == ComponentPictures.all.count)
        for component in ComponentPictures.all where only.isEmpty || component.name.contains(only) {
            let data = try #require(ComponentPictures.png(component), "\(component.name) drew nothing")
            #expect(data.count > 500)
            if let folder { try data.write(to: URL(fileURLWithPath: folder + "/" + component.name + ".png")) }
        }
    }
}
