#if os(macOS)
import Foundation

/// The scope file of a new engagement, written by Tellurion before anything is started.
///
/// Release 2.2.2 holds a run to `workspace/<name>/plan/roe.json` in the engagement's own
/// folder, the one its containers are given. Its tool for starting a run writes a scope too,
/// but to a path of its own inside a container, which the run never reads; an engagement
/// started through that tool alone has no scope, and 2.2.2 then refuses every action. So the
/// file is made here, in the form 2.2.2's own launcher writes for a new engagement, from the
/// form's targets and nothing else: what the user confirmed is, entry for entry, what is
/// enforced. It is only ever created, never written over.
extension DecepticonScope {
    /// What `create` made, so it can be checked later and taken away again if nothing ran.
    struct Written: Equatable {
        let data: Data
        /// The engagement's folder was made here and didn't exist before.
        let madeFolder: Bool
        /// When the engagement's authorized time ends, as the file says it.
        let until: Date
    }

    /// The clocks of this Mac and of Docker's machine can differ by a little; a window that
    /// began this long ago is not refused for that.
    static let clockSlack: TimeInterval = 300

    /// The characters an entry of Tellurion's can have. Anything else is not written.
    private static func writable(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z0-9._:/-]{1,255}\z"#, options: .regularExpression) != nil
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// The file, byte for byte as 2.2.2's launcher writes one: these keys in this order, two
    /// spaces, a last newline. Nil when an entry has a character it shouldn't.
    static func document(name: String, targets: [String], exclusions: [String], from: Date, until: Date) -> Data? {
        guard DecepticonLaunch.isName(name), !targets.isEmpty, (targets + exclusions).allSatisfy(writable), until > from else {
            return nil
        }
        func list(_ items: [String]) -> String {
            guard !items.isEmpty else { return "[]" }
            return "[\n" + items.map { "      \"\($0)\"" }.joined(separator: ",\n") + "\n    ]"
        }
        let text = """
        {
          "engagement_name": "\(name)",
          "machine_enforcement": {
            "in_scope": \(list(targets)),
            "out_of_scope": \(list(exclusions)),
            "authorized_windows": [
              {
                "start": "\(stamp(from))",
                "end": "\(stamp(until))"
              }
            ]
          }
        }

        """
        return Data(text.utf8)
    }

    private static func kind(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private static func fail(_ message: String) -> HookInstaller.Failure { HookInstaller.Failure(message: message) }

    /// Makes `workspace/<name>/plan/roe.json` for a new engagement: the folders private to
    /// the user, the file created and never written over, and nothing through a link. The
    /// engagement's authorized time runs from `now` for `hours`; after it 2.2.2 refuses every
    /// action, whether Tellurion is open or not.
    static func create(name: String, targets: [String], exclusions: [String], hours: Int,
                       home: URL = DecepticonEnvironment.home, now: Date = Date()) throws -> Written {
        // Whole seconds, as the file says them: what is compared later is what was written.
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 - clockSlack).rounded(.down))
        let until = Date(timeIntervalSince1970: (now.timeIntervalSince1970 + TimeInterval(hours) * 3600).rounded(.down))
        guard let data = document(name: name, targets: targets, exclusions: exclusions, from: start, until: until) else {
            throw fail("The scope of “\(name)” can't be written as Decepticon reads it.")
        }
        let fm = FileManager.default
        let workspace = home.appendingPathComponent("workspace", isDirectory: true)
        switch kind(workspace) {
        case nil: try fm.createDirectory(at: workspace, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        case .typeDirectory?: break
        default: throw fail("Decepticon's workspace folder is a link or a file, not a folder. Nothing was written.")
        }
        let root = workspace.appendingPathComponent(name, isDirectory: true)
        var madeFolder = false
        switch kind(root) {
        case nil:
            guard mkdir(root.path, 0o700) == 0 else { throw fail("The folder of “\(name)” couldn't be made.") }
            madeFolder = true
        case .typeDirectory? where (try? fm.contentsOfDirectory(atPath: root.path))?.isEmpty == true:
            // An empty folder of that name, as an earlier launch that failed could leave.
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        default:
            throw fail("Decepticon's workspace already has something named “\(name)”. Choose another name.")
        }
        let plan = root.appendingPathComponent("plan", isDirectory: true)
        guard mkdir(plan.path, 0o700) == 0 else {
            if madeFolder { rmdir(root.path) }
            throw fail("The scope folder of “\(name)” couldn't be made.")
        }
        let file = plan.appendingPathComponent("roe.json")
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            rmdir(plan.path)
            if madeFolder { rmdir(root.path) }
            throw fail("The scope file of “\(name)” couldn't be made.")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            unlink(file.path)
            rmdir(plan.path)
            if madeFolder { rmdir(root.path) }
            throw fail("The scope file of “\(name)” couldn't be written.")
        }
        return Written(data: data, madeFolder: madeFolder, until: until)
    }

    /// Whether the engagement's scope file is still, byte for byte, what `create` wrote.
    static func holds(_ written: Written, name: String, home: URL = DecepticonEnvironment.home) -> Bool {
        let file = home.appendingPathComponent("workspace/\(name)/plan/roe.json")
        guard kind(file) == .typeRegular, let data = try? Data(contentsOf: file) else { return false }
        return data == written.data
    }

    /// Takes away what `create` made, after a launch in which nothing was started. Only while
    /// it is still exactly that: a folder that has anything else in it by now is left as it is.
    static func discard(_ written: Written, name: String, home: URL = DecepticonEnvironment.home) {
        let fm = FileManager.default
        let root = home.appendingPathComponent("workspace/\(name)", isDirectory: true)
        let plan = root.appendingPathComponent("plan", isDirectory: true)
        guard DecepticonLaunch.isName(name), kind(root) == .typeDirectory, kind(plan) == .typeDirectory,
              (try? fm.contentsOfDirectory(atPath: root.path)) == ["plan"],
              (try? fm.contentsOfDirectory(atPath: plan.path)) == ["roe.json"],
              holds(written, name: name, home: home) else { return }
        unlink(plan.appendingPathComponent("roe.json").path)
        rmdir(plan.path)
        if written.madeFolder { rmdir(root.path) }
    }
}
#endif
