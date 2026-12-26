#if os(macOS)
import Darwin
import Foundation

/// What a program writes, cut into lines as it comes. Each byte is looked at once, however
/// many pieces a line comes in, and a line too long to be a message is passed over whole.
struct ProtocolLines {
    let limit: Int
    private var buffer: [UInt8] = []
    /// Where the next line starts, and how far has been searched for its end.
    private var start = 0, searched = 0
    private var skipping = false

    init(limit: Int) { self.limit = limit }

    /// How much is held of a line that isn't finished.
    var held: Int { buffer.count - start }

    mutating func add(_ bytes: some Collection<UInt8>) { buffer.append(contentsOf: bytes) }

    mutating func next() -> Data? {
        while let end = newline() {
            let line = start..<end
            start = end + 1
            searched = start
            if skipping {
                skipping = false
            } else if line.count <= limit {
                return Data(buffer[line])
            }
        }
        if start > 0 { buffer.removeFirst(start) }
        start = 0
        searched = buffer.count
        if buffer.count > limit {
            buffer = []
            searched = 0
            skipping = true
        }
        return nil
    }

    private func newline() -> Int? {
        buffer.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress, searched < bytes.count,
                  let found = memchr(base + searched, 0x0A, bytes.count - searched) else { return nil }
            return UnsafeRawPointer(found) - base
        }
    }
}

/// The program on the other end of one turn: JSON-RPC, one message a line, over its stdin and
/// stdout. `call` waits on the thread it's used from; `answer` and `cancel` work from any, and
/// never wait for the program.
final class ProtocolConnection: @unchecked Sendable {
    struct Failure: LocalizedError, Equatable {
        var code = 0
        var message: String
        var errorDescription: String? { message }

        static let signIn = -32000
    }

    /// The longest line that is read. One longer isn't a message.
    static let lineLimit = HeadlessAgent.lineLimit
    /// How many questions can wait for you at once. One more is turned down.
    static let mostWaiting = 50
    /// How many messages can wait for the program to read them, before it's given up on.
    static let mostUnsent = 1000
    /// How much is remembered of what was said about its calls.
    static let mostRemembered = 32 * 1024 * 1024

    /// A `session/update`, with the session it's about.
    var updated: (_ session: String, _ update: [String: Any]) -> Void = { _, _ in }
    /// Something it wants to do; answer it with `answer`.
    var asked: (ProtocolAsk) -> Void = { _ in }
    /// Called at `quietAt`, on the thread `call` waits on, however little the program says.
    var quiet: () -> Void = {}
    var quietAt: Date?

    private let process = Process()
    /// Whether the program leads a process group of its own, with what it starts in it.
    private let leads: Bool
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    /// Closed when the program is gone, which wakes `read`: a helper it started can hold the
    /// output open for longer.
    private let gone = Pipe()
    private let writer = DispatchQueue(label: "com.steventsvik.ghostty-extreme.agent-protocol", qos: .userInitiated)
    private let lock = NSLock()
    private var lines = ProtocolLines(limit: ProtocolConnection.lineLimit)
    private var chunk = [UInt8](repeating: 0, count: 65_536)
    private var next = 0
    private var finished = false
    private var ended = false
    private var cancelled = false
    private var unsent = 0
    private var session: String?
    /// Requests waiting for you: the agent's own id for each, and its names for yes and no.
    private var waiting: [Int: (id: Any, ask: ProtocolAsk)] = [:]
    private var asks = 0
    private var saidNo = false
    /// Whether you turned something down. Some agents end the turn then.
    var wasRefused: Bool { lock.withLock { saidNo } }
    private var errorTail = Data()
    /// Signalled once everything it complained about has been read.
    private let errorsRead = DispatchSemaphore(value: 0)
    /// What has been said about each call; an update says only what changed.
    private(set) var calls: [String: [String: Any]] = [:]
    private var remembered = 0

