#if os(macOS)
import Foundation
import MachO
import OSLog

/// The home folder the app's own files are under (`.ghostty-extreme` in it), decided once.
///
/// Launching the app isn't harmless to those files: it removes old prompts, runs and logs,
/// notes that it's running, and saves the orchestrators without the terminals that didn't come
/// back. So a launch that is a test never gets the user's own folder. It has to be given another
/// with `TELLURION_TEST_HOME`, and without one, or with one that leads back to the user's, the
/// app says why and quits before it has opened a file.
///
/// Installed and opened as usual the app is none of what counts as a test (see `Launch`), and
/// this is the home folder.
enum DataHome {
    /// The one place this name is joined to a home folder: see `AgentTools.root`.
    static let folderName = ".ghostty-extreme"
    /// The app people install. Test copies and Debug builds have another id.
    static let installedID = "com.steventsvik.ghostty-extreme"
    /// The exit code of a launch that was refused (`EX_CONFIG`).
    static let refused: Int32 = 78

    /// The home folder to use. Reading it is what refuses, so nothing gets a path any other way.
    static let path: String = {
        switch choose(testHome: TestHooks.home, userHome: NSHomeDirectory(), launch: .current) {
        case .use(let home): return home
        case .refuse(let why): stop(why)
        }
    }()

    /// Called as the app starts, so a refused launch ends there and not halfway.
    static func check() { _ = path }

    /// What there is to know about how the app was started.
    struct Launch {
        var bundleID: String?
        /// A test bundle is loaded, or about to be, into the app.
        var hostsTests = false
        /// Test switches that are set, in builds that have them.
        var switches: [String] = []
        /// For a build with test switches, which has the installed app's id: where its program is
        /// when that isn't an Applications folder. Someone who builds the app copies it there.
        var buildFolder: String?

        static var current: Launch {
            Launch(bundleID: Bundle.main.bundleIdentifier, hostsTests: loadedXCTest, switches: TestHooks.switchesSet,
                   buildFolder: TestHooks.available ? outsideApplications(Bundle.main.executablePath, userHome: NSHomeDirectory()) : nil)
        }

        /// The program with its links followed (a `ghostty` command is one), if it isn't in Applications.
        static func outsideApplications(_ program: String?, userHome: String) -> String? {
            guard let program = program.map(DataHome.resolved) else { return nil }
            return ["/Applications", userHome + "/Applications"].contains { DataHome.isInside(program, $0) } ? nil : program
        }

        /// Why this is a test, or nil for the installed app opened as usual.
        var test: String? {
            if hostsTests { return "it is running the app's tests" }
            if let bundleID, bundleID != installedID { return "it is a test copy or a Debug build (\(bundleID))" }
            if !switches.isEmpty { return "it was started with \(switches.sorted().joined(separator: ", "))" }
            if let buildFolder { return "it is a build opened outside the Applications folder (\(buildFolder))" }
            return nil
        }

        /// Xcode puts XCTest into the app before its first line runs, and says so in the
        /// environment. Nothing else does.
        private static var loadedXCTest: Bool {
            let environment = ProcessInfo.processInfo.environment
            if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil { return true }
            return (0..<_dyld_image_count()).contains { index in
                guard let name = _dyld_get_image_name(index) else { return false }
                return (String(cString: name) as NSString).lastPathComponent.contains("XCTest")
            }
        }
    }

    enum Choice: Equatable {
        case use(String)
        case refuse(String)
    }

    static func choose(testHome: String?, userHome: String, launch: Launch) -> Choice {
        guard let testHome else {
            guard let test = launch.test else { return .use(userHome) }
            return .refuse("TELLURION_TEST_HOME isn't set, and \(test).")
        }
        guard testHome.hasPrefix("/") else { return .refuse("TELLURION_TEST_HOME has to be a full path, not \(testHome).") }
        let users = userHome + "/" + folderName
        let support = "/Library/Application Support/GhosttyEXTREME"
        let own = testHome + "/" + folderName
        // What's in it may be a link of its own.
        let places = [testHome, own, testHome + support]
            + ((try? FileManager.default.contentsOfDirectory(atPath: own)) ?? []).map { own + "/" + $0 }
        guard !isSame(testHome, userHome), !places.contains(where: { isInside($0, users) || isInside($0, userHome + support) }) else {
            return .refuse("TELLURION_TEST_HOME (\(testHome)) leads to your own files.")
        }
        return .use(testHome)
    }

    /// Whether two paths are one folder, whatever links or letter case they're written with.
    private static func isSame(_ a: String, _ b: String) -> Bool {
        if let first = identity(a), let second = identity(b) { return first == second }
        return resolved(a).lowercased() == resolved(b).lowercased()
    }

    /// Whether `path` is `folder` or somewhere under it.
    fileprivate static func isInside(_ path: String, _ folder: String) -> Bool {
        var url = URL(fileURLWithPath: resolved(path))
        while url.path != "/" {
            if isSame(url.path, folder) { return true }
            url.deleteLastPathComponent()
        }
        return false
    }

    /// The path with its links followed, also when its last parts aren't there yet.
    fileprivate static func resolved(_ path: String) -> String {
        var url = URL(fileURLWithPath: path)
        var missing: [String] = []
        while url.path != "/", !FileManager.default.fileExists(atPath: url.path) {
            missing.insert(url.lastPathComponent, at: 0)
            url.deleteLastPathComponent()
        }
        return missing.reduce(url.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }.standardizedFileURL.path
    }

    /// The file system's own answer to which folder it is, or nil when there is none.
    private static func identity(_ path: String) -> [UInt64]? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return [UInt64(UInt32(bitPattern: info.st_dev)), info.st_ino]
    }

    private static func stop(_ why: String) -> Never {
        let message = "Tellurion won't start: this launch would use your real ~/\(folderName). \(why) "
            + "Set TELLURION_TEST_HOME to an empty folder."
        Logger(subsystem: installedID, category: "DataHome").fault("\(message, privacy: .public)")
        FileHandle.standardError.write(Data((message + "\n").utf8))
        // Not a crash: no crash report, and nothing that runs as the app quits.
        _exit(refused)
    }
}
#endif
