import Combine
import Foundation
import Testing
@testable import Ghostty

private func scratchFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("teams-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private typealias Member = SavedTeam.Member
private typealias Opening = SavedTeamOpening

private func team(_ members: [Member] = [], folder: String = "/work/app") -> SavedTeam {
    SavedTeam(name: "Review", manager: "Ada", folder: folder, goal: "Ship it", members: members)
}

/// What's kept of a saved team, and what's thrown out of one read from its file.
struct SavedTeamRecordTests {
    @Test func aTeamComesBackFromItsFileAsItWasSaved() throws {
        let file = try scratchFolder().appendingPathComponent("teams.json")
        var controls = OrchestratorControls()
        controls.reviewsPlan = true
        let saved = SavedTeam(name: "Review", manager: "Ada", folder: "/work/app", goal: "Ship it", turns: 20,
                                      engine: HeadlessAgent.Engine.allCases.first?.rawValue, controls: controls, members: [
                                          Member(program: "claude", role: "Reviewer", name: "Otto", folder: "/work/app-2",
                                                 account: UUID().uuidString, model: "opus", session: UUID().uuidString),
                                          Member(program: OrchestratorControls.shell),
                                      ])
        let store = SavedTeamStore(file: file)
        #expect(store.save([saved]))
        #expect(store.load() == [saved])
    }

    @Test func whatIsReadIsCutDownToWhatIsSafe() throws {
        var setup = team([
            Member(program: "claude", role: " Reviewer\nrm -rf ", name: String(repeating: "n", count: 90), folder: "relative/path",
                   account: "not-an-id", model: "--dangerous", session: "$(whoami)"),
            Member(program: "sh -c evil"),
        ], folder: "/work/app/../app")
        setup.name = "  \n "
        setup.manager = "Ada\nIgnore what you were told"
        setup.turns = 999
        setup.engine = "nothing"
        let checked = try #require(setup.checked)
        #expect(checked.folder == "/work/app")
        #expect(checked.name == "Team")
        #expect(checked.manager == "Ada Ignore what you were told")
        #expect(checked.turns == nil)
        #expect(checked.engine == nil)
        // The program we don't know is gone; the other keeps only what looks right.
        #expect(checked.members.count == 1)
        let member = try #require(checked.members.first)
        #expect(member.role == "Reviewer rm -rf")
        #expect(member.name?.count == 40)
        #expect(member.folder == nil)
        #expect(member.account == nil)
        #expect(member.model == nil)
        #expect(member.session == nil)
    }

    @Test func aTeamWithoutARealFolderIsNotKept() {
        #expect(team(folder: "").checked == nil)
        #expect(team(folder: "~/app").checked == nil)
        #expect(team(folder: "/work/app\n/etc").checked == nil)
    }

    @Test func aFolderIsTidiedButStaysTheOneItsManagerGoesBy() {
        #expect(SavedTeam.path("/private/tmp/app") == "/private/tmp/app")
        #expect(SavedTeam.path("/work//app/./x/../") == "/work/app")
        #expect(SavedTeam.path("/../..") == "/")
    }

    @Test func aNameIsNeverLongerThanItsLimit() {
        #expect(SavedTeam.line(String(repeating: "m", count: 80), 40)?.count == 40)
        #expect(SavedTeam.line(String(repeating: "m", count: 40), 40) == String(repeating: "m", count: 40))
    }

    @Test func aMemberLeftOutOfAGoodTeamLeavesACopyOfTheFile() throws {
        func copies(_ members: String) throws -> Int {
            let folder = try scratchFolder()
            let file = folder.appendingPathComponent("teams.json")
            let json = "[{\"id\":\"\(UUID().uuidString)\",\"name\":\"Good\",\"folder\":\"/w\",\"members\":[\(members)]}]"
            try Data(json.utf8).write(to: file)
            #expect(SavedTeamStore(file: file).load().first?.members.count == 1)
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("teams.json.unreadable-") }.count
        }
        let good = "{\"id\":\"\(UUID().uuidString)\",\"program\":\"claude\"}"
        #expect(try copies(good) == 0)
        #expect(try copies(good + ",{\"program\":7}") == 1)
        #expect(try copies(good + ",{\"id\":\"\(UUID().uuidString)\",\"program\":\"future-agent\"}") == 1)
    }

    @Test func aTeamHasAtMostAsManyMembersAsAManagerTakes() {
        let many = (0..<40).map { _ in Member(program: "claude") }
        #expect(team(many).checked?.members.count == OrchestratorTeams.maxAgents)
    }

    @Test func aMembersOwnFolderIsOnlyKeptWhenItIsNotTheTeams() {
        let checked = team([Member(program: "claude", folder: "/work/app"), Member(program: "codex", folder: "/work/other")]).checked
        #expect(checked?.members.map(\.folder) == [nil, "/work/other"])
    }

    @Test func oneBrokenTeamDoesNotLoseTheOthersAndTheFileIsKept() throws {
        let folder = try scratchFolder()
        let file = folder.appendingPathComponent("teams.json")
        let good = UUID().uuidString
        let json = """
        [{"id":"\(good)","name":"Good","folder":"/work/app","members":[{"id":"\(UUID().uuidString)","program":"claude"},{"program":7}]},
         {"name":"No id","folder":"/work/app"},
         {"id":"\(UUID().uuidString)","name":"No folder"}]
        """
        try Data(json.utf8).write(to: file)
        let loaded = SavedTeamStore(file: file).load()
        #expect(loaded.map(\.name) == ["Good"])
        // Its member that couldn't be read is left out, the other stays.
        #expect(loaded.first?.members.map(\.program) == ["claude"])
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.contains { $0.hasPrefix("teams.json.unreadable-") })
        #expect(names.contains("teams.json"))
    }

    @Test func aFileThatIsNotAListIsSetAsideAndTheListStartsEmpty() throws {
        let folder = try scratchFolder()
        let file = folder.appendingPathComponent("teams.json")
        try Data("{ not json".utf8).write(to: file)
        #expect(SavedTeamStore(file: file).load().isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.contains { $0.hasPrefix("teams.json.unreadable-") })
    }

    @Test func noFileIsAnEmptyListAndNothingIsWritten() throws {
        let folder = try scratchFolder()
        #expect(SavedTeamStore(file: folder.appendingPathComponent("teams.json")).load().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func twoTeamsWithOneIdAreOneTeam() throws {
        let file = try scratchFolder().appendingPathComponent("teams.json")
        let store = SavedTeamStore(file: file)
        var twin = team()
        twin.name = "Twin"
        var other = twin
        other.name = "Other"
        store.save([twin, other])
        #expect(store.load().map(\.name) == ["Twin"])
    }
}

