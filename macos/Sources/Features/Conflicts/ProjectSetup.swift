#if os(macOS)
import CryptoKit
import SwiftUI

/// What a project wants in each new worktree, from `.tellurion/worktree.json` at its top:
///
///     { "copy": [".env"], "link": ["node_modules"], "setup": "npm install" }
///
/// `copy` and `link` name files and folders that git doesn't carry (ignored ones); they are
/// copied or linked from the repository into the worktree. `setup` is a command for the new
/// session to run first. The file comes with the repository, so it could be anyone's:
/// paths can't leave the repository, and the command runs only after the user allowed it.
struct ProjectSetup: Equatable {
    var copy: [String] = []
    var link: [String] = []
    var setup: String?

    static let file = ".tellurion/worktree.json"
    static let pathLimit = 40
    static let commandLimit = 500
    /// The largest file that is copied.
    static let copyLimit = 5 * 1024 * 1024

    /// Whether text has characters that don't show as themselves: control characters, line
    /// breaks, and the invisible ones that reorder or hide what's around them. With those, a
    /// command could read as one thing on the card and run as another.
    static func hidesSomething(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: return true
            default: return false
            }
        }
    }

    /// A path inside the repository: relative, with no `..`, and not git's own folder
    /// (under any capitals: the disk doesn't tell `.GIT` from `.git`).
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 200, !path.hasPrefix("/"), !path.hasPrefix("~"), !hidesSomething(path) else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains { $0.isEmpty || $0 == "." || $0 == ".." || $0.lowercased() == ".git" }
    }

    /// One line a shell can be given, or nil.
    static func command(_ text: String?) -> String? {
        guard let line = text?.trimmingCharacters(in: .whitespaces), !line.isEmpty, line.count <= commandLimit,
              !hidesSomething(line) else { return nil }
        return line
    }

    static func parse(_ data: Data) -> ProjectSetup? {
        guard data.count <= 64 * 1024, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func paths(_ key: String) -> [String] {
            Array(((object[key] as? [Any]) ?? []).compactMap { $0 as? String }.filter(isSafe).prefix(pathLimit))
        }
        return ProjectSetup(copy: paths("copy"), link: paths("link"), setup: command(object["setup"] as? String))
    }

    static func load(root: String) -> ProjectSetup? {
        FileManager.default.contents(atPath: root + "/" + file).flatMap(parse)
    }

    /// Copies and links what the project asks for into a new worktree. Nothing already there
    /// is replaced, and nothing is followed out of the repository or the worktree. Returns what it did.
    @discardableResult
    func apply(to worktree: String, from root: String) -> [String] {
        let files = FileManager.default
        var done: [String] = []
        func inside(_ path: String) -> Bool {
            // A link in the repository can point anywhere: go by where the path really is.
            guard let real = ConflictPaths.real(path), let top = ConflictPaths.real(root) else { return false }
            return real.hasPrefix(top + "/")
        }
        func destination(_ path: String) -> String? {
            let target = worktree + "/" + path
            guard !files.fileExists(atPath: target), let top = ConflictPaths.real(worktree) else { return nil }
            // The worktree is a checkout, so a folder on the way can be a link out of it:
            // the nearest folder that exists has to really be inside the worktree.
            var folder = (target as NSString).deletingLastPathComponent
            while !files.fileExists(atPath: folder), folder.count > worktree.count { folder = (folder as NSString).deletingLastPathComponent }
            guard let real = ConflictPaths.real(folder), real == top || real.hasPrefix(top + "/") else { return nil }
            try? files.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            return target
        }
        for path in copy {
            let source = root + "/" + path
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: source, isDirectory: &isFolder), !isFolder.boolValue, inside(source),
                  let size = (try? files.attributesOfItem(atPath: source))?[.size] as? Int, size <= Self.copyLimit,
                  let target = destination(path), (try? files.copyItem(atPath: source, toPath: target)) != nil else { continue }
            done.append("copied \(path)")
        }
        for path in link {
            let source = root + "/" + path
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: source, isDirectory: &isFolder), isFolder.boolValue, inside(source),
                  let target = destination(path), (try? files.createSymbolicLink(atPath: target, withDestinationPath: source)) != nil else { continue }
            done.append("linked \(path)")
        }
        return done
    }

    /// The first line of a new session in a worktree: the setup command, then the agent.
    /// A leading space keeps it out of shell history; the agent starts even if setup fails.
    static func line(setup: String?, then agent: String?) -> String? {
        guard let setup = command(setup) else { return agent }
        guard let agent else { return " \(setup)\n" }
        return " \(setup);\(agent)"
    }
}

/// Which projects' setup commands the user has allowed. A command is allowed as written:
/// if the file changes it, it's asked about again.
final class ProjectSetupApprovals: ObservableObject {
    static let shared = ProjectSetupApprovals()
    static let key = "ProjectSetupCommands"

    struct Pending: Identifiable, Equatable {
        let root: String
        let command: String
        var id: String { root + "\n" + command }
        var project: String { (root as NSString).lastPathComponent }
    }

    /// Commands waiting for a yes or no, in the sidebar's "Needs you".
    @Published private(set) var pending: [Pending] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    static func mark(_ command: String) -> String {
        SHA256.hash(data: Data(command.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var saved: [String: String] { defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:] }

    /// The project's setup command if the user allowed it. If they haven't been asked, they
    /// are now (and this run goes without it); if they said no, nothing more is asked.
    func command(for root: String) -> String? {
        guard let command = ProjectSetup.load(root: root)?.setup else { return nil }
        switch saved[root] {
        case Self.mark(command): return command
        case "no:" + Self.mark(command): return nil
        default:
            let ask = Pending(root: root, command: command)
            if !pending.contains(ask) { pending.removeAll { $0.root == root }; pending.append(ask) }
            return nil
        }
    }

    func answer(_ ask: Pending, allow: Bool) {
        var all = saved
        all[ask.root] = (allow ? "" : "no:") + Self.mark(ask.command)
        defaults.set(all, forKey: Self.key)
        pending.removeAll { $0 == ask }
    }
}

/// The question in the sidebar: a project's setup command, shown whole, to allow or refuse.
struct ProjectSetupCard: View {
    let ask: ProjectSetupApprovals.Pending

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "shippingbox").font(.system(size: 10, weight: .semibold)).foregroundColor(Tellurion.gold)
                    .accessibilityHidden(true)
                Text(ask.project).font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            Text("This project's setup file asks to run a command in each new worktree. It came with the repository; run it only if you trust it.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            Text(ask.command).font(Tellurion.mono(.caption)).foregroundColor(Tellurion.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Allow") { ProjectSetupApprovals.shared.answer(ask, allow: true) }
                    .buttonStyle(TellurionButtonStyle(prominent: true))
                    .help("Runs it first in each new worktree's session, from the next one on")
                Button("Don't run") { ProjectSetupApprovals.shared.answer(ask, allow: false) }
                    .buttonStyle(TellurionButtonStyle())
            }
        }
        .padding(10)
        .background(shape.fill(Tellurion.raised))
        .overlay(shape.strokeBorder(Tellurion.gold.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(ask.project) asks to run a setup command: \(ask.command)")
    }
}
#endif
