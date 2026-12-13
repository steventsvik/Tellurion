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
    }

    @Test func aPageIsFoundByItsNameAndAnUnknownOneIsGeneral() {
        #expect(SettingsPage(id: "models") == .features(.models))
        #expect(SettingsPage(id: "look") == .look)
        #expect(SettingsPage(id: "nothing") == .general)
    }

    @Test func findingAFeatureLooksAtNamesAndDescriptions() {
        #expect(TellurionFeature.matching("night").contains(.nightShift))
        #expect(TellurionFeature.matching("tailscale") == [.phone])
        #expect(TellurionFeature.matching("worktree cap").contains(.nightShift))
        #expect(TellurionFeature.matching("   ").isEmpty)
        #expect(TellurionFeature.matching("zzzz").isEmpty)
    }
}