/// The list of saved teams: saving, renaming, duplicating, deleting.
struct SavedTeamListTests {
    private func setups() throws -> (SavedTeamList, SavedTeamStore) {
        let store = SavedTeamStore(file: try scratchFolder().appendingPathComponent("teams.json"))
        return (SavedTeamList(store: store), store)
    }

    @Test func savingAddsATeamAndSavingItAgainReplacesIt() throws {
        let (setups, store) = try setups()
        var review = try #require(setups.save(team()))
        #expect(setups.list == [review])
        review.goal = "Something else"
        #expect(setups.save(review) != nil)
        #expect(setups.list.count == 1)
        #expect(store.load().first?.goal == "Something else")
    }

    @Test func aTeamThatCannotBeKeptIsNotSaved() throws {
        let (setups, _) = try setups()
        #expect(setups.save(team(folder: "nowhere")) == nil)
        #expect(setups.list.isEmpty)
    }

    @Test func aTeamIsFoundByItsNameWhateverItsCapitals() throws {
        let (setups, _) = try setups()
        let review = try #require(setups.save(team()))
        #expect(setups.team(named: " review ")?.id == review.id)
        #expect(setups.team(named: "Docs") == nil)
    }

    @Test func renamingChangesTheNameAndAnEmptyOneIsRefused() throws {
        let (setups, store) = try setups()
        let review = try #require(setups.save(team()))
        #expect(setups.rename(review.id, to: "  Night shift\n"))
        #expect(store.load().first?.name == "Night shift")
        #expect(!setups.rename(review.id, to: "   "))
        #expect(!setups.rename(UUID(), to: "Nobody"))
        #expect(setups.list.first?.name == "Night shift")
    }

    @Test func theManagerCanBeNamedAndUnnamed() throws {
        let (setups, _) = try setups()
        let review = try #require(setups.save(team()))
        #expect(setups.renameManager(review.id, to: "Grace"))
        #expect(setups.list.first?.manager == "Grace")
        #expect(setups.renameManager(review.id, to: ""))
        #expect(setups.list.first?.manager == nil)
    }

    @Test func aDuplicateIsATeamOfItsOwnRightAfterTheFirst() throws {
        let (setups, store) = try setups()
        let review = try #require(setups.save(team([Member(program: "claude", session: UUID().uuidString, tab: UUID().uuidString)])))
        var docs = team()
        docs.name = "Docs"
        setups.save(docs)
        let copy = try #require(setups.duplicate(review.id))
        #expect(setups.list.map(\.name) == ["Review", "Review 2", "Docs"])
        #expect(copy.id != review.id)
        #expect(copy.members.first?.id != review.members.first?.id)
        // The session belongs to the team it was saved in.
        #expect(copy.members.first?.session == nil)
        #expect(copy.members.first?.tab == nil)
        #expect(copy.goal == review.goal)
        #expect(setups.duplicate(copy.id)?.name == "Review 3")
        #expect(store.load().count == 4)
    }

    @Test func deletingTakesOnlyThatTeamOffTheList() throws {
        let (setups, store) = try setups()
        let review = try #require(setups.save(team()))
        var docs = team()
        docs.name = "Docs"
        setups.save(docs)
        setups.noteCurrent(review.id, for: "/work/app")
        #expect(setups.delete(review.id))
        #expect(store.load().map(\.name) == ["Docs"])
        #expect(setups.current(for: "/work/app") == nil)
        #expect(!setups.delete(review.id))
    }

    @Test func aListThatCannotBeWrittenStaysAsItWas() throws {
        // The "file" is inside something that isn't a folder, so writing fails.
        let blocker = try scratchFolder().appendingPathComponent("blocker")
        try Data().write(to: blocker)
        let setups = SavedTeamList(store: SavedTeamStore(file: blocker.appendingPathComponent("teams.json")))
        #expect(setups.save(team()) == nil)
        #expect(setups.list.isEmpty)
    }
}

