#if os(macOS)
import Darwin
import Foundation

/// The program on the other end of one turn: JSON-RPC, one message a line, over its stdin and
/// stdout. `call` waits on the thread it's used from; `answer` and `cancel` work from any.
final class ProtocolConnection: @unchecked Sendable {
    struct Failure: LocalizedError, Equatable {
        var code = 0
        var message: String
        var errorDescription: String? { message }

        static let signIn = -32000
    }

    /// The longest line that is read. One longer isn't a message.
    static let lineLimit = HeadlessAgent.lineLimit
    static let mostAsks = 200

    /// A `session/update`, with the session it's about.
    var updated: (_ session: String, _ update: [String: Any]) -> Void = { _, _ in }
    /// Something it wants to do; answer it with `answer`. The first is what it asks, the second the call.
    var asked: (ProtocolAsk) -> Void = { _ in }

    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var next = 0
    private var ended = false
    private var cancelled = false
    private var session: String?
    /// Requests waiting for you: the agent's own id for each, and its names for yes and no.
    private var waiting: [Int: (id: Any, ask: ProtocolAsk)] = [:]
    private var asks = 0
    private var saidNo = false
    /// Whether you turned something down. Some agents end the turn then.
    var wasRefused: Bool { lock.withLock { saidNo } }
    private var errorTail = Data()
    /// Signalled once everything it complained about has been read.
    private let complained = DispatchSemaphore(value: 0)
    /// What has been said about each call; an update says only what changed.
    private(set) var calls: [String: [String: Any]] = [:]

    init(tool: String, arguments: [String], folder: String, environment: [String: String]) throws {
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // Writing to one that has quit is an error here, not a signal to the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let self else {
                handle.readabilityHandler = nil
                self?.complained.signal()
                return
            }
            self.lock.withLock { self.errorTail = Data((self.errorTail + chunk).suffix(16_384)) }
        }
    }

    // MARK: Talking

    private func send(_ message: [String: Any]) {
        var message = message
        message["jsonrpc"] = "2.0"
        guard var data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) else { return }
        data.append(0x0A)
        lock.withLock { if !ended { try? input.fileHandleForWriting.write(contentsOf: data) } }
    }

    /// Asks and waits for the reply, taking in whatever else comes meanwhile. `limit` nil:
    /// as long as it takes.
    func call(_ method: String, _ params: [String: Any], limit: TimeInterval? = 60) throws -> [String: Any] {
        next += 1
        let id = next
        send(["id": id, "method": method, "params": params])
        let deadline = limit.map { Date().addingTimeInterval($0) }
        while true {
            while let line = takeLine() {
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if message["method"] != nil {
                    receive(message)
                } else if (message["id"] as? NSNumber)?.intValue == id {
                    if let error = message["error"] as? [String: Any] { throw Self.failure(error) }
                    return message["result"] as? [String: Any] ?? [:]
                }
            }
            if let deadline, Date() > deadline { throw Failure(message: "It took too long to start.") }
            guard try read() else { throw Failure(message: complaint ?? "It stopped without an answer.") }
        }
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
        _ = complained.wait(timeout: .now() + 1)
        let text = lock.withLock { String(bytes: errorTail, encoding: .utf8) ?? "" }
        return text.split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) }.map { ScheduledGitHub.line(CheckOutput.clean(String($0)), limit: 200) }
    }

    private func takeLine() -> Data? {
        guard let newline = buffer.firstIndex(of: 0x0A) else {
            if buffer.count > Self.lineLimit { buffer.removeAll() }
            return nil
        }
        let line = Data(buffer[buffer.startIndex..<newline])
        buffer.removeSubrange(buffer.startIndex...newline)
        return line
    }

    /// Waits up to a quarter of a second for more. False: nothing more will come.
    private func read() throws -> Bool {
        let descriptor = output.fileHandleForReading.fileDescriptor
        var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&poller, 1, 250)
        // A helper it started can hold the pipe open after the program itself is gone.
        if ready == 0 { return process.isRunning }
        guard ready > 0 else { return errno == EINTR }
        let chunk = output.fileHandleForReading.availableData
        buffer.append(chunk)
        return !chunk.isEmpty
    }

    private func receive(_ message: [String: Any]) {
        let params = message["params"] as? [String: Any] ?? [:]
        let session = params["sessionId"] as? String ?? ""
        switch message["method"] as? String {
        case "session/update":
            guard let update = params["update"] as? [String: Any] else { return }
            if let id = update["toolCallId"] as? String { merge(update, into: id) }
            updated(session, update)
        case "session/request_permission":
            guard let id = message["id"] else { return }
            let call = params["toolCall"] as? [String: Any] ?? [:]
            if let name = call["toolCallId"] as? String { merge(call, into: name) }
            let known = (call["toolCallId"] as? String).flatMap { calls[$0] } ?? call
            asks += 1
            guard asks <= Self.mostAsks, !lock.withLock({ cancelled }),
                  let ask = ProtocolAsk(id: asks, call: known, options: params["options"] as? [[String: Any]] ?? []) else {
                return reply(id, option: nil)
            }
            lock.withLock { waiting[ask.id] = (id, ask) }
            asked(ask)
        default:
            // Files and terminals are the agent's own to handle: Tellurion offers neither.
            if let id = message["id"] { send(["id": id, "error": ["code": -32601, "message": "Not supported"]]) }
        }
    }

    private func merge(_ update: [String: Any], into id: String) {
        guard calls[id] != nil || calls.count < 2000 else { return }
        // A new call, even under an id that was used before: nothing of the old one is true of it.
        if update["sessionUpdate"] as? String == "tool_call" { calls[id] = nil }
        calls[id, default: [:]].merge(update.filter { !($0.value is NSNull) }) { _, new in new }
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

    /// Asks it to stop, and stops it a few seconds later if it hasn't.
    func cancel() {
        let (session, open) = lock.withLock { () -> (String?, [Any]) in
            cancelled = true
            let open = waiting.values.map(\.id)
            waiting = [:]
            return (self.session, open)
        }
        for id in open { reply(id, option: nil) }
        guard let session else { return end() }
        send(["method": "session/cancel", "params": ["sessionId": session]])
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4) { self.end() }
    }

    func end() {
        let first = lock.withLock { () -> Bool in
            defer { ended = true }
            return !ended
        }
        guard first else { return }
        try? input.fileHandleForWriting.close()
        errors.fileHandleForReading.readabilityHandler = nil
        guard process.isRunning else { return }
        process.terminate()
        let process = process
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}
#endif
