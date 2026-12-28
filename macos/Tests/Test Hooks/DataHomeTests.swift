import Foundation
import Testing
@testable import Ghostty

/// The guard that keeps tests out of the user's own `~/.ghostty-extreme`. "The user" here is a
/// folder made for the test; the real one is only ever named, to deny it to the app started below.
struct DataHomeTests {
    private let scratch: URL
    private let user: String

    init() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("data-home-\(UUID().uuidString)", isDirectory: true)
        user = scratch.appendingPathComponent("user").path
        try FileManager.default.createDirectory(atPath: user + "/.ghostty-extreme/boards", withIntermediateDirectories: true)
    }

    private func refuses(_ testHome: String?, _ launch: DataHome.Launch) -> Bool {
        if case .refuse = DataHome.choose(testHome: testHome, userHome: user, launch: launch) { return true }
        return false
    }

    /// A released app: no test switches in it.
    private func released(_ program: String, id: String? = DataHome.installedID) -> DataHome.Launch {
        .init(bundleID: id, program: program)
    }

    private func built(_ program: String = "/Applications/Tellurion.app/Contents/MacOS/ghostty", id: String? = DataHome.installedID,
                       switches: [String] = []) -> DataHome.Launch {
        .init(bundleID: id, isTestBuild: true, switches: switches, program: program)
    }

    @Test(arguments: [
        "/Applications/Tellurion.app", "/Applications/Utilities/My Terminal.app", "/Volumes/Tellurion/Tellurion.app",
        "/Volumes/Other Drive/Apps/Tellurion.app", "/Users/someone/Downloads/Tellurion.app", "/Users/someone/Desktop/Tellurion 2.app",
        "/private/var/folders/ab/cd/X/AppTranslocation/0F1E2D3C/d/Tellurion.app",
    ])
    func aReleasedAppOpensFromAnywhere(_ app: String) {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let program = app + "/Contents/MacOS/ghostty"
        // A fork ships its own id, and a program started through a link has no bundle.
        for id in [DataHome.installedID, "com.example.fork", DataHome.installedID + ".mine", nil] {
            #expect(DataHome.choose(testHome: nil, userHome: user, launch: released(program, id: id)) == .use(user))
        }
    }

    @Test func aReleasedAppStillRefusesToHostTests() {
        defer { try? FileManager.default.removeItem(at: scratch) }
        var launch = released("/Applications/Tellurion.app/Contents/MacOS/ghostty")
        launch.hostsTests = true
        #expect(refuses(nil, launch))
    }

    @Test func everyKindOfTestIsRefusedWithoutAFolderOfItsOwn() {
        defer { try? FileManager.default.removeItem(at: scratch) }
        #expect(refuses(nil, .init(bundleID: DataHome.installedID, hostsTests: true)))
        for id in [".debug", ".test20", "-test"].map({ DataHome.installedID + $0 }) + ["com.steventsvik.Ghostty-Extreme.test"] {
            #expect(refuses(nil, built(id: id)), "\(id)")
        }
        // The last is the app a UI test starts: XCTest is in the test's process, not in this one.
        for name in ["TELLURION_TEST_BOARD", "GHOSTTY_USER_DEFAULTS_SUITE"] { #expect(refuses(nil, built(switches: [name])), "\(name)") }
    }

    /// Someone who builds the app has its id: it is told by where it is.
    @Test func aBuildIsTheInstalledAppOnceItIsInApplications() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let program = "/Tellurion.app/Contents/MacOS/ghostty"
        for folder in ["/Applications", "/Applications/Terminals", user + "/Applications"] {
            #expect(DataHome.choose(testHome: nil, userHome: user, launch: built(folder + program)) == .use(user))
        }
        let elsewhere = built(user + "/work/macos/build/ReleaseLocal" + program)
        #expect(refuses(nil, elsewhere))
        #expect(elsewhere.advice(userHome: user).contains("copy it to your Applications folder"))
        // Moving a test copy wouldn't help, so it isn't suggested.
        let copy = DataHome.installedID + ".test20"
        #expect(!built(id: copy).advice(userHome: user).contains("Applications"))
        #expect(!built(user + "/work" + program, id: copy).advice(userHome: user).contains("Applications"))
        // The `ghostty` command is a link to the app's program.
        let installed = user + "/Applications" + program
        try FileManager.default.createDirectory(atPath: (installed as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: installed))
        try FileManager.default.createSymbolicLink(atPath: user + "/ghostty", withDestinationPath: installed)
        #expect(DataHome.choose(testHome: nil, userHome: user, launch: built(user + "/ghostty", id: nil)) == .use(user))
    }

    /// The guide's build command makes a build with the test switches, a fork's with its own id.
    @Test func aForksBuildFollowsTheSameRuleAsOurs() {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let program = "/Fork.app/Contents/MacOS/ghostty"
        for id in ["com.example.fork", "com.steventsvik.other"] {
            for folder in ["/Applications", user + "/Applications"] {
                #expect(DataHome.choose(testHome: nil, userHome: user, launch: built(folder + program, id: id)) == .use(user))
            }
            let elsewhere = built(user + "/work/macos/build/ReleaseLocal" + program, id: id)
            #expect(refuses(nil, elsewhere))
            #expect(elsewhere.advice(userHome: user).contains("copy it to your Applications folder"))
            #expect(refuses(nil, built("/Applications" + program, id: id, switches: ["TELLURION_TEST_BOARD"])))
        }
    }

    /// Using a design writes to the Ghostty config: a test's own, not the user's.
    @Test func aDesignIsWrittenUnderTheTestHome() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let home = try #require(TestHooks.home)
        let test = GhosttyDesignConfig.configFile(environment: ["HOME": user], testHome: home)
        #expect(test.path.hasPrefix(home + "/"))
        let usual = GhosttyDesignConfig.configFile(environment: ["XDG_CONFIG_HOME": user + "/.config"], testHome: nil)
        #expect(!usual.path.hasPrefix(home + "/"))
    }

    @Test func aTestWithAFolderOfItsOwnUsesIt() {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let own = scratch.appendingPathComponent("own").path
        // Whether or not it's there yet.
        #expect(DataHome.choose(testHome: own, userHome: user, launch: .init(hostsTests: true)) == .use(own))
        try? FileManager.default.createDirectory(atPath: own + "/.ghostty-extreme", withIntermediateDirectories: true)
        #expect(DataHome.choose(testHome: own, userHome: user, launch: .init(hostsTests: true)) == .use(own))
    }

    @Test func aFolderThatLeadsBackToTheUsersIsRefused() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let files = FileManager.default
        let link = scratch.appendingPathComponent("link").path
        try files.createSymbolicLink(atPath: link, withDestinationPath: user)
        let linkedInside = scratch.appendingPathComponent("linked-inside").path
        try files.createDirectory(atPath: linkedInside, withIntermediateDirectories: true)
        try files.createSymbolicLink(atPath: linkedInside + "/.ghostty-extreme", withDestinationPath: user + "/.ghostty-extreme")
        // One folder of it, and the other folder the app keeps files in.
        let linkedChild = scratch.appendingPathComponent("linked-child").path
        try files.createDirectory(atPath: linkedChild + "/.ghostty-extreme", withIntermediateDirectories: true)
        try files.createSymbolicLink(atPath: linkedChild + "/.ghostty-extreme/boards", withDestinationPath: user + "/.ghostty-extreme/boards")
        let linkedSupport = scratch.appendingPathComponent("linked-support").path
        let support = "/Library/Application Support"
        try files.createDirectory(atPath: user + support + "/GhosttyEXTREME", withIntermediateDirectories: true)
        try files.createDirectory(atPath: linkedSupport + "/Library", withIntermediateDirectories: true)
        try files.createSymbolicLink(atPath: linkedSupport + support, withDestinationPath: user + support)
        for home in [linkedChild, linkedChild + "/.ghostty-extreme/boards/new/deep", linkedSupport,
                     user, user + "/", user + "/../user", link, linkedInside, user + "/.ghostty-extreme",
                     user + "/.ghostty-extreme/boards", user + "/.ghostty-extreme/not-there-yet", "relative/folder"] {
            #expect(refuses(home, .init(hostsTests: true)), "\(home)")
            #expect(refuses(home, released("/Applications/Tellurion.app/Contents/MacOS/ghostty")), "\(home)")
        }
    }

    /// This run, and everything the app tidies, prunes or saves over as it launches.
    @Test func whatALaunchTidiesIsUnderTheTestHome() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let home = try #require(TestHooks.home)
        #expect(DataHome.Launch.current.hostsTests)
        #expect(DataHome.path == home)
        let places = [
            AgentTools.root.path, AgentTools.supportFolder.path, HookInstaller.hooksFolder.path, HookInstaller.binFolder.path,
            // Runs past the newest fifty, and older than a month.
            OrchestratorJournal.folder.path,
            // Saved without the terminals that didn't come back.
            ClassicOrchestratorStore.standard.file.path,
            // Status files, restart notes and old logs; requests nobody waited for.
            LocalhostSessions.directory.path, AgentControl.directory.path,
            // The note that the app is running, and its reports.
            AppHealth.folder.path, AppHealth.runningFile.path,
            // Addresses of servers that are gone.
            AppleModelServer.infoFile.path, VeniceAccount.proxyInfoFile.path,
            BoardStore.folder.path, DesignStore.folder.path, Journal.folder.path, StandingAgents.root.path, ScheduledStore.folder.path,
            // These three were put together by hand and went to the real folder whatever the test home.
            Housekeeping.historyURL.path, Housekeeping.startedColima.path,
        ] + AgentTools.promptFolders.map { AgentTools.root.appendingPathComponent($0).path }
        for place in places { #expect(place.hasPrefix(home + "/"), "\(place)") }

        let project = scratch.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let shadow = try #require(ReviewInbox.shadowRepo(for: project.path))
        #expect(shadow.hasPrefix(home + "/"))
    }

    /// The app itself, started as a test copy whose test home was forgotten, says so and quits.
    /// The system denies it writing in the home folder, and reading the app's, all the while, so a broken guard can't do harm here:
    /// the app would keep running, and fail this by still being there.
    @Test(.enabled(if: Bundle.main.bundleIdentifier != DataHome.installedID, "it would start as the installed app"))
    func theAppQuitsRatherThanUseTheRealFolder() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let program = try #require(Bundle.main.executablePath)
        let real = NSHomeDirectory() + "/.ghostty-extreme"
        let support = NSHomeDirectory() + "/Library/Application Support/GhosttyEXTREME"
        for home in [nil, NSHomeDirectory()] {
            let app = Process()
            app.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            app.arguments = ["-p", "(version 1)(allow default)(deny file-write* (subpath \"\(NSHomeDirectory())\"))"
                + "(deny file-read-data (subpath \"\(real)\") (subpath \"\(support)\"))", program]
            app.environment = ["PATH": "/usr/bin:/bin", "HOME": scratch.path].merging(home.map { ["TELLURION_TEST_HOME": $0] } ?? [:]) { $1 }
            let errors = Pipe()
            app.standardError = errors
            app.standardOutput = FileHandle.nullDevice
            try app.run()
            let end = Date().addingTimeInterval(20)
            while app.isRunning, Date() < end { usleep(50_000) }
            let quit = !app.isRunning
            if !quit { kill(app.processIdentifier, SIGKILL) }
            app.waitUntilExit()
            #expect(quit, "the app kept running on the real folder")
            #expect(app.terminationReason == .exit && app.terminationStatus == DataHome.refused)
            let said = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            #expect(said.contains("Tellurion won't start") && said.contains("TELLURION_TEST_HOME"))
        }
    }
}