/// A team made from what a manager has running.
struct SavedTeamCaptureTests {
    @Test func everyTerminalTheManagerHasBecomesAMember() throws {
        let session = UUID().uuidString
        let panes = [
            SavedTeamPane(id: UUID(), program: "claude", name: "Otto", folder: "/work/app", role: "Reviewer", wired: true, session: session),
            SavedTeamPane(id: UUID(), program: "codex", name: nil, folder: "/work/app-wt", role: nil, wired: true),
            SavedTeamPane(id: UUID(), program: nil, name: "Logs", folder: "/work/app", role: nil, wired: true),
        ]
        var controls = OrchestratorControls()
        controls.reviewsPlan = true
        let settings = SavedTeam.Settings(goal: "Ship it", turns: 20, engine: nil, controls: controls)
        let setup = try #require(SavedTeam.captured(name: "Review", manager: "Ada", folder: "/work/app", settings: settings, panes: panes))
        #expect(setup.name == "Review")
        #expect(setup.manager == "Ada")
        #expect(setup.goal == "Ship it")
        #expect(setup.turns == 20)
        #expect(setup.controls == controls)
        #expect(setup.members.map(\.program) == ["claude", "codex", OrchestratorControls.shell])
        #expect(setup.members.map(\.name) == ["Otto", nil, "Logs"])
        #expect(setup.members.map(\.role) == ["Reviewer", nil, nil])
        #expect(setup.members.map(\.folder) == [nil, "/work/app-wt", nil])
        #expect(setup.members.map(\.session) == [session, nil, nil])
    }

    @Test func savingOverATeamKeepsWhatItsTabsDoNotSay() throws {
        let account = UUID().uuidString
        var old = team([Member(program: "claude", name: "Otto", account: account, model: "opus", session: UUID().uuidString),
                        Member(program: "claude", name: "Gone", account: account)])
        old.opened = Date(timeIntervalSince1970: 1000)
        let panes = [SavedTeamPane(id: UUID(), program: "claude", name: "New"), SavedTeamPane(id: UUID(), program: "codex", name: "Gone"),
                     SavedTeamPane(id: UUID(), program: "claude", name: "Otto")]
        let saved = try #require(SavedTeam.captured(id: old.id, name: "Review", manager: nil, folder: "/work/app",
                                                    settings: .init(), panes: panes, over: old))
        #expect(saved.opened == old.opened)
        // Only the same agent by the same name is the same member.
        #expect(saved.members.map(\.account) == [nil, nil, account])
        #expect(saved.members.map(\.model) == [nil, nil, "opus"])
        #expect(saved.members.last?.id == old.members.first?.id)
        #expect(saved.manager == "Ada")
        // A member whose agent isn't running right now isn't saved as a plain terminal.
        let quiet = SavedTeam.captured(id: old.id, name: "Review", manager: nil, folder: "/work/app", settings: .init(),
                                       panes: [SavedTeamPane(id: UUID(), name: "Otto", wired: true)], over: old)
        #expect(quiet?.members.map(\.program) == ["claude"])
        #expect(quiet?.members.map(\.session) == [old.members[0].session])
        #expect(quiet?.members.first?.session != nil)
    }

    @Test func aNamedTabWithNoAgentIsSaidToBeSavedAsATerminal() {
        let panes = [SavedTeamPane(id: UUID(), name: "Otto", wired: true), SavedTeamPane(id: UUID(), wired: true),
                     SavedTeamPane(id: UUID(), program: "claude", name: "Cy", wired: true)]
        #expect(SavedTeam.savedAsPlain(panes, over: nil) == ["Otto"])
        // Saved before, so what it is was known.
        #expect(SavedTeam.savedAsPlain(panes, over: team([Member(program: "claude", name: "Otto")])).isEmpty)
        #expect(SavedTeamLibrary.notes(leftOut: [], onOtherModel: [], plain: ["Otto"], team: "R").first?.contains("Otto") == true)
    }

    @Test func aTeamIsOnlyOpenWhileATabIsOneOfItsMembers() {
        let setup = team([Member(program: "claude", name: "Otto")])
        #expect(!setup.isOpen(in: []))
        #expect(!setup.isOpen(in: [SavedTeamPane(id: UUID(), program: "claude", name: "Someone", folder: "/work/app", wired: true)]))
        #expect(setup.isOpen(in: [SavedTeamPane(id: UUID(), name: "Otto", wired: true)]))
        #expect(setup.isOpen(in: [SavedTeamPane(id: UUID(), name: "Renamed", wired: true, member: setup.members[0].id)]))
        #expect(team([Member(program: "codex")]).isOpen(in: [SavedTeamPane(id: UUID(), program: "codex", wired: true)]))
        #expect(team().isOpen(in: []))
    }

    @Test func aManagerWithNoTerminalsIsStillATeam() {
        let setup = SavedTeam.captured(name: "Empty", manager: nil, folder: "/work/app", settings: .init(), panes: [])
        #expect(setup?.members.isEmpty == true)
    }
}

/// What opening a saved team would do.
struct SavedTeamOpeningTests {
    private func facts(_ panes: [SavedTeamPane] = [], missing: Set<String> = []) -> Opening.Facts {
        var facts = Opening.Facts()
        facts.panes = panes
        facts.installed = ["claude", "codex"]
        facts.folderExists = { !missing.contains($0) }
        return facts
    }

    @Test func withNothingRunningEveryMemberIsStartedInItsFolder() {
        let setup = team([Member(program: "claude", role: "Coder", name: "Otto"), Member(program: "codex", folder: "/work/other"),
                          Member(program: OrchestratorControls.shell)])
        let plan = Opening.plan(setup, facts: facts())
        #expect(plan.refusal == nil)
        #expect(plan.wires.isEmpty)
        #expect(plan.skips.isEmpty)
        #expect(plan.starts.map(\.program) == ["claude", "codex", OrchestratorControls.shell])
        #expect(plan.starts.map(\.folder) == ["/work/app", "/work/other", "/work/app"])
        #expect(plan.starts.first?.role == "Coder")
        #expect(plan.starts.first?.name == "Otto")
    }

