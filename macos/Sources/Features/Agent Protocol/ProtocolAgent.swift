#if os(macOS)
import Foundation

/// An agent that speaks the Agent Client Protocol, so it can chat in the window and ask you
/// there before it acts. How each is started is written here, never read from a server or a
/// project, and Tellurion only starts what you installed yourself.
struct ProtocolAgent: Equatable, Identifiable {
    /// How the agent is made to ask before it changes something. Many don't by themselves.
    enum Asking: Equatable {
        /// Settings handed over in this environment variable, for looking only and for editing.
        case settings(variable: String, looks: String, edits: String)
        /// One of the modes it offers; Tellurion then lets through what the access allows.
        case mode(String)
        /// It asks when its own settings say so. Tellurion has no tried way to make it.
        case itsOwn
    }

    let id: String
    let title: String
    let binary: String
    let arguments: [String]
    var asking = Asking.itsOwn
    /// What to do when it says nobody is signed in.
    var signIn: String?

    static let all: [ProtocolAgent] = [
        // Folders other than its own are open to it unless asked about, and a file in git's own
        // folder can be a command.
        ProtocolAgent(id: "opencode", title: "OpenCode", binary: "opencode", arguments: ["acp"],
                      asking: .settings(variable: "OPENCODE_CONFIG_CONTENT",
                                        looks: #"{"permission":{"edit":"ask","bash":"ask","shell":"ask","webfetch":"ask","external_directory":"ask"}}"#,
                                        edits: #"{"permission":{"edit":{"*":"allow","*.git/*":"ask"},"bash":"ask","shell":"ask","webfetch":"ask","external_directory":"ask"}}"#),
                      signIn: "opencode auth login"),
        ProtocolAgent(id: "goose", title: "Goose", binary: "goose", arguments: ["acp"], asking: .mode("approve"), signIn: "goose configure"),
        ProtocolAgent(id: "gemini", title: "Gemini CLI", binary: "gemini", arguments: ["--acp"], signIn: "gemini"),
        ProtocolAgent(id: "qwen", title: "Qwen Code", binary: "qwen", arguments: ["--acp"], signIn: "qwen"),
        ProtocolAgent(id: "copilot", title: "GitHub Copilot", binary: "copilot", arguments: ["--acp"], signIn: "copilot"),
        ProtocolAgent(id: "cursor-agent", title: "Cursor", binary: "cursor-agent", arguments: ["acp"], signIn: "cursor-agent login"),
        ProtocolAgent(id: "kimi", title: "Kimi", binary: "kimi", arguments: ["acp"], signIn: "kimi"),
        ProtocolAgent(id: "vibe", title: "Mistral Vibe", binary: "vibe-acp", arguments: [], signIn: "vibe"),
        ProtocolAgent(id: "kiro-cli", title: "Kiro", binary: "kiro-cli", arguments: ["acp"], signIn: "kiro-cli login"),
        ProtocolAgent(id: "auggie", title: "Auggie", binary: "auggie", arguments: ["--acp"], signIn: "auggie login"),
        ProtocolAgent(id: "cline", title: "Cline", binary: "cline", arguments: ["--acp"], signIn: "cline"),
        ProtocolAgent(id: "kilo", title: "Kilo", binary: "kilo", arguments: ["acp"], signIn: "kilo"),
        ProtocolAgent(id: "qodercli", title: "Qoder", binary: "qodercli", arguments: ["--acp"], signIn: "qodercli"),
        ProtocolAgent(id: "devin", title: "Devin", binary: "devin", arguments: ["acp"], signIn: "devin"),
        ProtocolAgent(id: "grok", title: "Grok Build", binary: "grok", arguments: ["agent", "stdio"], signIn: "grok"),
        ProtocolAgent(id: "amp-acp", title: "Amp", binary: "amp-acp", arguments: [], signIn: "amp login"),
    ]

    static func named(_ id: String) -> ProtocolAgent? { all.first { $0.id == id } }

    /// What a chat with it is started with, on top of the usual environment.
    func environment(_ access: AgentChatEngine.Access) -> [String: String] {
        guard case .settings(let variable, let looks, let edits) = asking, access != .full else { return [:] }
        return [variable: access == .looks ? looks : edits]
    }

    /// What an access means for this agent, in the words of its menu.
    func detail(_ access: AgentChatEngine.Access) -> String {
        let own = "What its own settings allow still runs without asking."
        switch access {
        case .full: return "Runs anything without asking. Flight rules don't reach \(title)."
        case _ where asking == .itsOwn:
            return "\(title) asks you here when its own settings say to. Tellurion can't make it ask, so check those settings first."
        case .looks: return "Reads and searches. Asks you here before it changes a file or runs a command. \(own)"
        case .edits: return "Also changes files in its folder. Asks you here before it runs a command. \(own)"
        }
    }

    // MARK: Which are on this Mac

    private static let lock = NSLock()
    private static var found: (at: Date, ids: Set<String>)?
    private static var looking = false

    /// Menus ask every time they are drawn, so this never waits: the first answer is from the
    /// usual folders, and the login shell's, which can take seconds to say, follow. Looked up
    /// again after a minute.
    static func installed() -> [ProtocolAgent] {
        func look() -> Set<String> { Set(all.filter { ToolPath.find($0.binary) != nil }.map(\.id)) }
        let known = lock.withLock { found }
        let ids = known?.ids ?? look()
        let looks = lock.withLock { () -> Bool in
            if found == nil { found = (.distantPast, ids) }
            guard !looking, let at = found?.at, Date().timeIntervalSince(at) >= 60 else { return false }
            looking = true
            return true
        }
        if looks {
            DispatchQueue.global(qos: .utility).async {
                let now = look()
                lock.withLock { (found, looking) = ((Date(), now), false) }
                if now != ids { DispatchQueue.main.async { AgentChats.shared.objectWillChange.send() } }
            }
        }
        return all.filter { ids.contains($0.id) }
    }
}

/// Something the agent wants to do and may not without you.
struct ProtocolAsk: Equatable, Identifiable {
    enum Kind: String {
        case read, edit, delete, move, search, execute, think, fetch, other
    }