    init(tool: String, arguments: [String], folder: String, environment: [String: String]) throws {
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // Writing to one that has quit is an error here, not a signal to the app, and one that
        // doesn't read is waited for only as long as it's wanted.
        let writing = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(writing, F_SETNOSIGPIPE, 1)
        _ = fcntl(writing, F_SETFL, fcntl(writing, F_GETFL) | O_NONBLOCK)
        let gone = gone
        process.terminationHandler = { _ in try? gone.fileHandleForWriting.close() }
        try process.run()
        leads = getpgid(process.processIdentifier) == process.processIdentifier
        let errorsRead = errorsRead
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                errorsRead.signal()
                return
            }
            self?.lock.withLock { self?.errorTail = Data(((self?.errorTail ?? Data()) + chunk).suffix(16_384)) }
        }
    }

    // MARK: Talking

    private func send(_ message: [String: Any]) {
        var message = message
        message["jsonrpc"] = "2.0"
        guard var data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) else { return }
        data.append(0x0A)
        let keepsUp = lock.withLock { () -> Bool in
            unsent += 1
            return unsent <= Self.mostUnsent
        }
        guard keepsUp else { return end() }
        writer.async { [self] in
            write(data)
            lock.withLock { unsent -= 1 }
        }
    }

    private func write(_ data: Data) {
        // Once ended it is closed, and a closed handle has no descriptor to ask for. It is closed
        // on this queue, so not while this writes.
        guard !lock.withLock({ ended }) else { return }
        let descriptor = input.fileHandleForWriting.fileDescriptor
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var sent = 0
            while sent < bytes.count, !lock.withLock({ ended }) {
                let count = Darwin.write(descriptor, base + sent, bytes.count - sent)
                if count > 0 {
                    sent += count
                } else if errno == EAGAIN {
                    var poller = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                    _ = poll(&poller, 1, 250)
                } else if errno != EINTR {
                    return
                }
            }
        }
    }

    /// Asks and waits for the reply, taking in whatever else comes meanwhile. `limit` nil:
    /// as long as it takes.
    func call(_ method: String, _ params: [String: Any], limit: TimeInterval? = 60) throws -> [String: Any] {
        next += 1
        let id = next
        send(["id": id, "method": method, "params": params])
        let deadline = limit.map { Date().addingTimeInterval($0) }
        while true {
            while let line = lines.next() {
                // A turn can take hours on one thread: what each line leaves behind goes with it.
                if let reply = try autoreleasepool(invoking: { try take(line, awaiting: id) }) { return reply }
            }
            if finished { throw Failure(message: complaint ?? "It stopped without an answer.") }
            if let deadline, Date() > deadline { throw Failure(message: "It took too long to start.") }
            if !read(until: deadline) {
                finished = true
                // Its last message may have come without the end of its line.
                lines.add([0x0A])
            }
        }
    }

    /// Takes in one message: the reply to `id` when it is that.
    private func take(_ line: Data, awaiting id: Int) throws -> [String: Any]? {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        if message["method"] != nil {
            receive(message, size: line.count)
            return nil
        }
        guard (message["id"] as? NSNumber)?.intValue == id else { return nil }
        if let error = message["error"] as? [String: Any] { throw Self.failure(error) }
        return message["result"] as? [String: Any] ?? [:]
    }

    private static func failure(_ error: [String: Any]) -> Failure {
        let data = error["data"] as? [String: Any]
        let message = data?["message"] as? String ?? data?["details"] as? String ?? error["data"] as? String ?? error["message"] as? String ?? ""
        let line = ScheduledGitHub.line(CheckOutput.clean(message), limit: 300)
        return Failure(code: (error["code"] as? NSNumber)?.intValue ?? 0, message: line.isEmpty ? "It answered with an error." : line)
    }

    /// The last thing it complained about, for when it stops without a word. Its two outputs
    /// are read apart, so the end of one can be seen before the reason on the other.
    private var complaint: String? {
        // What it said as it quit can still be on its way.
        _ = errorsRead.wait(timeout: .now() + 1)
        let text = lock.withLock { String(decoding: errorTail, as: UTF8.self) }
        return text.split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) }.map { ScheduledGitHub.line(CheckOutput.clean(String($0)), limit: 200) }
    }

    /// Sleeps until there is more, `deadline` or `quietAt`. False: nothing more will come.
    private func read(until deadline: Date?) -> Bool {
        if lock.withLock({ ended }) { return false }
        let wait = [deadline, quietAt].compactMap { $0?.timeIntervalSinceNow }.min()
        var pollers = [output, gone].map { pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        let ready = poll(&pollers, 2, wait.map { Int32((min(max($0, 0), 3600) * 1000).rounded(.up)) } ?? -1)
        if ready < 0 { return errno == EINTR }
        if let quietAt, quietAt <= Date() {
            self.quietAt = nil
            quiet()
        }
        if pollers[0].revents != 0 {
            let count = Darwin.read(pollers[0].fd, &chunk, chunk.count)
            if count > 0 { lines.add(chunk[..<count]) }
            return count > 0 || count < 0 && errno == EINTR
        }
        return pollers[1].revents == 0
    }

    private func receive(_ message: [String: Any], size: Int) {
        let params = message["params"] as? [String: Any] ?? [:]
        let session = params["sessionId"] as? String ?? ""
        switch message["method"] as? String {
        case "session/update":
            guard let update = params["update"] as? [String: Any] else { return }
            if let id = update["toolCallId"] as? String { merge(update, into: id, size: size) }
            updated(session, update)
        case "session/request_permission":
            guard let id = message["id"] else { return }
            let call = params["toolCall"] as? [String: Any] ?? [:]
            if let name = call["toolCallId"] as? String { merge(call, into: name, size: size) }
            let known = (call["toolCallId"] as? String).flatMap { calls[$0] } ?? call
            asks += 1
            let ask = ProtocolAsk(id: asks, call: known, options: params["options"] as? [[String: Any]] ?? [])
            let waits = lock.withLock { () -> Bool in
                guard !cancelled, !ended, waiting.count < Self.mostWaiting else { return false }
                waiting[ask.id] = (id, ask)
                return true
            }
            if waits { asked(ask) } else { reply(id, option: nil) }
        default:
            // Files and terminals are the agent's own to handle: Tellurion offers neither.
            if let id = message["id"] { send(["id": id, "error": ["code": -32601, "message": "Not supported"]]) }
        }
    }

    /// Remembers what was said about a call, but not what the call gave back: only what a
    /// question about it is judged by.
    private func merge(_ update: [String: Any], into id: String, size: Int) {
        var update = update.filter { $0.key != "rawOutput" && !($0.value is NSNull) }
        if let content = update["content"] as? [[String: Any]] {
            let diffs = content.filter { $0["type"] as? String == "diff" }
            update["content"] = diffs.isEmpty ? nil : diffs
        }
        remembered += update["content"] != nil || update["rawInput"] != nil ? size : 500
        // Forgetting is safe: a call nothing is known of is asked about.
        if remembered > Self.mostRemembered || calls.count >= 2000 && calls[id] == nil {
            calls = [:]
            remembered = min(size, Self.mostRemembered)
        }
        // A new call, even under an id that was used before: nothing of the old one is true of it.
        if update["sessionUpdate"] as? String == "tool_call" { calls[id] = nil }
        calls[id, default: [:]].merge(update) { _, new in new }
    }

    private func reply(_ id: Any, option: String?) {
        send(["id": id, "result": ["outcome": option.map { ["outcome": "selected", "optionId": $0] } ?? ["outcome": "cancelled"]]])
    }

    /// Answers what it asked. Nothing happens for one that was answered already.
    func answer(_ ask: Int, allow: Bool) {
        let taken = lock.withLock { () -> (id: Any, ask: ProtocolAsk)? in
            let waited = waiting.removeValue(forKey: ask)
            if waited != nil, !allow { saidNo = true }
            return waited
        }
        guard let waited = taken else { return }
        reply(waited.id, option: allow ? waited.ask.allow : waited.ask.reject)
    }

    // MARK: Ending

    func works(on session: String) { lock.withLock { self.session = session } }

    /// Asks it to stop, and stops it a few seconds later if it hasn't. `atOnce`: Tellurion is
    /// quitting, and nobody will be there in a few seconds.
    func cancel(atOnce: Bool = false) {
        let (session, open) = lock.withLock { () -> (String?, [Any]) in
            cancelled = true
            let open = waiting.values.map(\.id)
            waiting = [:]
            return (self.session, open)
        }
        for id in open { reply(id, option: nil) }
        guard let session, !atOnce else { return end() }
        send(["method": "session/cancel", "params": ["sessionId": session]])
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4) { self.end() }
    }

    /// Ends the program. When it was told to stop, the commands it is running end with it.
    func end() {
        let (first, all) = lock.withLock { () -> (Bool, Bool) in
            defer { ended = true }
            return (!ended, cancelled && leads)
        }
        guard first else { return }
        let input = input, process = process
        writer.async { try? input.fileHandleForWriting.close() }
        errors.fileHandleForReading.readabilityHandler = nil
        func signal(_ signal: Int32) {
            if all { killpg(process.processIdentifier, signal) } else if process.isRunning { kill(process.processIdentifier, signal) }
        }
        signal(SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { signal(SIGKILL) }
    }
}
#endif