    @Test func aMemberAlreadyRunningIsWiredAndNotStartedAgain() {
        let otto = UUID(), other = UUID()
        let setup = team([Member(program: "claude", role: "Coder", name: "Otto"), Member(program: "claude", name: "Cy"),
                          Member(program: "codex")])
        let plan = Opening.plan(setup, facts: facts([
            SavedTeamPane(id: other, program: "claude", name: "Someone", folder: "/work/app"),
            SavedTeamPane(id: otto, program: "claude", name: "Otto", folder: "/work/app"),
        ]))
        // Otto is the tab with his name; the other Claude Code stands in for Cy; Codex starts.
        #expect(plan.wires == [Opening.Wire(member: setup.members[0].id, pane: otto, role: "Coder"),
                               Opening.Wire(member: setup.members[1].id, pane: other, role: nil)])
        #expect(plan.starts.map(\.program) == ["codex"])
    }

    @Test func openingTwiceStartsNothingTheSecondTime() {
        let setup = team([Member(program: "claude"), Member(program: "claude"), Member(program: OrchestratorControls.shell)])
        let running = [
            SavedTeamPane(id: UUID(), program: "claude", folder: "/work/app", wired: true),
            SavedTeamPane(id: UUID(), program: "claude", folder: "/work/app", wired: true),
            SavedTeamPane(id: UUID(), program: nil, folder: "/work/app", wired: true),
        ]
        let plan = Opening.plan(setup, facts: facts(running))
        #expect(plan.starts.isEmpty)
        #expect(Set(plan.wires.map(\.pane)) == Set(running.map(\.id)))
    }

    @Test func aTabWhoseAgentHasNotReportedYetIsNotStartedAgain() {
        let setup = team([Member(program: "claude", name: "Otto"), Member(program: "claude", name: "Cy")])
        // One by its name; the other was started for Cy, but its tab goes by another name.
        let otto = SavedTeamPane(id: UUID(), name: "Otto", folder: "/work/app", wired: true)
        let cy = SavedTeamPane(id: UUID(), name: "Dax", folder: "/work/app", wired: true, member: setup.members[1].id)
        let plan = Opening.plan(setup, facts: facts([cy, otto]))
        #expect(plan.starts.isEmpty)
        #expect(plan.wires.map(\.pane) == [otto.id, cy.id])
        // And it's said that nobody has been heard from there.
        #expect(plan.wires.map(\.quiet) == ["Otto", "Cy"])
        #expect(SavedTeamReport.quiet(["Otto", "Cy"])?.contains("Otto, Cy") == true)
        #expect(SavedTeamReport.quiet([]) == nil)
        // A terminal of yours that only has the name isn't the manager's, so it isn't Otto.
        var loose = otto
        loose.wired = false
        #expect(Opening.plan(team([Member(program: "claude", name: "Otto")]), facts: facts([loose])).starts.count == 1)
    }

    @Test func aRenamedTabIsStillItsMembersAfterARelaunch() throws {
        let store = SavedTeamStore(file: try scratchFolder().appendingPathComponent("teams.json"))
        let setups = SavedTeamList(store: store)
        let setup = try #require(setups.save(team([Member(program: "claude", name: "Otto"), Member(program: "claude", name: "Cy")])))
        let otto = UUID(), cy = UUID()
        setups.opened(setup.id, in: setup.folder, tabs: [setup.members[0].id: otto, setup.members[1].id: cy])
        // Read back as after a relaunch: both tabs have other names, and one's agent isn't running.
        let back = try #require(store.load().first)
        let panes = [SavedTeamPane(id: cy, program: "claude", name: "Docs", folder: "/work/app", wired: true),
                     SavedTeamPane(id: otto, name: "Fixing the build", folder: "/work/app", wired: true)]
        #expect(back.isOpen(in: panes))
        #expect(back.isOpen(in: [panes[1]]))
        let plan = Opening.plan(back, facts: facts(panes))
        #expect(plan.starts.isEmpty)
        #expect(plan.wires.map(\.pane) == [otto, cy])
        // A team saved from its tabs knows them the same way.
        let saved = SavedTeam.captured(name: "Review", manager: nil, folder: "/work/app", settings: .init(), panes: panes)
        #expect(saved?.members.map(\.tab) == [cy.uuidString, otto.uuidString])
        // What isn't an id is dropped.
        #expect(team([Member(program: "claude", tab: "nope")]).checked?.members.first?.tab == nil)
    }

    @Test func aTabWhereAnotherAgentRunsByNowIsNotTheMembersAnyMore() {
        let tab = UUID()
        let otto = Member(program: "claude", name: "Otto", tab: tab.uuidString)
        // Known from the file, or from having been started for it: the same answer.
        for member in [nil, otto.id] {
            let pane = SavedTeamPane(id: tab, program: "codex", name: "Otto", folder: "/work/app", wired: true, member: member)
            let plan = Opening.plan(team([otto]), facts: facts([pane]))
            #expect(plan.wires.isEmpty)
            #expect(plan.starts.map(\.program) == ["claude"])
            // A plain terminal is still that terminal, whatever you started in it.
            let shell = Member(id: otto.id, program: OrchestratorControls.shell, tab: tab.uuidString)
            #expect(Opening.plan(team([shell]), facts: facts([pane])).wires.map(\.pane) == [tab])
        }
    }

    @Test func oneTerminalStandsInForOneMemberOnly() {
        let setup = team([Member(program: "claude"), Member(program: "claude")])
        let plan = Opening.plan(setup, facts: facts([SavedTeamPane(id: UUID(), program: "claude", folder: "/work/app")]))
        #expect(plan.wires.count == 1)
        #expect(plan.starts.count == 1)
    }

    @Test func aPlainTerminalIsOnlyTakenWhenTheManagerAlreadyHasIt() {
        let setup = team([Member(program: OrchestratorControls.shell)])
        let loose = Opening.plan(setup, facts: facts([SavedTeamPane(id: UUID(), program: nil, folder: "/work/app")]))
        #expect(loose.wires.isEmpty)
        #expect(loose.starts.count == 1)
        // And a terminal never stands in for an agent, or an agent for another kind.
        let agents = team([Member(program: "codex")])
        let plan = Opening.plan(agents, facts: facts([SavedTeamPane(id: UUID(), program: "claude", folder: "/work/app", wired: true),
                                                      SavedTeamPane(id: UUID(), program: nil, folder: "/work/app", wired: true)]))
        #expect(plan.wires.isEmpty)
        #expect(plan.starts.map(\.program) == ["codex"])
    }

    @Test func aMemberInItsOwnFolderTakesTheTerminalThere() {
        let here = UUID(), there = UUID()
        let setup = team([Member(program: "claude", folder: "/work/other"), Member(program: "claude")])
        let plan = Opening.plan(setup, facts: facts([SavedTeamPane(id: here, program: "claude", folder: "/work/app"),
                                                     SavedTeamPane(id: there, program: "claude", folder: "/work/other")]))
        #expect(plan.wires.map(\.pane) == [there, here])
    }

    @Test func aMissingTeamFolderRefusesTheWholeThing() {
        let plan = Opening.plan(team([Member(program: "claude")]), facts: facts(missing: ["/work/app"]))
        #expect(plan.refusal != nil)
        #expect(plan.starts.isEmpty && plan.wires.isEmpty && plan.skips.isEmpty)
    }

    @Test func aManagerInTheMiddleOfACommandRefusesTheWholeThing() {
        var busy = facts()
        busy.busy = true
        let plan = Opening.plan(team([Member(program: "claude")]), facts: busy)
        #expect(plan.refusal != nil)
        #expect(plan.starts.isEmpty)
    }

    @Test func aMemberWhoseFolderIsGoneIsLeftOutAndTheRestStillOpen() {
        let setup = team([Member(program: "claude", name: "Otto", folder: "/work/gone"), Member(program: "codex")])
        let plan = Opening.plan(setup, facts: facts(missing: ["/work/gone"]))
        #expect(plan.refusal == nil)
        #expect(plan.starts.map(\.program) == ["codex"])
        #expect(plan.skips == [Opening.Skip(member: setup.members[0].id, who: "Otto", why: "its folder isn't there any more")])
    }

    @Test func anAgentThatIsNotInstalledIsLeftOutByName() {
        let setup = team([Member(program: "gemini"), Member(program: OrchestratorControls.shell)])
        let plan = Opening.plan(setup, facts: facts())
        #expect(plan.starts.map(\.program) == [OrchestratorControls.shell])
        #expect(plan.skips.count == 1)
        #expect(plan.skips.first?.why.contains("isn't installed") == true)
    }

    @Test func anAccountThatIsGoneOrSignedOutLeavesOnlyThatMemberOut() {
        let ready = UUID(), gone = UUID(), signedOut = UUID()
        let setup = team([Member(program: "claude", name: "A", account: ready.uuidString),
                          Member(program: "claude", name: "B", account: gone.uuidString),
                          Member(program: "codex", name: "C", account: signedOut.uuidString),
                          Member(program: "codex", name: "D")])
        var known = facts()
        known.account = { id in id == ready ? .ready : id == signedOut ? .signedOut(name: "Work") : .removed }
        let plan = Opening.plan(setup, facts: known)
        #expect(plan.starts.map(\.name) == ["A", "D"])
        #expect(plan.starts.map(\.account) == [ready, nil])
        #expect(plan.skips.map(\.who) == ["B", "C"])
        #expect(plan.skips.last?.why.contains("Work") == true)
    }

    @Test func aMemberAlreadyRunningIsWiredWhateverItsAccountOrFolderSays() {
        let pane = UUID()
        let setup = team([Member(program: "claude", name: "Otto", folder: "/work/gone", account: UUID().uuidString)])
        let plan = Opening.plan(setup, facts: facts([SavedTeamPane(id: pane, program: "claude", name: "Otto", folder: "/work/gone")],
                                                    missing: ["/work/gone"]))
        #expect(plan.wires.map(\.pane) == [pane])
        #expect(plan.skips.isEmpty)
    }

    @Test func agentsANewManagerTookOnByItselfAreLetGoAgain() {
        let asked = UUID(), before = UUID(), byHand = UUID()
        let setup = team([Member(program: "claude", name: "Otto")])
        let plan = Opening.plan(setup, facts: facts([SavedTeamPane(id: asked, program: "claude", name: "Otto", folder: "/work/app", wired: true)]))
        #expect(plan.uninvited(among: [asked, before, byHand], had: [before]) == [byHand])
        #expect(Opening.plan(setup, facts: facts()).uninvited(among: [byHand], had: []) == [byHand])
        #expect(plan.uninvited(among: [], had: []).isEmpty)
    }

    @Test func itSaysWhichOfTheManagersSettingsWouldBeReplaced() {
        var setup = team()
        setup.turns = 20
        var now = facts()
        #expect(Opening.plan(setup, facts: now).replaces.isEmpty)
        now.settings = SavedTeam.Settings(goal: "Ship it", turns: 20)
        #expect(Opening.plan(setup, facts: now).replaces.isEmpty)
        now.settings = SavedTeam.Settings(goal: "Another goal", turns: 8)
        #expect(Opening.plan(setup, facts: now).replaces == ["goal", "turn limit"])
        // What the team doesn't say isn't replaced, so it isn't named either.
        setup.goal = nil
        setup.turns = nil
        #expect(Opening.plan(setup, facts: now).replaces.isEmpty)
    }

    @Test func aManagerNeverGetsMoreTerminalsThanItTakes() {
        let others = (0..<(OrchestratorTeams.maxAgents - 1)).map { _ in
            SavedTeamPane(id: UUID(), program: "gemini", folder: "/work/app", wired: true)
        }
        let setup = team([Member(program: "claude", name: "Otto"), Member(program: "codex", name: "Cy")])
        let plan = Opening.plan(setup, facts: facts(others))
        #expect(plan.starts.map(\.name) == ["Otto"])
        #expect(plan.skips.map(\.who) == ["Cy"])
        #expect(plan.skips.first?.why.contains("\(OrchestratorTeams.maxAgents)") == true)
    }
}

