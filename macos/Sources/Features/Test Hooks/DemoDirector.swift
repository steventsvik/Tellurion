#if os(macOS)
import AppKit
import CoreImage
import IOSurface

#if TELLURION_TEST_HOOKS
/// Test-only: `TELLURION_DEMO=<file>` plays a timed script against the first window so
/// a demo can be screen-recorded without UI scripting. Each line is
/// `<seconds since launch> <action> [args]`; `#` starts a comment. Tabs are 1-based.
///
///     frame <x> <y> <w> <h>   main window frame in points, y from the top of the screen
///     frame visible           main window fills the screen above the Dock
///     tab <n>                 select tab n
///     type <n> <text>         type text plus Enter into tab n
///     send <n> <text>         type text into tab n
///     key <n> enter|up|down   press a key in tab n
///     editor <n> / editorhide <n>
///     palette <n>             toggle the command palette in tab n
///     jump <n>                toggle the jump box in tab n
///     inbox <n>               the Inbox window, filled with sample items for tab n's project
///     inboxopen               the Inbox window as it is, asking gh (and Linear's stand-in, if set)
///     inboxlist <name>        the Inbox window's list: needsYou, mine or all
///     inboxstart <number>     start a task for the inbox's item with that number, in a plain terminal
///     agent <n> <character> <purpose>   a standing agent in tab n's project, run at once in a plain terminal
///     reviewpane <n>          toggle the Review pane in tab n
///     simpane <n>             toggle the Simulator pane in tab n
///     panecomment <n> <text>  comment on the first added line of tab n's reviewed changes
///     setupallow              allow the project setup command that is waiting in the sidebar
///     pick <k>                answer the first waiting question with its k-th answer
///     agents <n>              the Agents window, on tab n's project's first agent
///     agentchat [name]        goes to a standing agent's chat, starting it if there is none
///     agentworker <n> <title> tab n's session under the first agent, as a session it started
///     agentpropose <when>|<prompt>  the first agent proposes an automation ("weekdays 09:00|Check CI")
///     agentnew                the Agents page, on the form for a new agent
///     agentimport <folder>    the Agents page, on the import plan for the Hermes agent in that folder
///     studio open|render|spin|<words>  the newest Creation Studio project: open it, draw it, or ask it for something
///     journal                 the Journal window
///     schedule <n> <name>     a scheduled task in tab n's project, run at once in a plain terminal
///     scheduled <n>           the Scheduled Tasks window, for tab n's project
///     controlallow <n>        let agents start sessions in tab n's project, as the sheet's "Always" does
///     beside <n> <m>          bring tab m's focused session beside tab n's
///     mission | localhost | review | activity
///     close <window id>       close a tool window (mission-control, activity, ...)
///     race <n> <task>         race one Claude and one Codex in tab n's folder
///     mark <label>            append "<label> <unix time>" to TELLURION_DEMO_MARKS
///     editorat <n> <folder>   open tab n's code editor on a folder
///     js <n> <script>         run JavaScript in tab n's code editor
///     background              open the Background window
///     visualfix <n> [url]     open Visual Fix from tab n, optionally on a URL
///     answer <n> allow|deny   answer tab n's permission prompt, as its sidebar buttons do
///     restorelast <n>         ask to undo tab n's last agent turn
///     checks <n>              open the Checks window on tab n's project
///     checkset <n> <command>  save a check command for tab n's project
///     budgets | scoreboard | worktrees | search
///     budget <n> <dollars>    give tab n's agent a budget
///     orch <n>                open the Orchestrator window for tab n's project (making its orchestrator)
///     orchwire <n>            wire tab n's focused pane to its project's orchestrator
///     orchcanned <n> <reply JSON>   that orchestrator's next turn answers this instead of running its engine
///     orchcmd <n> <text>      send that orchestrator a command
///     orchlive <n> <text>     that orchestrator shows a turn in progress with this reasoning
///     orchmodel <n> <model>   the model that orchestrator thinks with, on the engine it has
///     orchplan <n> on|off     whether its commands start with a plan to approve
///     orchapprove <n> [steps JSON]  approve its waiting plan, as it is or as these steps
///     orchdismiss <n> | orchstop <n> | orchresume <n>
///     orchstate <n>           log where it stands: status, turn, plan, cost
///     updateprepare           write what an update's restart would bring back
///     toolspanel <n> <file>   draw tab n's Tools panel into a PNG, without opening it
///     decepticon <action> […] what the Decepticon window's buttons do: open, install, form,
///                             launch, stoprun, stop, home, console, doctor, engage, go, state, shot
///     lab <teach|blank> [size]  set the Model Lab up without opening it: what's on this Mac, the way to train, a blank model's size
///     labtext <path>          give the lab a file or folder of text to read
///     page <name> [part]      shows one of the rail's pages over the terminal (`inbox`, `history sessions`, …); `page none` closes it
///     artex <action> […]      what the ARTEX Pentest window's buttons do (see `ArtexPentestTestHooks.swift`)
///     labshot <page> <file>   draw one of the lab's pages (model, examples, train, result) into a PNG
///     snap <folder>           draw every visible window into <folder>/<title>.png
///     film <seconds> <folder> film the app's own windows as the screen shows them, 60 frames a
///                             second, into <folder>/f-<milliseconds>.jpg (see `DemoFilm`)
///     scroll <n> <points>     scroll tab n as a trackpad would, by that many points (positive
///                             shows earlier lines); `scroll <n> <steps> wheel` turns a mouse
///                             wheel that many steps instead
///     shot <n> <file>         write the frame tab n's terminal last drew, as a PNG
///
/// With `TELLURION_DEMO_BACKGROUND=1` the script leaves the app where it is instead of
/// bringing it to the front before every line, for tests that run behind other work.
@MainActor
enum DemoDirector {
    private static var started = false

