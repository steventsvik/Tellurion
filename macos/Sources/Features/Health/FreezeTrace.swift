#if os(macOS)
import CoreGraphics
import Foundation

/// What the app was doing while its main thread didn't answer.
///
/// A stall's length alone says nothing about its cause, and by the time anyone looks the app
/// answers again. So while one is still going, macOS's own `sample` looks at the app for a
/// second, and what each thread was in the middle of is kept in the health folder, beside
/// how busy the main thread and the Mac were. Nothing runs until there is a stall.
///
/// A trace holds the names of functions and of the libraries they're in. The parts of a
/// sample that hold paths are left out.
enum FreezeTrace {
    /// How many traces are kept, and how much of one: the main thread comes first.
    static let kept = 20
    static let limit = 400_000

    /// The numbers beside a trace.
    struct Conditions: Equatable {
        /// How long the main thread had been silent when the look began.
        var waited: TimeInterval
        /// The share of that time it was running, 0 to 1. Nil when it couldn't be read.
        var busy: Double?
        /// Programs wanting a processor, for each processor: above 1 the Mac was full.
        var load: Double?
    }

    /// In a sentence, what the numbers point to.
    static func reading(busy: Double?, load: Double?) -> String {
        guard let busy else { return "unknown" }
        if busy >= 0.6 { return "the main thread was busy with work of its own" }
        if let load, load >= 1.5 { return "the Mac was full, so the main thread may not have got a turn" }
        return busy >= 0.25 ? "the main thread was partly busy and partly waiting" : "the main thread was waiting for something"
    }

    /// Looks at this app for a second. Blocks for a few: never on the main thread, nor on the
    /// queue that times the stall. Nil when there was nothing to read.
    static func take(_ conditions: Conditions, version: String) -> String? {
        let raw = FileManager.default.temporaryDirectory.appendingPathComponent("tellurion-freeze-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: raw) }
        let sample = Process()
        sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sample.arguments = [String(ProcessInfo.processInfo.processIdentifier), "1", "5", "-file", raw.path]
        let result = ProcessRunner.run(sample, timeout: 30)
        guard result.ok, let text = try? String(contentsOf: raw, encoding: .utf8), let calls = calls(in: text) else { return nil }
        return header(conditions, version: version) + calls
    }

    static func header(_ conditions: Conditions, version: String) -> String {
        func percent(_ share: Double?) -> String { share.map { "\(Int(($0 * 100).rounded()))%" } ?? "unknown" }
        return """
        Tellurion \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        The main thread had not answered for \(String(format: "%.1f", conditions.waited)) s when this was taken.
        Main thread running: \(percent(conditions.busy)) of that time. The Mac's load: \(percent(conditions.load)).
        Likely: \(reading(busy: conditions.busy, load: conditions.load)).
        A line that says "??? (in ghostty) load address … + 0x…" is named by ./release.sh symbolicate <version> 0x…


        """
    }

    /// Only the calls of a sample's report. What's around them (where the app is, every
    /// library's path) stays out, and so does the home folder should a name ever hold it.
    static func calls(in report: String, home: String = NSHomeDirectory(), limit: Int = FreezeTrace.limit) -> String? {
        guard let start = report.range(of: "Call graph:"),
              let end = report.range(of: "\nTotal number in stack", range: start.upperBound..<report.endIndex) else { return nil }
        let calls = report[start.lowerBound..<end.lowerBound].prefix(limit)
        guard calls.contains("Thread_") else { return nil }
        return calls.replacingOccurrences(of: home, with: "~") + "\n"
    }

    // MARK: Measuring

    /// How long a thread has been running since it began, in seconds.
    static func cpuTime(of thread: thread_act_t) -> TimeInterval? {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }

    /// The Mac's load over the last minute, for each of its processors.
    static func load() -> Double? {
        var averages = [0.0]
        guard getloadavg(&averages, 1) == 1 else { return nil }
        return averages[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
    }

    /// Whether the main screen is off (the lid is closed, or it slept): macOS runs apps
    /// slowly or not at all then, and there's nobody to see a window that doesn't answer.
    static var screenIsOff: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    /// Seconds the Mac has been awake. Time it sleeps isn't time the app didn't answer.
    static var awake: TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
}
#endif