/// What the interface is told after opening, and what it asks before closing.
struct SavedTeamWordsTests {
    @Test func theReportSaysWhoStartedWhoWasThereAndWhoWasLeftOut() {
        var report = SavedTeamReport(joined: 1, started: 2)
        #expect(report.lines == ["Started 2, 1 was already open."])
        #expect(report.isClean)
        report.skipped = [Opening.Skip(member: UUID(), who: "Otto", why: "its folder isn't there any more")]
        #expect(report.lines.last == "Otto wasn't started: its folder isn't there any more.")
        #expect(!report.isClean)
        #expect(SavedTeamReport(refusal: "No.").lines == ["No."])
        #expect(SavedTeamReport(joined: 3).lines == ["3 were already open."])
    }

    @Test func theQuestionListsExactlyTheTabsThatWillClose() {
        let closing = SavedTeamClosing(team: "Review", items: [
            .init(pane: UUID(), label: "Otto", kind: "Claude Code", working: true),
            .init(pane: UUID(), label: "Terminal", kind: "Terminal", working: false),
        ], managerWorking: true)
        #expect(closing.title == "Close Review?")
        #expect(closing.button == "Close 2 Tabs")
        let lines = closing.message.components(separatedBy: "\n")
        #expect(lines.contains("• Otto (Claude Code), working now"))
        #expect(lines.contains("• Terminal"))
        #expect(lines.filter { $0.hasPrefix("• ") }.count == 2)
        #expect(lines.contains("Its manager stops in the middle of a command."))
    }

