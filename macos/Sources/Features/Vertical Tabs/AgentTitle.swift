#if os(macOS)
import Foundation
import SwiftUI

/// Terminal titles as the chrome uses them.
///
/// Agents animate a spinner at the front of their title, up to ten times a second. The sidebar
/// shows who is working with a spinner of its own, so those frames say nothing new, and each
/// one it took for a change laid the whole window out again.
enum AgentTitle {
    /// `title` without the spinner frame or status mark an agent put in front of it. Only a
    /// known mark followed by a space goes: any other title comes back as it is.
    static func steady(_ title: String) -> String {
        guard let mark = title.first, isMark(mark) else { return title }
        let rest = title.dropFirst()
        guard rest.first == " " else { return title }
        let name = rest.drop { $0 == " " }
        return name.isEmpty ? title : String(name)
    }

    private static func isMark(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        // Braille patterns (Codex's spinner, Claude Code's while it works), or one of the marks
        // Claude Code and others turn through.
        return (0x2800...0x28FF).contains(scalar.value) || marks.contains(scalar)
    }

    private static let marks = Set("✳✢✶✻✽✺✹◐◓◑◒◴◷◶◵".unicodeScalars)
}

/// How long ago something started ("12s", "4m", "1h 5m"), kept current by itself: every second
/// in the first minute, every minute after that, and never while its window can't be seen.
struct ElapsedText: View {
    let since: Date
    @Environment(\.tellurionOnScreen) private var onScreen

    var body: some View {
        TimelineView(Ticks(since: since, running: onScreen)) { context in
            Text(Self.text(since: since, now: context.date))
        }
    }

    static func text(since date: Date, now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "\(max(1, seconds))s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }

    /// The moments the text changes.
    struct Ticks: TimelineSchedule {
        let since: Date
        let running: Bool

        func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
            guard running else { return AnySequence([start]) }
            return AnySequence(sequence(first: start) { Self.next(after: $0, since: since) })
        }

        /// A little past the full second or minute, so that rounding can't land before it and
        /// give the same text (or the same moment) twice.
        static func next(after date: Date, since: Date) -> Date {
            let age = max(0, date.timeIntervalSince(since))
            let step: TimeInterval = age < 59 ? 1 : 60
            return since.addingTimeInterval((age / step).rounded(.down) * step + step + 0.02)
        }
    }
}
#endif