    static func startIfRequested(from controller: TerminalController) {
        guard !started, let path = TestHooks.value("TELLURION_DEMO"),
              let script = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        started = true
        let marks = TestHooks.value("TELLURION_DEMO_MARKS")
        for raw in script.split(separator: "\n") {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
                .trimmingCharacters(in: .whitespaces)
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let time = Double(parts[0]) else { continue }
            let command = parts[1]
            DispatchQueue.main.asyncAfter(deadline: .now() + time) {
                MainActor.assumeIsolated { run(command, in: controller, marks: marks) }
            }
        }
    }

    /// Appends a line to the test log (`TELLURION_TEST_LOG`), where a test run reads it.
    nonisolated static func note(_ line: @autoclosure () -> String) {
        guard TestHooks.log != nil else { return }
        TestHooks.note("[demo] \(line())")
    }

    private static func tab(_ n: String, of controller: TerminalController) -> TerminalController? {
        guard let window = controller.window, let index = Int(n) else { return nil }
        let windows = window.tabGroup?.windows ?? [window]
        guard index >= 1, index <= windows.count else { return nil }
        return windows[index - 1].windowController as? TerminalController
    }

    /// The orchestrator of a tab's project, made if it has none.
    private static func orchestrator(of tab: TerminalController) -> ClassicOrchestrator? {
        guard TellurionSettings.isOn(.orchestrator) else { return nil }
        return ClassicOrchestrators.shared.open(root: ClassicOrchestrators.shared.root(for: tab), from: tab)
    }