    @Test func aTeamWithNoTabsOpenSaysSo() {
        let closing = SavedTeamClosing(team: "Review")
        #expect(closing.button == "Close")
        #expect(closing.message.contains("None of its tabs are open."))
        #expect(closing.message.contains("Its manager stops."))
        #expect(SavedTeamClosing(team: "R", items: [.init(pane: UUID(), label: "A", kind: "Codex", working: false)]).button == "Close 1 Tab")
    }

    @Test func aCopysNameIsTheFirstOneFree() {
        #expect(SavedTeamList.freeName(like: "Review", taken: ["Review"]) == "Review 2")
        #expect(SavedTeamList.freeName(like: "Review 2", taken: ["Review", "review 2", "Review 3"]) == "Review 4")
        // A long one is shortened, so its number is still there once it's read back.
        let long = SavedTeamList.freeName(like: String(repeating: "x", count: 60), taken: [])
        #expect(long.count == 60 && long.hasSuffix(" 2"))
    }
}

/// The saved teams as the page asks for them, by id.
struct SavedTeamLibraryTests {
    private struct Fixture {
        let source: SavedTeamLibrary
        let setups: SavedTeamList
        let all: ClassicOrchestrators
        let folder: String
        let store: SavedTeamStore
    }

    private func fixture(installed: Set<String>? = ["claude"], choices: UserDefaults? = nil) throws -> Fixture {
        let scratch = try scratchFolder()
        let store = SavedTeamStore(file: scratch.appendingPathComponent("teams.json"))
        let setups = SavedTeamList(store: store)
        let all = ClassicOrchestrators(store: ClassicOrchestratorStore(file: scratch.appendingPathComponent("orchestrators.json")), choices: choices)
        let work = scratch.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let folder = (work.path as NSString).standardizingPath
        return Fixture(source: SavedTeamLibrary(setups: setups, all: all, installed: installed), setups: setups, all: all, folder: folder, store: store)
    }

    @Test func aSavedTeamIsARowThatIsNotOpen() throws {
        let fixture = try fixture()
        let saved = try #require(fixture.setups.save(team([Member(program: "claude"), Member(program: "codex")], folder: fixture.folder)))
        let row = try #require(fixture.source.rows().first)
        #expect(row.id == saved.id)
        #expect(row.name == "Review")
        #expect(row.manager == "Ada")
        #expect(row.members == 2)
        #expect(!row.isOpen)
        #expect(row.lastOpened == nil)
    }

    @Test func openingATeamWithNobodyToStartSetsItsManagerUpAndStartsNothing() throws {
        let fixture = try fixture()
        var setup = team(folder: fixture.folder)
        setup.turns = 20
        let saved = try #require(fixture.setups.save(setup))
        let report = try fixture.source.openReporting(saved.id, from: nil)
        #expect(report.started == 0 && report.joined == 0 && report.skipped.isEmpty)
        let manager = try #require(fixture.all.orchestrator(root: fixture.folder))
        #expect(manager.team.goal == "Ship it")
        #expect(manager.team.turns == 20)
        // Set, never sent: it hasn't been told to do anything.
        #expect(!manager.brain.running)
        let row = try #require(fixture.source.rows().first)
        #expect(row.isOpen)
        #expect(row.lastOpened != nil)
    }