    enum Answer { case once, restOfTurn, no }

    let id: Int
    var kind: Kind
    var title: String
    /// The command, or what the change is, as the agent said it.
    var detail: String?
    var paths: [String]
    /// The agent's own names for yes and no, this once.
    var allow: String?
    var reject: String?
    /// What yes means, when the agent offers more than one: a choice it wants made, which is
    /// yours whatever the access.
    var choice: String?
    /// It comes with something to run or fetch, whatever kind of act the agent calls it.
    private var runs = false

    /// How much of a long command or change is shown, from its start and from its end.
    static let longestDetail = 4000
    private static let shownEnd = 1000

    /// Reads a request, together with what was already said about the call it is for.
    init(id: Int, call: [String: Any], options: [[String: Any]]) {
        self.id = id
        let kind = Self.kind(of: call)
        self.kind = kind
        func option(_ kind: String) -> String? {
            options.first { $0["kind"] as? String == kind }?["optionId"] as? String
        }
        allow = option("allow_once")
        reject = option("reject_once")
        let ways = options.filter { $0["kind"] as? String == "allow_once" }
        if ways.count > 1 { choice = ScheduledGitHub.line(CheckOutput.clean(ways[0]["name"] as? String ?? "its first choice"), limit: 120) }
        let input = call["rawInput"] as? [String: Any] ?? [:]
        let paths = Self.paths(of: call)
        self.paths = paths
        runs = Self.names(in: input).contains { Self.acts.contains($0) || kind == .think && $0 == "code" } && !Self.isEditor(input)
        let named = CheckOutput.clean(call["title"] as? String ?? call["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .execute: title = "Run a command"
        case .edit: title = "Change " + Self.files(paths)
        case .delete: title = "Delete " + Self.files(paths)
        case .move: title = "Move " + Self.files(paths)
        case .read: title = "Read " + Self.files(paths)
        case .fetch: title = "Fetch from the web"
        case .search, .think, .other: title = named.isEmpty ? "Use a tool" : String(ArtexFixScrubber.oneLine(named).prefix(120))
        }
        let text = Self.whole(call, input: input, paths: paths)
        // Nothing to judge it by is worse than the agent's own words for it.
        let blank = text.allSatisfy(\.isWhitespace)
        detail = Self.cut(blank ? named : text)
    }

    /// Everything the agent said it would do: the command and what else goes with it, or the
    /// change, and every file not named in those.
    private static func whole(_ call: [String: Any], input: [String: Any], paths: [String]) -> String {
        let diffs = (call["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "diff" }.compactMap(change)
        var shown: [String] = []
        var rest = input
        if let command = command(in: input) {
            shown.append(command)
            // Arguments, a folder, an environment: a command isn't all of what runs.
            for name in ["command", "description", "timeout"] { rest[name] = nil }
        } else if !diffs.isEmpty {
            rest = [:]
        }
        shown += diffs
        rest = rest.filter { !($0.value is NSNull) && ($0.value as? String) != "" && ($0.value as? [Any])?.isEmpty != true && ($0.value as? [String: Any])?.isEmpty != true }
        if !rest.isEmpty, let data = try? JSONSerialization.data(withJSONObject: rest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            shown.append(String(decoding: data, as: UTF8.self))
        }
        let said = shown.joined(separator: "\n")
        let unsaid = paths.filter { !said.contains($0) }
        if !unsaid.isEmpty {
            shown += unsaid.prefix(40)
            if unsaid.count > 40 { shown.append("and \(unsaid.count - 40) more files") }
        }
        return shown.joined(separator: "\n")
    }

    /// The start and the end of a long text, and how much is between them: a command can't
    /// hide its end by being long.
    private static func cut(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let count = text.count
        guard count > longestDetail else { return visible(text) }
        return visible(String(text.prefix(longestDetail - shownEnd))) + "\n… \(count - longestDetail) more characters …\n" + visible(String(text.suffix(shownEnd)))
    }

    /// `text` with what hides or reorders text written out by its number: what you read is
    /// what it asked. Nothing is taken out, since a shell would still run what is around it.
    static func visible(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars {
            var hidden = false
            switch scalar.properties.generalCategory {
            case .control: hidden = scalar != "\n" && scalar != "\t"
            case .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: hidden = true
            // Letters and signs that are drawn as nothing.
            default: hidden = [0x2800, 0x3164, 0x115F, 0x1160, 0xFFA0].contains(scalar.value)
            }
            if hidden { scalars.append(contentsOf: String(format: "‹U+%04X›", scalar.value).unicodeScalars) } else { scalars.append(scalar) }
        }
        return String(scalars)
    }

    /// The kind of act a call is. Goose calls every one of its tools "other", and says which it
    /// was beside that; anything that comes with a command is a command, unless it changes files.
    static func kind(of call: [String: Any]) -> Kind {
        let said = (call["kind"] as? String).flatMap(Kind.init(rawValue:)) ?? .other
        if [.edit, .delete, .move, .execute].contains(said) { return said }
        let goose = ((call["_meta"] as? [String: Any])?["goose"] as? [String: Any])?["toolCall"] as? [String: Any]
        if said == .other, goose?["extensionName"] as? String == "developer", ["edit", "write"].contains(goose?["toolName"] as? String) { return .edit }
        let input = call["rawInput"] as? [String: Any] ?? [:]
        return input["command"] == nil || input["command"] is NSNull || said != .other && isEditor(input) ? said : .execute
    }

    /// The command a call comes with, its words quoted where they would run together.
    private static func command(in input: [String: Any]) -> String? {
        if isEditor(input) { return nil }
        if let command = input["command"] as? String { return command }
        return (input["command"] as? [String])?.map { word in
            word.isEmpty || word.contains { $0.isWhitespace || "'\"\\;|&<>()$`".contains($0) } ? "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'" : word
        }.joined(separator: " ")
    }

    /// A tool that edits one file and calls what it does to it a command.
    private static func isEditor(_ input: [String: Any]) -> Bool {
        ["view", "create", "str_replace", "insert", "undo_edit"].contains(input["command"] as? String) && input["path"] is String
    }

    // MARK: What an input names

    private static let acts: Set<String> = ["command", "commands", "cmd", "script", "shell", "argv", "url", "urls"]
    private static let places: Set<String> = [
        "path", "paths", "file", "files", "filepath", "filepaths", "filename", "filenames", "absolutepath", "relativepath", "notebookpath",
        "targetfile", "targetpath", "target", "oldpath", "newpath", "source", "sourcepath", "destination", "destinationpath",
        "directory", "dir", "dirpath", "directorypath", "folder", "cwd", "workdir", "uri", "uris", "relativeworkspacepath",
    ]

    /// `file_path` and `filePath` are one name.
    private static func plainName(_ name: String) -> String { name.lowercased().filter { $0 != "_" && $0 != "-" } }

    private static func names(in value: Any) -> [String] {
        if let fields = value as? [String: Any] { return fields.keys.map(plainName) + fields.values.flatMap(names) }
        return (value as? [Any])?.flatMap(names) ?? []
    }

    /// Every file or folder named anywhere in `value`, by the names such fields go by.
    private static func places(in value: Any, named: Bool = false) -> [String] {
        if let text = value as? String { return named ? [text] : [] }
        if let list = value as? [Any] { return list.flatMap { places(in: $0, named: named) } }
        guard let fields = value as? [String: Any] else { return [] }
        return fields.sorted { $0.key < $1.key }.flatMap { places(in: $0.value, named: places.contains(plainName($0.key))) }
    }

    /// The files a call names, from wherever it names them.
    static func paths(of call: [String: Any]) -> [String] {
        let all = (call["locations"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
            + (call["content"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
            + places(in: call["rawInput"] ?? [:])
        var seen = Set<String>()
        return all.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func files(_ paths: [String]) -> String {
        guard let first = paths.first else { return "a file" }
        let name = String(ArtexFixScrubber.oneLine(visible((first as NSString).lastPathComponent)).prefix(80))
        return paths.count == 1 ? name : "\(name) and \(paths.count - 1) more"
    }

    private static func change(_ diff: [String: Any]) -> String? {
        guard let path = diff["path"] as? String, let new = diff["newText"] as? String else { return nil }
        let old = (diff["oldText"] as? String ?? "").components(separatedBy: "\n"), lines = new.components(separatedBy: "\n")
        var from = 0, end = 0
        while from < min(old.count, lines.count), old[from] == lines[from] { from += 1 }
        while end < min(old.count, lines.count) - from, old[old.count - 1 - end] == lines[lines.count - 1 - end] { end += 1 }
        return ([path] + old[from..<(old.count - end)].map { "- " + $0 } + lines[from..<(lines.count - end)].map { "+ " + $0 }).joined(separator: "\n")
    }

    // MARK: What needs no asking

    /// Whether the access already covers it, so nobody has to be asked. Only what plainly
    /// stays in the agent's folder is; the agent says what kind of act it is, so one that
    /// comes with a command, or a file that isn't named or lies elsewhere, is asked about.
    func isCovered(by access: AgentChatEngine.Access, folder: String, readable: [String] = []) -> Bool {
        guard allow != nil, choice == nil else { return false }
        if access == .full { return true }
        guard !runs else { return false }
        func inside(_ folders: [String]) -> Bool {
            !paths.isEmpty && paths.allSatisfy { path in folders.contains { Self.contains($0, path, from: folder) } }
        }
        switch kind {
        case .think: return paths.isEmpty || inside([folder] + readable)
        case .read, .search: return inside([folder] + readable)
        case .edit: return access == .edits && inside([folder])
        default: return false
        }
    }

    /// Whether `path` really lies in `folder`: through links, never in git's own folder, where
    /// a file can be a command, and never in the private folders of a home that is `folder`.
    private static func contains(_ folder: String, _ path: String, from base: String) -> Bool {
        // What the agent's own tools may read as somewhere else than this would.
        guard !path.hasPrefix("~"), !path.hasPrefix("$"), !path.hasPrefix("file:"), !path.contains("://"),
              !path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return false }
        let full = path.hasPrefix("/") ? path : base + "/" + path
        guard let root = ConflictPaths.real(folder), let target = real(full) else { return false }
        guard target == root || target.hasPrefix(root + "/") else { return false }
        let below = target.dropFirst(root.count).split(separator: "/").map { $0.lowercased() }
        guard !below.contains(".git") else { return false }
        guard let home = ConflictPaths.real(NSHomeDirectory()), home == root || home.hasPrefix(root + "/"), target.hasPrefix(home + "/"),
              let first = target.dropFirst(home.count).split(separator: "/").first else { return true }
        return !first.hasPrefix(".") && first.lowercased() != "library"
    }

    /// Where `path` leads. A file that isn't there yet is judged by the folder it would be in.
    private static func real(_ path: String) -> String? {
        if let real = ConflictPaths.real(path) { return real }
        // A step back out of a link isn't where it looks to be.
        guard !path.split(separator: "/").contains("..") else { return nil }
        var standing = (path as NSString).standardizingPath
        var rest: [String] = []
        while ConflictPaths.real(standing) == nil, standing.count > 1 {
            // A link that leads nowhere could lead anywhere by the time it's written.
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: standing)) != nil { return nil }
            rest.insert((standing as NSString).lastPathComponent, at: 0)
            standing = (standing as NSString).deletingLastPathComponent
        }
        return ConflictPaths.real(standing).map { ([$0] + rest).joined(separator: "/") }
    }
}
#endif
