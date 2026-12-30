#if os(macOS)
import Foundation

/// Starts an engagement's run over `decepticon mcp serve`, Decepticon's own interface for
/// programs. The scope the run is held to is not made here: release 2.2.2's start tool writes
/// one where the run doesn't read it, so Tellurion has written `plan/roe.json` itself by now
/// (see `DecepticonScope.create`). The tool is still given the same targets and exclusions:
/// it refuses to start without any, and they are what the run is told to test.
///
/// It is a conversation: a request, its answer, then the next. So the launcher is run here
/// and not through `ProcessRunner`, which runs a program to its end. Both of its outputs are
/// read as they arrive and what is kept is bounded, so it can't stall on a full pipe.
enum DecepticonSession {
    struct Failure: Error, Equatable {
        let message: String
    }

    /// The tool's arguments. `workspace_path` is left to Decepticon: the engagement's own folder.
    static func startArguments(name: String, targets: [String], exclusions: [String], goal: String) -> [String: Any] {
        ["engagement_name": name, "targets": targets, "out_of_scope": exclusions, "instruction": goal, "scan_mode": "standard"]
    }

    static func request(id: Int, method: String, params: [String: Any]) -> Data {
        let object: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    static let initialize: [String: Any] = [
        "protocolVersion": "2024-11-05", "capabilities": [String: Any](),
        "clientInfo": ["name": "Tellurion", "version": "1"],
    ]

    /// What a `tools/call` answer says: the thread the run is on, or why there is none. The
    /// text is Decepticon's, so it comes out plain and bounded.
    static func outcome(of answer: [String: Any]) -> Result<String, Failure> {
        if let error = answer["error"] as? [String: Any] {
            return .failure(Failure(message: DecepticonText.plain(error["message"] as? String ?? "Decepticon refused.", limit: 400)))
        }
        let result = answer["result"] as? [String: Any] ?? [:]
        let texts = ((result["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }
        if result["isError"] as? Bool == true {
            return .failure(Failure(message: DecepticonText.plain(texts.joined(separator: " "), limit: 400)))
        }
        let structured = result["structuredContent"] as? [String: Any]
        let fromText = texts.lazy.compactMap { text in
            ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any])?["thread_id"] as? String
        }.first
        guard let thread = structured?["thread_id"] as? String ?? fromText else {
            return .failure(Failure(message: "Decepticon didn't say that the run started."))
        }
        return .success(DecepticonText.plain(thread, limit: 80))
    }

    /// Starts the run. Blocks until Decepticon answers or `timeout` passes: call off the main
    /// thread. Nothing is run unless the launcher is the pinned one.
    static func start(name: String, targets: [String], exclusions: [String], goal: String,
                      timeout: TimeInterval = 180, launcher: String? = DecepticonPin.verified(fresh: true)) -> Result<String, Failure> {
        OffMain.require("starting a Decepticon run")
        guard let binary = launcher else { return .failure(Failure(message: DecepticonPin.notPinnedText)) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["mcp", "serve", "--no-update"]
        process.environment = DecepticonEnvironment.process()
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .failure(Failure(message: "Decepticon's launcher couldn't be started."))
        }
        let reader = LineReader(output.fileHandleForReading)
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer {
            try? writer.close()
            if process.isRunning { process.terminate() }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + ProcessRunner.stopGrace) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        let deadline = Date().addingTimeInterval(timeout)
        func send(_ data: Data) -> Bool { (try? writer.write(contentsOf: data + Data("\n".utf8))) != nil }

        guard send(request(id: 1, method: "initialize", params: initialize)),
              reader.answer(to: 1, until: deadline) != nil else {
            return .failure(Failure(message: "Decepticon's services didn't answer. They may still be starting."))
        }
        let ready: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/initialized"]
        guard send((try? JSONSerialization.data(withJSONObject: ready)) ?? Data()),
              send(request(id: 2, method: "tools/call", params: [
                "name": "decepticon_start_engagement",
                "arguments": startArguments(name: name, targets: targets, exclusions: exclusions, goal: goal),
              ])),
              let answer = reader.answer(to: 2, until: deadline) else {
            return .failure(Failure(message: "Decepticon didn't answer when asked to start the run."))
        }
        return outcome(of: answer)
    }

    /// Reads the launcher's answers a line at a time on a thread of its own.
    private final class LineReader: @unchecked Sendable {
        private let lock = NSCondition()
        private var lines: [Data] = []
        private var ended = false
        /// The most one answer, and all that is waiting, may be.
        private static let most = 4 << 20

        init(_ handle: FileHandle) {
            Thread.detachNewThread { [self] in
                var pending = Data()
                var buffer = [UInt8](repeating: 0, count: 65_536)
                let descriptor = handle.fileDescriptor
                // What has arrived, as it arrives: an answer is a line, not a full buffer.
                while true {
                    let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { break }
                    pending.append(contentsOf: buffer[0..<count])
                    while let newline = pending.firstIndex(of: 0x0A) {
                        let line = pending[pending.startIndex..<newline]
                        pending = Data(pending[pending.index(after: newline)...])
                        lock.lock()
                        if lines.reduce(0, { $0 + $1.count }) + line.count <= Self.most { lines.append(Data(line)) }
                        lock.signal()
                        lock.unlock()
                    }
                    // A line longer than anything it should say: dropped, not kept.
                    if pending.count > Self.most { pending.removeAll() }
                }
                lock.lock()
                ended = true
                lock.signal()
                lock.unlock()
            }
        }

        /// The answer with this id, skipping notifications and anything that isn't JSON.
        func answer(to id: Int, until deadline: Date) -> [String: Any]? {
            lock.lock()
            defer { lock.unlock() }
            while true {
                while !lines.isEmpty {
                    let line = lines.removeFirst()
                    if let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                       object["id"] as? Int == id, object["method"] == nil {
                        return object
                    }
                }
                if ended || !lock.wait(until: deadline) { return nil }
            }
        }
    }
}
#endif