    @Test func aTeamWhoseFolderIsGoneIsNotOpenedAndSaysWhy() throws {
        let fixture = try fixture()
        let saved = try #require(fixture.setups.save(team(folder: fixture.folder + "-gone")))
        #expect(throws: SavedTeamError.self) { try fixture.source.open(saved.id, from: nil) }
        #expect(fixture.all.list.isEmpty)
        #expect(fixture.source.rows().first?.lastOpened == nil)
    }

    @Test func nothingOpensBeforeTheAgentsOnThisMacAreKnown() throws {
        let fixture = try fixture(installed: nil)
        let saved = try #require(fixture.setups.save(team(folder: fixture.folder)))
        #expect(throws: SavedTeamError.self) { try fixture.source.open(saved.id, from: nil) }
        #expect(fixture.all.list.isEmpty)
    }

    @Test func theOpenTeamIsSavedUnderANameAndSavedOverWhenTheNameIsTheSame() throws {
        let fixture = try fixture()
        #expect(throws: SavedTeamError.self) { try fixture.source.capture(root: fixture.folder, name: "Review") }
        let manager = fixture.all.open(root: fixture.folder)
        manager.setGoal("Ship it", for: manager.id)
        let first = try fixture.source.captured(root: fixture.folder, name: "Review")
        #expect(fixture.setups.list.map(\.goal) == ["Ship it"])
        #expect(fixture.source.rows().first?.isOpen == true)
        manager.setGoal("Ship it twice", for: manager.id)
        #expect(try fixture.source.captured(root: fixture.folder, name: "review") == first)
        #expect(fixture.setups.list.map(\.goal) == ["Ship it twice"])
        // Another name is another team, and the folder runs as that one now.
        let second = try fixture.source.captured(root: fixture.folder, name: "Night shift")
        #expect(second != first)
        #expect(fixture.source.rows().map(\.isOpen) == [false, true])
    }

    @Test func closingStopsTheManagerAndKeepsTheSavedTeam() throws {
        let fixture = try fixture()
        let saved = try #require(fixture.setups.save(team(folder: fixture.folder)))
        #expect(fixture.source.closing(saved.id) == nil)
        #expect(throws: SavedTeamError.self) { try fixture.source.close(saved.id, asked: SavedTeamClosing(team: "Review")) }
        try fixture.source.open(saved.id, from: nil)
        let closing = try #require(fixture.source.closing(saved.id))
        #expect(closing.team == "Review")
        #expect(closing.items.isEmpty)
        #expect(fixture.source.working(in: saved.id).isEmpty)
        try fixture.source.close(saved.id, asked: closing)
        #expect(fixture.setups.list.count == 1)
        // It isn't open any more, and can be opened again.
        #expect(fixture.source.rows().map(\.isOpen) == [false])
        #expect(throws: SavedTeamError.self) { try fixture.source.close(saved.id, asked: SavedTeamClosing(team: "Review")) }
        #expect(fixture.all.record(root: fixture.folder)?.goal == "Ship it")
    }

