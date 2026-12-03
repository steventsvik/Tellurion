#if os(macOS)
import Foundation

/// Numbers taken from files other programs write: agents' transcripts and their usage
/// reports. Such a file can hold any number at all, and Swift stops the whole app when a
/// sum overflows or when a Double too large for an Int is converted to one. So every figure
/// read from one of those files goes through here: an absurd one is cut down or left out,
/// and the app keeps running with every session in it.
enum FileNumber {
    /// More tokens or lines than one figure in a file can honestly report.
    static let most = 1_000_000_000_000
    /// Where a running total stops growing. A few of these still add up inside an Int.
    static let mostTotal = 1_000_000_000_000_000_000

    /// A count read from a file: zero when it isn't a whole number, never below zero and
    /// never above `most`.
    static func count(_ value: Any?) -> Int {
        min(max(value as? Int ?? 0, 0), most)
    }

    /// Adds to a running total without ever overflowing: a total stops at `mostTotal`.
    static func sum(_ a: Int, _ b: Int) -> Int {
        min(min(max(a, 0), mostTotal) + min(max(b, 0), mostTotal), mostTotal)
    }

    /// A Double as a whole number, for showing: zero when it isn't a number, and kept
    /// between zero and `mostTotal`.
    static func whole(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        return value >= Double(mostTotal) ? mostTotal : Int(value)
    }

    /// How much of a limit is used, in percent: nil when it isn't a number. A limit can be
    /// run past, so this goes above 100, but not without end.
    static func percent(_ value: Any?) -> Double? {
        guard let percent = value as? Double, percent.isFinite else { return nil }
        return min(max(percent, 0), 999)
    }

    /// A time in seconds since 1970, as usage reports give it: nil when it isn't a number,
    /// is before 1970, or is more than a year after `now`, which no limit's reset or report is.
    static func date(_ value: Any?, now: Date = Date()) -> Date? {
        guard let seconds = value as? Double, seconds.isFinite, seconds >= 0,
              seconds <= now.timeIntervalSince1970 + 366 * 86_400 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
#endif
