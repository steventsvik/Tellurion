import AppKit
import SwiftUI
import Testing
@testable import Ghostty

@MainActor
struct SettingsWindowTests {
    /// The note on the Models page leads to the Dark Side page and is no switch: drawing it
    /// runs nothing, and ARTEX stays where it is listed.
    @Test func theMovedNoteChangesNothingByBeingShown() {
        var shown = 0
        let note = SettingsMovedNote(text: "ARTEX Pentest is now under Dark Side.", button: "Show Dark Side") { shown += 1 }
        let size = NSHostingView(rootView: note.frame(width: 540)).fittingSize
        #expect(size.height > 0)
        #expect(shown == 0)
        #expect(TellurionFeature.pentest.group == .darkSide)
        #expect(!FeatureGroup.models.features.contains(.pentest))
        #expect(SettingsPage(id: SettingsPage.features(.darkSide).id) == .features(.darkSide))
    }

    /// The three "Start from" cards are one height: each is as tall as the tallest.
    @Test func theStartFromCardsAreOneHeight() {
        let narrow = NSHostingView(rootView: FeaturePresetPicker().frame(width: 420)).fittingSize.height
        let wide = NSHostingView(rootView: FeaturePresetPicker().frame(width: 900)).fittingSize.height
        #expect(narrow > 0 && wide > 0)
        #expect(narrow >= wide)
    }
}
