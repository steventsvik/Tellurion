#if os(macOS)
import Foundation

/// Decepticon's requests for approval, and the user's answers.
///
/// With approval on, Decepticon writes a line to `workspace/<name>/approvals/requests.jsonl`
/// before an action its rules name and waits for a line in `decisions.jsonl` beside it. What
/// no answer means is the rule's, and each request says it: release 2.2.2 refuses the
/// high-impact actions, and lets a shell command, which it also asks about, run after two
/// minutes. Tellurion shows that for what it is and answers nothing by itself: it lists the
/// open requests and writes a decision only when the user clicks Allow or Deny. Nothing else
/// in the app calls `decide`, and no agent can.
enum DecepticonApprovals {
    struct Request: Identifiable, Equatable {
        let id: String
        let agent: String
        let tool: String
        let reason: String
        let arguments: String
        let created: Date
        let timeout: TimeInterval
        /// What Decepticon does when nobody answers in time, as the request's own rule says.
        var silence: Silence = .refuses

        var expires: Date { created.addingTimeInterval(timeout) }

        /// The line beside the buttons. It never promises a refusal the rule doesn't make.
        var silenceText: String {
            switch silence {
            case .refuses: return "No answer in time is a refusal."
            case .runs: return "No answer in \(Self.span(timeout)): it runs. Deny stops it."
            case .unsaid: return "The request doesn't say what no answer means: answer it."
            }
        }

        static func span(_ seconds: TimeInterval) -> String {
            let whole = Int(seconds.rounded())
            if whole >= 60, whole % 60 == 0 { return whole == 60 ? "1 minute" : "\(whole / 60) minutes" }
            return "\(whole) seconds"
        }
        func secondsLeft(now: Date = Date()) -> Int { max(0, Int(expires.timeIntervalSince(now))) }
    }

    enum Silence: Equatable {
        /// `default_on_timeout` is `deny`.
        case refuses
        /// It is `allow`: the action goes ahead unanswered.
        case runs
        /// The request has no rule, or one this doesn't know.
        case unsaid
    }

    static func silence(_ rule: [String: Any]?) -> Silence {
        switch (rule?["default_on_timeout"] as? String)?.lowercased() {
        case "deny": return .refuses
        case "allow": return .runs
        default: return .unsaid
        }
    }

    /// The most that is read of either file, and listed.
    static let maxBytes = 4 << 20
    static let most = 50
    /// What a request waits when it doesn't say: the shortest wait upstream uses.
    static let defaultTimeout: TimeInterval = 300

    static func folder(name: String, home: URL = DecepticonEnvironment.home) -> URL {
        home.appendingPathComponent("workspace/\(name)/approvals", isDirectory: true)
    }

    /// The approvals folder, only when it really is `workspace/<name>/approvals` inside
    /// Decepticon's folder and no part of that path below the folder is a link.
    static func ownFolder(name: String, home: URL = DecepticonEnvironment.home) -> URL? {
        guard DecepticonLaunch.isName(name) else { return nil }
        var step = home
        for part in ["workspace", name, "approvals"] {
            step = step.appendingPathComponent(part, isDirectory: true)
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: step.path)) != nil { return nil }
        }
        return step
    }

    private static func lines(_ file: URL) -> [[String: Any]] {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size <= maxBytes,
              let data = try? Data(contentsOf: file) else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        }
    }

    /// The requests in `requests` text, with everything they say made plain and bounded. A
    /// request whose id isn't a plain token is left out: it couldn't be answered safely.
    static func requests(in rows: [[String: Any]]) -> [Request] {
        rows.compactMap { row in
            guard row["kind"] as? String == "approval_request", let id = row["request_id"] as? String,
                  isID(id), let created = row["created_at"] as? Double else { return nil }
            let rule = row["matched_rule"] as? [String: Any]
            let timeout = (rule?["timeout_seconds"] as? Double).map { min(max($0, 1), 3600) } ?? defaultTimeout
            let arguments = (row["tool_args_redacted"] as? [String: Any]).flatMap {
                try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys])
            }.map { String(decoding: $0, as: UTF8.self) } ?? ""
            return Request(id: id,
                           agent: DecepticonText.plain(row["agent_name"] as? String ?? "", limit: 60),
                           tool: DecepticonText.plain(row["tool_name"] as? String ?? "", limit: 80),
                           reason: DecepticonText.plain(row["reason"] as? String ?? "", limit: 300),
                           arguments: DecepticonText.plain(arguments, limit: 400),
                           created: Date(timeIntervalSince1970: created), timeout: timeout, silence: silence(rule))
        }
    }

    static func isID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9._:-]{1,128}\z"#, options: .regularExpression) != nil
    }

    private static func decided(in rows: [[String: Any]]) -> Set<String> {
        Set(rows.filter { $0["kind"] as? String == "approval_decision" }.compactMap { $0["request_id"] as? String })
    }

    /// The requests of engagement `name` still waiting for an answer at `now`.
    static func open(name: String, home: URL = DecepticonEnvironment.home, now: Date = Date()) -> [Request] {
        guard DecepticonLaunch.isName(name) else { return [] }
        let folder = folder(name: name, home: home)
        let answered = decided(in: lines(folder.appendingPathComponent("decisions.jsonl")))
        var seen = Set<String>()
        let waiting = requests(in: lines(folder.appendingPathComponent("requests.jsonl")))
            .filter { !answered.contains($0.id) && $0.expires > now && seen.insert($0.id).inserted }
        return Array(waiting.suffix(most))
    }

    /// The line a decision is, as Decepticon reads it.
    static func decisionLine(id: String, allow: Bool, now: Date = Date()) -> String? {
        guard isID(id) else { return nil }
        let object: [String: Any] = ["kind": "approval_decision", "request_id": id,
                                     "action": allow ? "allow" : "deny", "decided_at": now.timeIntervalSince1970]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The user's answer to one request. Written only for a request that is in the requests
    /// file and still open; false otherwise, and nothing is written.
    @discardableResult
    static func decide(id: String, allow: Bool, name: String, home: URL = DecepticonEnvironment.home, now: Date = Date()) -> Bool {
        guard open(name: name, home: home, now: now).contains(where: { $0.id == id }),
              let line = decisionLine(id: id, allow: allow, now: now) else { return false }
        // Never through a link, of the file or of a folder above it: the sandbox has the
        // workspace mounted, and the answer goes into the engagement's own folder or nowhere.
        guard let own = ownFolder(name: name, home: home) else { return false }
        let file = own.appendingPathComponent("decisions.jsonl")
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil { return false }
        if !FileManager.default.fileExists(atPath: file.path) {
            guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            return true
        } catch {
            return false
        }
    }
}
#endif