    private static func run(_ command: String, in controller: TerminalController, marks: String?) {
        let words = command.split(separator: " ", maxSplits: 2).map(String.init)
        let action = words[0]
        let arg = words.count > 1 ? words[1] : ""
        let rest = words.count > 2 ? words[2] : ""
        let target = tab(arg, of: controller)

        // Keep the demo in front even if something else took focus.
        if !TestHooks.flag("TELLURION_DEMO_BACKGROUND") { NSApp.activate(ignoringOtherApps: true) }

        switch action {
        case "frame" where arg == "visible":
            if let screen = controller.window?.screen ?? NSScreen.main {
                controller.window?.setFrame(screen.visibleFrame, display: true)
            }
        case "frame":
            let n = command.split(separator: " ").dropFirst().compactMap { Double($0) }
            guard n.count == 4, let screen = controller.window?.screen ?? NSScreen.main else { return }
            let top = screen.frame.maxY
            controller.window?.setFrame(NSRect(x: n[0], y: top - n[1] - n[3], width: n[2], height: n[3]), display: true)
        case "tab":
            if let target { VerticalTabsActions.select(target) }
        case "fullscreen":
            controller.window?.tabGroup?.selectedWindow?.toggleFullScreen(nil)
        case "tabstate":
            for window in controller.window?.tabGroup?.windows ?? [] {
                note("tabstate \(arg) \(window.title) \(Int(window.frame.width))x\(Int(window.frame.height)) full=\(window.styleMask.contains(.fullScreen))"
                     + " visible=\(window.isVisible) selected=\(window.tabGroup?.selectedWindow === window)")
            }
        case "type", "send":
            guard let model = target?.focusedSurface?.surfaceModel else { return }
            model.sendText(rest)
            if action == "type" {
                model.sendKeyEvent(.init(key: .enter, action: .press, text: "\r"))
                model.sendKeyEvent(.init(key: .enter, action: .release))
            }
        case "key":
            guard let model = target?.focusedSurface?.surfaceModel else { return }
            let key: Ghostty.Input.Key = rest == "up" ? .arrowUp : rest == "down" ? .arrowDown : .enter
            model.sendKeyEvent(.init(key: key, action: .press, text: key == .enter ? "\r" : nil))
            model.sendKeyEvent(.init(key: key, action: .release))
        case "editor":
            EditorPanel.shared.show(from: target)
        case "editorat":
            EditorPanel.shared.show(from: target, folder: rest)
        case "js":
            guard let target else { return }
            EditorPanel.shared.session(for: target).webView.evaluateJavaScript(rest)
        case "background":
            HousekeepingWindow.show()
        case "answer":
            if let surface = target?.focusedSurface {
                let sent = AgentPermissions.answer(rest == "deny" ? .deny : .allow, on: surface)
                note("answer \(rest) sent=\(sent)")
            }
        case "restorelast":
            if let surface = target?.focusedSurface, let turn = TurnCheckpoints.shared.lastTurn(for: surface) {
                note("restorelast: checkpoint “\(turn.title)” tree \(turn.tree.prefix(8))")
                TurnCheckpoints.shared.confirmAndRestore(turn, on: surface)
            } else {
                note("restorelast: no checkpoint (target \(target == nil ? "missing" : "ok"))")
            }
        case "visualfix":
            VisualFixPanel.shared.show(from: target, url: rest.isEmpty ? nil : URL(string: rest))
        case "editorhide":
            EditorPanel.shared.hide(returningFocusTo: target)
        case "beside":
            if let other = tab(rest, of: controller), let surface = other.focusedSurface {
                target?.openBeside(surface)
                note("beside: tab now has \(target?.surfaceTree.count ?? 0) sessions")
            }
        case "inbox":
            if let folder = target?.focusedSurface?.pwd {
                IssueInbox.shared.testFill(root: LocalhostProject(folder: folder).root)
                IssueInboxWindow.show()
            }
        case "inboxstart":
            if let item = IssueInbox.shared.items.first(where: { String($0.number) == arg }) {
                IssueInbox.shared.start(item, agent: "terminal", in: IssueInbox.openProjects().first)
            }
        case "inboxopen":
            IssueInboxWindow.show()
        case "inboxlist":
            if let list = InboxList(rawValue: arg) { IssueInbox.shared.list = list }
        case "agent":
            if let folder = target?.focusedSurface?.pwd {
                let words = rest.split(separator: " ", maxSplits: 1).map(String.init)
                let character = AgentCharacter(rawValue: words.first ?? "") ?? .scout
                ScheduledTasks.shared.testRun(name: character.name, prompt: "Look at the last CI run and fix what failed.", folder: folder,
                                              character: character.rawValue, purpose: words.count > 1 ? words[1] : "Watches CI")
            }
        case "reviewpane":
            if let target { ReviewPane.shared.toggle(target) }
        case "setupallow":
            if let ask = ProjectSetupApprovals.shared.pending.first { ProjectSetupApprovals.shared.answer(ask, allow: true) }
        case "panecomment":
            if let surface = target?.focusedSurface, let item = ReviewInbox.shared.item(for: surface), let file = item.files.first,
               let line = file.hunks.flatMap(\.lines).first(where: { $0.kind == .added }) {
                ReviewInbox.shared.addComment(rest, on: line, file: file, in: item)
            } else {
                note("panecomment: nothing in Review for that tab")
            }
        case "simpane":
            if let target { SimulatorPane.shared.toggle(target) }
        case "pick":
            if let question = AgentControl.shared.questions.first, let index = Int(arg), question.options.indices.contains(index - 1) {
                AgentControl.shared.answer(question, with: question.options[index - 1])
            }
        case "journal":
            JournalWindow.show()
        case "look":
            // `look <project> <icon> <color>`: what its header's menu would set.
            let words = rest.split(separator: " ").map(String.init)
            if let group = VerticalTabsProjects.shared.groups.values.first(where: { $0.name.lowercased() == arg.lowercased() }) {
                ProjectLooks.shared.setIcon(words.first, for: group.id)
                ProjectLooks.shared.setTint(words.dropFirst().first.flatMap(ProjectLooks.Tint.init(rawValue:)), for: group.id)
            }
            note("look \(arg) \(ProjectLooks.shared.looks.count)")
        case "settings":
            TellurionSettingsWindow.show(page: arg)
        case "agentchat":
            if let agent = ScheduledTasks.shared.tasks.first(where: { $0.isAgent && (arg.isEmpty || $0.name.lowercased() == arg.lowercased()) }) {
                ScheduledTasks.shared.chat(agent.id)
            }
        case "studio":
            // `studio kind <kind>`: the newest project of that kind. `studio open`: the newest project. `studio side`, `studio render|spin|blend`, or words to send it.
            let studio = Studio.shared
            studio.start()
            if arg == "kind" {
                studio.open = studio.projects.first { $0.kind.rawValue == rest }?.id
                return
            }
            guard let id = studio.open ?? studio.projects.first?.id else { return }
            studio.open = id
            let words = [arg, rest].filter { !$0.isEmpty }.joined(separator: " ")
            guard let project = studio.project(id), words != "open" else { return }
            if let mode = ["render": StudioBlender.Mode.final, "spin": .spin, "blend": .blend][words] {
                if let asset = studio.shown(in: project) { studio.draw(asset, in: id, mode: mode) }
            } else if words == "film" { studio.film(id) } else if words == "scan" { studio.scan(id, detail: .preview) } else { studio.send(words, to: id) }
        case "agentsay":
            // The first agent's chat in the window, with the rest of the line said to it.
            ScheduledTasks.shared.testPane(say: [arg, rest].filter { !$0.isEmpty }.joined(separator: " "))
        case "agentworker":
            // Tab n's session as a worker of the first agent, as if that agent had started it.
            if let agent = ScheduledTasks.shared.tasks.first(where: \.isAgent), let surface = target?.focusedSurface {
                ScheduledTasks.shared.addWorker(surface, title: StandingAgents.workerTitle(rest, agent: "claude"), of: agent.id)
            }
        case "agentpropose":
            // As if the first agent had asked for it in its chat.
            let parts = rest.isEmpty ? [arg] : (arg + " " + rest).components(separatedBy: "|")
            if let agent = ScheduledTasks.shared.tasks.first(where: \.isAgent), parts.count == 2,
               let trigger = AutomationProposal.trigger(from: parts[0]) {
                ScheduledTasks.shared.propose(AutomationProposal(agent: agent.id, prompt: parts[1], trigger: trigger))
            }
        case "agentnew":
            StandingAgentsWindow.show(folder: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                NotificationCenter.default.post(name: StandingAgentsWindow.creating, object: nil)
            }
        case "agentimport":
            // The import plan for the agent in a Hermes folder made for the test.
            if let found = AgentImports.hermes(in: URL(fileURLWithPath: arg)).first {
                StandingAgentsWindow.show(folder: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    NotificationCenter.default.post(name: StandingAgentsWindow.importing, object: found)
                }
            }
        case "agents":
            StandingAgentsWindow.show(folder: target?.focusedSurface?.pwd, agent: ScheduledTasks.shared.tasks.first(where: \.isAgent)?.id)
        case "schedule":
            if let folder = target?.focusedSurface?.pwd {
                ScheduledTasks.shared.testRun(name: rest.isEmpty ? "Scheduled" : rest, prompt: "Check the dependencies.", folder: folder)
            }
        case "runagain":
            // The first task's next run, as its clock would start it.
            if let task = ScheduledTasks.shared.tasks.first { ScheduledTasks.shared.runNow(task.id) }
        case "scheduled":
            ScheduledWindow.show(folder: target?.focusedSurface?.pwd)
        case "controlallow":
            if let folder = target?.focusedSurface?.pwd { AgentControl.shared.testApprove(folder) }
        case "jump":
            target?.toggleJump(nil)
        case "palette":
            target?.toggleCommandPalette(nil)
        case "mission":
            MissionControl.show()
        case "localhost":
            LocalhostManager.show()
        case "review":
            ReviewInbox.show()
        case "activity":
            ActivityDashboard.show()
        case "close":
            AgentToolWindows.close(id: arg)
        case "race":
            guard let target, let folder = target.focusedSurface?.pwd else { return }
            AgentRaces.shared.start(task: rest, folder: folder, counts: [.claude: 1, .codex: 1],
                                    includeChanges: true, from: target) { result in
                if case .success(let race) = result { AgentRaces.show(race, from: target) }
            }
        case "checks":
            ProjectChecksWindow.show(folder: target?.focusedSurface?.pwd)
        case "checkset":
            guard let folder = target?.focusedSurface?.pwd, let root = AgentTools.repoRoot(of: folder) else { return }
            _ = ProjectChecks.shared.save(ProjectCheck(command: rest), for: root)
        case "budgets":
            BudgetsWindow.show()
        case "budget":
            guard let surface = target?.focusedSurface, let dollars = Double(rest) else { return }
            AgentBudgets.shared.setBudget(AgentBudget(dollars: dollars), for: surface)
        case "scoreboard":
            AgentRaceScores.showScoreboard()
        case "worktrees":
            AgentWorktreesWindow.show()
        case "search":
            SessionSearch.show(folder: target?.focusedSurface?.pwd)
        case "orch":
            let shown = target.flatMap { orchestrator(of: $0) }
            ClassicOrchestrators.show(from: target)
            note("orch \(shown.map { "\($0.projectName) wired=\($0.team.members.count)" } ?? "no project")")
        case "orchwire":
            guard let target, let surface = target.focusedSurface, let orchestrator = orchestrator(of: target) else { return }
            orchestrator.wire([surface.id])
            note("orchwire \(orchestrator.paneLabel(surface.id)) wired=\(orchestrator.team.members.count)")
        case "orchcanned":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            guard let reply = try? JSONDecoder().decode(OrchestratorReply.self, from: Data(rest.utf8)) else {
                note("orch bad reply")
                return
            }
            orchestrator.brain.canned.append(reply)
        case "orchlive":
            // `orchlive <n> <text>`: that orchestrator shows a turn in progress with this reasoning.
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            orchestrator.brain.showLive(rest)
        case "orchcmd":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            orchestrator.command(rest)
            note("orchcmd \(orchestrator.status.line)")
        case "orchmodel":
            guard let target, let orchestrator = orchestrator(of: target), let engine = orchestrator.brain.engine else {
                note("orchmodel: no engine yet")
                return
            }
            orchestrator.setControls { $0.setModel(rest, for: engine) }
            note("orchmodel \(engine.rawValue) \(orchestrator.team.controls?.model(for: engine) ?? "usual")")
        case "orchplan":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            orchestrator.setControls { $0.reviewsPlan = rest == "on" ? true : nil }
            note("orchplan \(orchestrator.team.controls?.reviewsPlan == true ? "on" : "off")")
        case "orchapprove":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            let edited = rest.isEmpty ? nil : try? JSONDecoder().decode([OrchestratorPlan.Step].self, from: Data(rest.utf8))
            guard let steps = edited ?? orchestrator.brain.proposed else {
                note("orchapprove: no plan waiting")
                return
            }
            orchestrator.brain.approvePlan(steps)
            note("orchapprove \(orchestrator.status.line)")
        case "orchdismiss":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            orchestrator.brain.dismissPlan()
            note("orchdismiss \(orchestrator.status.line)")
        case "orchstop":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            orchestrator.brain.stop()
            note("orchstop \(orchestrator.status.line)")
        case "orchresume":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            note("orchresume canResume=\(orchestrator.brain.canResume)")
            orchestrator.brain.resume()
        case "orchstate":
            guard let target, let orchestrator = orchestrator(of: target) else { return }
            let brain = orchestrator.brain
            let run = brain.record
            let spends = (run?.spends ?? []).map { "t\($0.turn) \($0.name) \($0.tokens)tok \($0.dollars.map(OrchestratorRun.money) ?? "unpriced")" }
            note("orchstate \"\(orchestrator.status.line)\" running=\(brain.running) busy=\(brain.busy) turn=\(brain.turn) "
                 + "ending=\(brain.ending.map { "\($0)" } ?? "none") canResume=\(brain.canResume) wired=\(orchestrator.team.members.count) "
                 + "proposed=\(brain.proposed.map { OrchestratorPlan.text($0).replacingOccurrences(of: "\n", with: " | ") } ?? "none") "
                 + "plan=\(brain.plan.map { OrchestratorPlan.text($0).replacingOccurrences(of: "\n", with: " | ") } ?? "none") "
                 + "summary=\"\(run.map(OrchestratorTimeline.summary) ?? "no run")\" spends=\(spends) run=\(run?.id.uuidString ?? "none")")
        case "toolspanel":
            guard let target else { return }
            note("toolspanel \(ToolsPanelSnapshot.write(owner: target, to: rest, search: TestHooks.value("TELLURION_TEST_SEARCH") ?? "") ? "written" : "failed")")
        case "toolsbuttons":
            guard let target else { return }
            note("toolsbuttons \(ToolsPanelSnapshot.writeButtons(owner: target, to: rest) ? "written" : "failed")")
        case "decepticon":
            DecepticonWorkspace.shared.demo(arg, String(command.dropFirst("decepticon \(arg)".count)).trimmingCharacters(in: .whitespaces))
        case "lab":
            let lab = ModelLab.shared
            lab.open()
            lab.way = arg == "blank" ? .scratch : .adapter
            if let size = LabSize(rawValue: rest) { lab.size = size }
            if lab.chosen == nil { lab.chosen = lab.models.first?.folder }
            note("lab way=\(lab.way.rawValue) size=\(lab.blankSize.rawValue) models=\(lab.models.count) chosen=\(lab.model?.name ?? "none")")
        case "labtext":
            ModelLab.shared.importText([URL(fileURLWithPath: String(command.dropFirst("labtext ".count)).trimmingCharacters(in: .whitespaces))])
        case "labshot":
            guard let page = ModelLab.Page(rawValue: arg), !rest.isEmpty else { return }
            let lab = ModelLab.shared
            note("labshot \(arg) \(LabSnapshot.write(page: page, to: rest) ? "written" : "failed") cannotStart=\(lab.cannotStart ?? "nothing") "
                 + "steps=\(lab.settings.steps) tokens=\(lab.dataset.readingTokens) note=\(lab.importNote ?? "")")
        case "artex":
            ArtexPentestModel.shared.demo(arg, String(command.dropFirst("artex \(arg)".count)).trimmingCharacters(in: .whitespaces))
        case "page":
            // A page over the terminal; anything that isn't a page's name goes back to it.
            if let page = SidebarPage(rawValue: arg) {
                SidebarPages.shared.open(page, section: rest.isEmpty ? nil : rest, over: controller.window)
            } else {
                SidebarPages.shared.close()
            }
            note("page \(SidebarPages.shared.page?.rawValue ?? "none")")
        case "updateprepare":
            ResumeAfterUpdate.prepare()
            note("updateprepare \(ResumeAfterUpdate.entries().map { "\($0.kind.rawValue):\($0.value.prefix(8))" })")
        case "film":
            DemoFilm.start(seconds: Double(arg) ?? 0, folder: rest)
        case "snap":
            for (index, window) in NSApp.windows.enumerated() where window.isVisible {
                guard let view = window.contentView?.superview ?? window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let name = window.title.isEmpty ? "window" : window.title.filter { $0.isLetter || $0.isNumber }
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: arg).appendingPathComponent("\(index)-\(name).png"))
            }
        case "scroll":
            // The event goes straight to the terminal's own handler, so this is the path a
            // real trackpad or wheel takes, without moving the pointer or needing focus.
            guard let surface = target?.focusedSurface else { return }
            let parts = rest.split(separator: " ")
            guard let amount = parts.first.flatMap({ Double($0) }) else { return }
            let wheel = parts.dropFirst().first == "wheel"
            if let bar = surface.scrollbar {
                note("scroll before row=\(bar.offset) of=\(bar.total) rows=\(bar.len)")
            }
            guard let event = CGEvent(
                scrollWheelEvent2Source: nil, units: wheel ? .line : .pixel,
                wheelCount: 1, wheel1: Int32(amount.rounded()), wheel2: 0, wheel3: 0
            ), let scroll = NSEvent(cgEvent: event) else { return }
            note("scroll \(wheel ? "wheel" : "trackpad") dy=\(scroll.scrollingDeltaY) precise=\(scroll.hasPreciseScrollingDeltas)")
            surface.scrollWheel(with: scroll)
        case "shot":
            // The terminal draws into an IOSurface that its layer shows as is, so this is the
            // exact frame, whether or not the window is on screen.
            guard let surface = target?.focusedSurface, let contents = surface.layer?.contents,
                  CFGetTypeID(contents as CFTypeRef) == IOSurfaceGetTypeID() else {
                note("shot: no frame")
                return
            }
            // swiftlint:disable:next force_cast
            let image = CIImage(ioSurface: contents as! IOSurfaceRef)
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            try? CIContext().writePNGRepresentation(
                of: image, to: URL(fileURLWithPath: rest), format: .RGBA8, colorSpace: space)
            if let bar = surface.scrollbar {
                note("shot \(rest) row=\(bar.offset) of=\(bar.total) rows=\(bar.len)")
            }
        case "mark":
            guard let marks else { return }
            let old = (try? String(contentsOfFile: marks, encoding: .utf8)) ?? ""
            let line = "\(arg) \(Date().timeIntervalSince1970)\n"
            try? (old + line).write(toFile: marks, atomically: true, encoding: .utf8)
        default:
            break
        }
    }
}
#else
/// Release builds have no demo director. Its notes, left at points a recording may want to
/// line up with, are dropped without building the message.
enum DemoDirector {
    static func note(_ line: @autoclosure () -> String) {}
}
#endif
#endif