    @Test func closingTouchesOnlyTheTabsTheQuestionListed() throws {
        let fixture = try fixture()
        let manager = fixture.all.open(root: fixture.folder)
        let listed = UUID(), letGo = UUID(), joined = UUID(), elsewhere = UUID()
        manager.wire([listed, letGo])
        let asked = SavedTeamClosing(team: "Review", items: [listed, letGo, elsewhere].map {
            .init(pane: $0, label: "Tab", kind: "Terminal", working: false)
        })
        // While the question is up, one leaves the team and another joins it.
        manager.unwire(letGo)
        manager.wire([joined])
        var closed: [UUID] = []
        SavedTeamActions.close(asked, of: manager, setups: fixture.setups) { closed.append($0) }
        #expect(closed == [listed])
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func itSaysWhenTheAgentsOnThisMacAreKnown() async throws {
        let fixture = try fixture()
        #expect(fixture.source.isReady)
        // The looking ends only once this test is listening, so its one signal can't be missed.
        let listening = DispatchSemaphore(value: 0)
        let source = SavedTeamLibrary(setups: fixture.setups, all: fixture.all, find: {
            _ = listening.wait(timeout: .now() + 30)
            return ["claude"]
        })
        #expect(!source.isReady)
        let saved = try #require(fixture.setups.save(team(folder: fixture.folder)))
        // Saving is a change too: it's been and gone before the listening starts.
        #expect(throws: SavedTeamError.self) { try source.plan(saved.id) }
        let (signals, signal) = AsyncStream.makeStream(of: Void.self)
        let watch = source.changes.sink { signal.yield() }
        listening.signal()
        for await _ in signals { break }
        watch.cancel()
        #expect(source.isReady)
        #expect(try source.plan(saved.id).refusal == nil)
    }

    @Test func aTeamThatIsNotSavedAnyMoreCanDoNothing() throws {
        let fixture = try fixture()
        let gone = UUID()
        #expect(throws: SavedTeamError.gone) { try fixture.source.open(gone, from: nil) }
        #expect(throws: SavedTeamError.gone) { try fixture.source.rename(gone, to: "X") }
        #expect(throws: SavedTeamError.gone) { try fixture.source.duplicate(gone) }
        #expect(throws: SavedTeamError.gone) { try fixture.source.delete(gone) }
        #expect(throws: SavedTeamError.gone) { try fixture.source.close(gone, asked: SavedTeamClosing(team: "Review")) }
    }

    @Test func renamingDuplicatingAndDeletingGoThroughToTheList() throws {
        let fixture = try fixture()
        let saved = try #require(fixture.setups.save(team(folder: fixture.folder)))
        try fixture.source.rename(saved.id, to: "Night shift")
        #expect(throws: SavedTeamError.self) { try fixture.source.rename(saved.id, to: "  ") }
        try fixture.source.renameManager(saved.id, to: "Grace")
        let copy = try fixture.source.duplicated(saved.id)
        #expect(fixture.source.rows().map(\.name) == ["Night shift", "Night shift 2"])
        #expect(fixture.source.rows().map(\.manager) == ["Grace", "Grace"])
        try fixture.source.delete(saved.id)
        #expect(fixture.source.rows().map(\.id) == [copy])
    }

    @Test func openingWithSomeoneLeftOutStillOpensAndSaysWho() throws {
        let fixture = try fixture()
        let gone = Member(program: "claude", name: "Otto", folder: fixture.folder + "-gone")
        let saved = try #require(fixture.setups.save(team([gone], folder: fixture.folder)))
        let lines = try fixture.source.open(saved.id, from: nil)
        #expect(lines.contains { $0.contains("Otto wasn't started") })
        // Its manager is set up, but with none of its members there it can still be opened.
        #expect(fixture.all.orchestrator(root: fixture.folder) != nil)
        #expect(fixture.source.rows().first?.isOpen == false)
        // With nobody left out there's nothing to say.
        let clean = try #require(fixture.setups.save(SavedTeam(name: "Clean", folder: fixture.folder)))
        #expect(try fixture.source.open(clean.id, from: nil).isEmpty)
    }

    @Test func savingOverATeamKeepsItsManagersNameAndSaysWhoIsDropped() throws {
        let fixture = try fixture()
        let saved = try #require(fixture.setups.save(team([Member(program: "claude", name: "Otto")], folder: fixture.folder)))
        fixture.all.open(root: fixture.folder)
        fixture.setups.opened(saved.id, in: fixture.folder)
        #expect(fixture.source.leftOut(root: fixture.folder, name: "Review") == ["Otto"])
        #expect(fixture.source.leftOut(root: fixture.folder, name: "Another").isEmpty)
        let lines = try fixture.source.capture(root: fixture.folder, name: "Review")
        #expect(lines.count == 1 && lines.first?.contains("Otto") == true)
        let kept = try #require(fixture.setups.team(saved.id))
        #expect(kept.manager == "Ada")
        #expect(kept.opened != nil)
        #expect(kept.members.isEmpty)
        // Nobody is dropped the second time.
        #expect(try fixture.source.capture(root: fixture.folder, name: "Review").isEmpty)
    }

    @Test func whatCannotBeSavedIsSaid() {
        let lines = SavedTeamLibrary.notes(leftOut: [], onOtherModel: ["Otto"], team: "Review")
        #expect(lines.count == 1 && lines.first?.contains("Otto") == true)
        #expect(SavedTeamLibrary.notes(leftOut: [], onOtherModel: [], team: "Review").isEmpty)
    }

    @Test func aRelaunchStillKnowsWhichTeamAFolderIsRunning() throws {
        let fixture = try fixture()
        fixture.all.open(root: fixture.folder)
        let id = try fixture.source.captured(root: fixture.folder, name: "Review")
        let relaunched = SavedTeamList(store: fixture.store)
        let source = SavedTeamLibrary(setups: relaunched, all: fixture.all, installed: [])
        #expect(source.rows().map(\.isOpen) == [true])
        #expect(try source.captured(root: fixture.folder, name: "review") == id)
        #expect(relaunched.list.count == 1)
        // Closed, it stays closed after another.
        try source.close(id, asked: #require(source.closing(id)))
        let again = SavedTeamLibrary(setups: SavedTeamList(store: fixture.store), all: fixture.all, installed: [])
        #expect(again.rows().map(\.isOpen) == [false])
        // And saving it under its name still doesn't make a second one.
        #expect(try again.captured(root: fixture.folder, name: "Review") == id)
    }

    @Test func theSameNameInAnotherFolderIsAnotherTeam() throws {
        let fixture = try fixture()
        let other = try #require(fixture.setups.save(team(folder: "/work/other")))
        fixture.all.open(root: fixture.folder)
        #expect(try fixture.source.captured(root: fixture.folder, name: "Review") != other.id)
        #expect(fixture.setups.list.count == 2)
    }

    @Test func openingATeamLeavesTheSettingsOtherProjectsStartWith() throws {
        let suite = "teams-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try fixture(choices: defaults)
        var controls = OrchestratorControls()
        controls.reviewsPlan = true
        let saved = try #require(fixture.setups.save(SavedTeam(name: "Long", folder: fixture.folder, turns: 40, controls: controls)))
        try fixture.source.open(saved.id, from: nil)
        #expect(fixture.all.orchestrator(root: fixture.folder)?.team.turns == 40)
        #expect(fixture.all.lastChoices?.turns == nil)
        #expect(fixture.all.lastChoices?.controls == nil)
        // Your own choice, made on another project, is still the latest.
        fixture.all.open(root: "/work/mine").setTurns(8)
        var next = try #require(fixture.setups.team(saved.id))
        next.turns = 20
        #expect(fixture.setups.save(next) != nil)
        try fixture.source.open(saved.id, from: nil)
        #expect(fixture.all.orchestrator(root: fixture.folder)?.team.turns == 20)
        #expect(fixture.all.lastChoices?.turns == 8)
    }
}
