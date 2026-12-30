import Foundation
import Testing
@testable import Ghostty

/// "Last dream … ago" on the Dream page: counted from the clock, or from a time it's given.
@MainActor struct DreamAgoTests {
    private let then = Date(timeIntervalSince1970: 1_798_600_000)

    @Test func givenATimeItCountsFromThat() {
        #expect(DreamPage.ago(then, now: then.addingTimeInterval(1)) == "1 second ago")
        #expect(DreamPage.ago(then, now: then.addingTimeInterval(2)) == "2 seconds ago")
        #expect(DreamPage.ago(then, now: then.addingTimeInterval(3 * 3600)) == "3 hours ago")
    }

    @Test func withoutOneItCountsFromTheClock() {
        let anHourAgo = Date().addingTimeInterval(-3600)
        #expect(DreamPage.ago(anHourAgo, now: nil) == anHourAgo.formatted(.relative(presentation: .named)))
        #expect(DreamPage.ago(anHourAgo, now: nil) == "1 hour ago")
    }
}
