import Foundation
import SwiftUI
import Testing
@testable import Ghostty

/// Titles without an agent's spinner, and the times beside them that keep themselves current.
struct AgentTitleTests {
    @Test(arguments: ["⠋ Review the parser", "⠐ Review the parser", "✳ Review the parser", "✻  Review the parser"])
    func theSpinnerGoes(title: String) {
        #expect(AgentTitle.steady(title) == "Review the parser")
    }

    /// Anything that isn't a known mark and a space is the title's own.
    @Test(arguments: ["", "~/code", "/tmp", "…/deep/folder", "vim main.swift", "⠋", "⠋ ", "⠋braille", "🔔 Done", "(base) ~", "* list", "[1/3] build"])
    func otherTitlesStayAsTheyAre(title: String) {
        #expect(AgentTitle.steady(title) == title)
    }

    @Test(arguments: [(0.0, "1s"), (12, "12s"), (59, "59s"), (60, "1m"), (3599, "59m"), (3900, "1h 5m")])
    func elapsedReadsShort(age: TimeInterval, text: String) {
        let since = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(ElapsedText.text(since: since, now: since.addingTimeInterval(age)) == text)
    }

    /// Every tick changes the text, up to a minute by seconds and then by minutes.
    @Test func itTicksOnlyWhenTheTextChanges() {
        for offset in [0, 0.3, 0.999] {
            let since = Date(timeIntervalSinceReferenceDate: 788_000_000 + offset)
            let ticks = ElapsedText.Ticks(since: since, running: true).entries(from: since.addingTimeInterval(1), mode: .normal)
            let texts = ticks.prefix(70).map { ElapsedText.text(since: since, now: $0) }
            #expect(Set(texts).count == 70)
            #expect(texts[0] == "1s" && texts[58] == "59s" && texts[59] == "1m" && texts[69] == "11m")
        }
    }

    @Test func outOfSightItDoesNotTick() {
        let now = Date()
        #expect(Array(ElapsedText.Ticks(since: now, running: false).entries(from: now, mode: .normal)) == [now])
    }
}
