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
    /// The app people install. Test copies and Debug builds have an id that goes on from this.
    static let installedID = "com.steventsvik.ghostty-extreme"
    /// The exit code of a launch that was refused (`EX_CONFIG`).
    static let refused: Int32 = 78

    /// The home folder to use. Reading it is what refuses, so nothing gets a path any other way.
    static let path: String = {
        let launch = Launch.current
        switch choose(testHome: TestHooks.home, userHome: NSHomeDirectory(), launch: launch) {
        case .use(let home): return home
        case .refuse(let why): stop(why, tell: launch.byHand && TestHooks.home == nil ? launch.advice(userHome: NSHomeDirectory()) : nil)
        }
    }()

    /// Called as the app starts, so a refused launch ends there and not halfway.
    static func check() { _ = path }

    /// What there is to know about how the app was started.
    struct Launch {
        var bundleID: String?
        /// A test bundle is loaded, or about to be, into the app.
        var hostsTests = false
        /// The build has the test switches (Debug, ReleaseLocal). A released app doesn't, and is
        /// never told by its id or its place: a fork ships its own id, and people open apps from
        /// disk images, Downloads and other drives, under any name.
        var isTestBuild = false
        /// The switches that are set.
        var switches: [String] = []
        /// The app's program.
        var program: String?
        /// Opened from the Finder, the Dock or with `open`, and not by a test with its switches.
        var byHand = false

        static var current: Launch {
            var launch = Launch(bundleID: Bundle.main.bundleIdentifier, hostsTests: loadedXCTest, isTestBuild: TestHooks.available,
                                switches: TestHooks.switchesSet, program: Bundle.main.executablePath)
            // launchd is the parent of what Launch Services opens, and Info.plist adds the variable.
            launch.byHand = getppid() == 1 && !launch.hostsTests && launch.switches.isEmpty
                && ProcessInfo.processInfo.environment["GHOSTTY_MAC_LAUNCH_SOURCE"] == "app"
            return launch
        }

        /// Whether the program, with its links followed (a `ghostty` command is one), is in
        /// Applications, where someone who builds the app copies it.
        func isInstalled(userHome: String) -> Bool {
            guard let program else { return true }
            return ["/Applications", userHome + "/Applications"].contains { DataHome.isInside(program, $0) }
        }

        /// Whether its id goes on from the installed app's, as those of Debug builds and test
        /// copies do. An unrelated one is a fork's, whose builds have the switches too.
        var isTestCopy: Bool {
            guard let bundleID else { return false }
            return bundleID != installedID && bundleID.lowercased().hasPrefix(installedID)
        }

        /// Why this is a test, or nil for the app opened as usual.
        func test(userHome: String) -> String? {
            if hostsTests { return "it is running the app's tests" }
            guard isTestBuild else { return nil }
            if isTestCopy { return "it is a test copy or a Debug build (\(bundleID ?? ""))" }
            if !switches.isEmpty { return "it was started with \(switches.sorted().joined(separator: ", "))" }
            if !isInstalled(userHome: userHome) { return "it is a build opened outside an Applications folder (\(program ?? ""))" }
            return nil
        }

        /// What someone who opened it can do about it.
        func advice(userHome: String) -> String {
            if !isTestCopy, !isInstalled(userHome: userHome) {
                return "This is a build that isn't in an Applications folder. Opened from here it would change the files of the Tellurion "
                    + "you use, so it didn't start.\n\nTo use it, copy it to your Applications folder and open it there. To try it out "
                    + "apart from your own files, start it with TELLURION_TEST_HOME set to an empty folder."
            }
            return "This is a test copy. Opened like this it would change the files of the Tellurion you use, so it didn't start.\n\n"
                + "To try it out, start it with TELLURION_TEST_HOME set to an empty folder."
        }

        /// Xcode puts XCTest into the app before its first line runs, and says so in the
        /// environment. A released app only goes by the first: a variable can be inherited.
        private static var loadedXCTest: Bool {
            let environment = ProcessInfo.processInfo.environment
            if TestHooks.available, ["XCTestConfigurationFilePath", "XCTestBundlePath"].contains(where: { environment[$0] != nil }) { return true }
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
            guard let test = launch.test(userHome: userHome) else { return .use(userHome) }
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

    private static func stop(_ why: String, tell advice: String?) -> Never {
        let message = "Tellurion won't start: this launch would use your real ~/\(folderName). \(why) "
            + "Set TELLURION_TEST_HOME to an empty folder."
        Logger(subsystem: installedID, category: "DataHome").fault("\(message, privacy: .public)")
        FileHandle.standardError.write(Data((message + "\n").utf8))
        // The system shows this one, so nothing of the app has to be running yet. It goes away
        // by itself: `open` in a script looks the same as a double-click.
        if let advice {
            CFUserNotificationDisplayAlert(120, kCFUserNotificationCautionAlertLevel, nil, nil, nil, "Tellurion can't open this copy" as CFString,
                                           advice as CFString, "Quit" as CFString, nil, nil, nil)
        }
        // Not a crash: no crash report, and nothing that runs as the app quits.
        _exit(refused)
    }
}
#endif
