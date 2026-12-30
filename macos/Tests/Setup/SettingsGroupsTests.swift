import Foundation
import Testing

@testable import Ghostty

struct SettingsGroupsTests {
    @Test func everyFeatureIsOnOnePageAndNoPageIsEmpty() {
        let listed = FeatureGroup.allCases.flatMap(\.features)
        #expect(listed.count == TellurionFeature.allCases.count)
        #expect(Set(listed) == Set(TellurionFeature.allCases))
        for group in FeatureGroup.allCases { #expect(!group.features.isEmpty) }
        #expect(Set(SettingsPage.all.map(\.id)).count == SettingsPage.all.count)
        #expect(SettingsPage.all.map(\.id) == ["general", "look", "agents", "review", "tools", "memory", "models", "devices", "boards", "darkside"])
        // The two security tools left Review and safety and Models for a page of their own.
        #expect(FeatureGroup.review.features.count == 7 && FeatureGroup.models.features.count == 3)
        #expect(FeatureGroup.darkSide.features.count == 2)
    }

    @Test func aPageIsFoundByItsNameAndAnUnknownOneIsGeneral() {
        #expect(SettingsPage(id: "models") == .features(.models))
        #expect(SettingsPage(id: "look") == .look)
        #expect(SettingsPage(id: "nothing") == .general)
    }

    /// What runs programs, reads your sessions or takes pictures by itself is yours to turn on.
    @Test func theNewWorkshopsStartSwitchedOff() {
        for feature in [TellurionFeature.proof, .experiments, .dreams, .studio, .pentest, .smallJobs] {
            #expect(TellurionSettings.optIn.contains(feature), "\(feature.rawValue)")
        }
        #expect(TellurionPreset.essentials.features.isDisjoint(with: TellurionSettings.optIn))
    }

    // History has its own place at the rail's foot, and a chat is reached from its agent.
    @Test func everyPageIsInTheRailOnce() {
        let listed = SidebarPage.groups.flatMap { $0 }
        #expect(Set(listed) == Set(SidebarPage.allCases).subtracting([.chat, .history]) && listed.count == Set(listed).count)
        for page in SidebarPage.allCases { #expect(!page.features.isEmpty && Set(page.sections.map(\.feature)).isSubset(of: page.features)) }
    }

    @Test func aPageGoesWithItsLastFeature() {
        func leaves(_ page: SidebarPage, _ feature: TellurionFeature, on: Set<TellurionFeature>) -> Bool {
            SidebarPages.leaves(page, without: feature, isOn: on.contains)
        }
        for (page, feature) in [(SidebarPage.dreams, TellurionFeature.dreams), (.studio, .studio), (.experiments, .experiments), (.artex, .pentest), (.chat, .scheduled)] {
            #expect(leaves(page, feature, on: [feature]))
            #expect(!leaves(page, .editor, on: [feature, .editor]))
        }
        // One of two tools gone: the page still has the other.
        #expect(!leaves(.inbox, .review, on: [.inbox, .review]) && leaves(.inbox, .review, on: [.review]))
    }

    @Test func findingAFeatureLooksAtNamesAndDescriptions() {
        #expect(TellurionFeature.matching("night").contains(.nightShift))
        #expect(TellurionFeature.matching("tailscale") == [.phone])
        #expect(TellurionFeature.matching("worktree cap").contains(.nightShift))
        #expect(TellurionFeature.matching("   ").isEmpty)
        #expect(TellurionFeature.matching("zzzz").isEmpty)
    }
}
