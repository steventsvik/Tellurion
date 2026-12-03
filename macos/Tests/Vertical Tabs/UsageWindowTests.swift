import Foundation
import Testing
@testable import Ghostty

/// The usage panel's numbers come from files other programs write. Whatever those hold, a
/// window's percentage and reset time are ones the panel can show.
struct UsageWindowTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A limit as it sits in Codex's session file or Claude's usage report.
    private func parsed(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func anOrdinaryWindowIsReadAsItIs() throws {
        let limit = try parsed(#"{"used_percent":42.5,"resets_at":1800003600}"#)
        let window = try #require(UsageWindow.read(label: "5h", used: limit["used_percent"], resetsAt: limit["resets_at"], now: now))
        #expect(window == UsageWindow(label: "5h", usedPercent: 42.5, resetsAt: Date(timeIntervalSince1970: 1_800_003_600)))
    }

    /// The row's tooltip and the glasses' page turn the percentage into an Int, which stops
    /// the app for a number an Int can't hold.
    @Test func anAbsurdPercentageIsCutDown() throws {
        for text in [#"{"used_percent":1e300}"#, #"{"used_percent":1e19}"#, #"{"used_percent":-1e300}"#] {
            let limit = try parsed(text)
            let window = try #require(UsageWindow.read(label: "5h", used: limit["used_percent"], resetsAt: nil, now: now))
            #expect(window.usedPercent >= 0 && window.usedPercent <= 999)
            #expect(Int(exactly: window.usedPercent.rounded()) != nil)
        }
    }

    @Test func aWindowWithoutARealPercentageIsLeftOut() throws {
        let limit = try parsed(#"{"used_percent":"50","resets_at":1800003600}"#)
        #expect(UsageWindow.read(label: "5h", used: limit["used_percent"], resetsAt: limit["resets_at"], now: now) == nil)
        #expect(UsageWindow.read(label: "5h", used: nil, resetsAt: limit["resets_at"], now: now) == nil)
        #expect(UsageWindow.read(label: "5h", used: Double.nan, resetsAt: nil, now: now) == nil)
        #expect(UsageWindow.read(label: "5h", used: Double.infinity, resetsAt: nil, now: now) == nil)
    }

    /// The minutes until a reset are turned into an Int too, and the glasses are sent the
    /// reset as whole seconds.
    @Test func aResetTimeThatCannotBeOneIsDropped() throws {
        for text in [#"{"used_percent":10,"resets_at":1e300}"#, #"{"used_percent":10,"resets_at":-1e300}"#,
                     #"{"used_percent":10,"resets_at":9223372036854775807}"#, #"{"used_percent":10,"resets_at":"soon"}"#] {
            let limit = try parsed(text)
            let window = try #require(UsageWindow.read(label: "Week", used: limit["used_percent"], resetsAt: limit["resets_at"], now: now))
            #expect(window.usedPercent == 10)
            #expect(window.resetsAt == nil)
        }
    }

    @Test func aResetThatHasPassedIsKept() throws {
        let limit = try parsed(#"{"used_percent":80,"resets_at":1799990000}"#)
        let window = try #require(UsageWindow.read(label: "5h", used: limit["used_percent"], resetsAt: limit["resets_at"], now: now))
        #expect(window.resetsAt == Date(timeIntervalSince1970: 1_799_990_000))
    }

    @Test func aCodexWindowIsNamedForItsLength() {
        #expect(UsageMonitor.codexLabel(minutes: 300) == "5h")
        #expect(UsageMonitor.codexLabel(minutes: 4320) == "3d")
        #expect(UsageMonitor.codexLabel(minutes: 10_080) == "Week")
        #expect(UsageMonitor.codexLabel(minutes: 1e300) == "Week")
        #expect(UsageMonitor.codexLabel(minutes: 0) == "Limit")
        #expect(UsageMonitor.codexLabel(minutes: -1e300) == "Limit")
        #expect(UsageMonitor.codexLabel(minutes: .nan) == "Limit")
    }
}
