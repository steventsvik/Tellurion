import Foundation
import Testing
@testable import Ghostty

/// The tools panel keeps its groups in one column, fits the screen it's on, and finds a tool
/// by what's typed.
struct ToolsPanelTests {
    @Test func theWholeListFitsALaptop() {
        // Every tool on: 5, 5, 1 and 3.
        let height = ToolsPanelSize.height([5, 5, 1, 3], screen: 900)
        #expect(height == 14 * ToolsPanelSize.row + 4 * ToolsPanelSize.heading + 14 + ToolsPanelSize.search)
        #expect(height < 900 * 0.82)
    }

    @Test func aLongListStopsShortOfTheScreenAndScrolls() {
        #expect(ToolsPanelSize.height([26, 4, 4], screen: 900) == 738)
        // A very small screen still shows a usable panel; with no screen known, a safe guess.
        #expect(ToolsPanelSize.height([26, 4, 4], screen: 200) == 260)
        #expect(ToolsPanelSize.height([26, 4, 4], screen: nil) == 656)
        // Nothing found still leaves room to say so.
        #expect(ToolsPanelSize.height([], screen: 900) == 60 + ToolsPanelSize.search)
    }

    /// Nothing that left the list is lost: each is on the rail, or opens from Settings.
    @Test func everyFeatureTakenOffTheListHasAPlace() {
        let onTheSidebar = Set(SidebarPage.allCases.flatMap(\.features))
        for feature: TellurionFeature in [.missionControl, .orchestrator, .races, .nightShift, .scheduled, .inbox, .review, .journal, .activity,
                                          .sessionSearch, .pentest, .dreams, .localModels, .modelLab, .experiments, .studio, .proofs] {
            #expect(onTheSidebar.contains(feature))
        }
        for feature: TellurionFeature in [.flightRules, .budgets, .phone] { #expect(feature.settingsWindow != nil) }
    }

    /// The page is called Teams everywhere; people who knew it as Orchestrator still find it.
    @Test func aBoardsTeamsPageIsFoundByItsOldName() {
        #expect(SidebarPage.orchestrator.title == "Teams")
        for query in ["teams", "Orchestrator", "manager"] {
            #expect(ToolsPanelSize.matches(ToolsPanelSize.words(query), title: SidebarPage.orchestrator.title,
                                           detail: BoardOrchestratorsPage.summary, group: "Sidebar"))
        }
    }

    @Test func whatWasAskedForByNameComesFirst() {
        #expect(ToolsPanelSize.first({ $0.hasPrefix("a") }, of: ["localhost", "agents", "checks", "activity"]) == ["agents", "activity", "localhost", "checks"])
    }

    @Test func aToolIsFoundByItsNameWhatItDoesOrItsGroup() {
        func found(_ query: String) -> Bool {
            ToolsPanelSize.matches(ToolsPanelSize.words(query), title: "Night shift",
                                   detail: "A list of tasks, worked through while you're away", group: "Run agents")
        }
        #expect(found("night"))
        #expect(found("SHIFT night"))
        #expect(found("tasks away"))
        #expect(found("run agents"))
        #expect(!found("night budget"))
        #expect(ToolsPanelSize.words("  ").isEmpty)
    }

    @Test func capitalsAccentsAndSpacesDontMatter() {
        #expect(ToolsPanelSize.words(" \tRÉVIEW\u{A0} Pane ") == ["review", "pane"])
        #expect(ToolsPanelSize.matches(["cafe"], title: "Café", detail: "", group: ""))
        #expect(TellurionFeature.matching("  NÍGHT\tshift ").contains(.nightShift))
    }
}
