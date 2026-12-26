#if os(macOS)
import AppKit
import Security
import Sparkle
import SwiftUI

/// Opened from its disk image, or straight from Downloads, macOS runs an app from a read-only
/// place. It works there, but can never update itself, and nothing said so. This says so, and
/// moves it to Applications.
enum MoveToApplications {
    enum Place: Equatable { case diskImage, copy }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Where the app runs from, when it can't update itself there.
    static func place(_ bundle: URL = Bundle.main.bundleURL, isReadOnly: (URL) -> Bool = isReadOnly) -> Place? {
        // macOS runs a downloaded app that hasn't been moved from a hidden read-only copy.
        if bundle.pathComponents.contains("AppTranslocation") { return .copy }
        return bundle.path.hasPrefix("/Volumes/") && isReadOnly(bundle) ? .diskImage : nil
    }

    static func isReadOnly(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    /// The Applications folder this account can write to: everyone's, or its own.
    static func folder(shared: URL = URL(fileURLWithPath: "/Applications"), own: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")) -> URL {
        FileManager.default.isWritableFile(atPath: shared.path) ? shared : own
    }

    /// Copies the app into `folder`. One that's already there stays as it is, and is the answer
    /// unless it's older than this one.
    static func copy(_ bundle: URL, into folder: URL, isGenuine: (URL) -> Bool = isGenuine) throws -> URL {
        let files = FileManager.default, to = folder.appendingPathComponent("Tellurion.app")
        // Asked of the item itself, so a link that leads nowhere counts too.
        if (try? files.attributesOfItem(atPath: to.path)) != nil {
            // A link back to a place like this one would only open the same copy again.
            guard isGenuine(to), place(to.resolvingSymlinksInPath()) == nil else { throw Failure("There's another app called Tellurion in \(folder.path). Move it away first.") }
            if let there = version(of: to), let new = version(of: bundle), isOlder(there, than: new) {
                throw Failure("\(folder.path) has an older Tellurion, \(there). Quit it if it's open, put this one in its place in Finder, and open that.")
            }
            return to
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appendingPathComponent(".Tellurion-\(UUID().uuidString).app")
        defer { try? files.removeItem(at: new) }
        try files.copyItem(at: bundle, to: new)
        guard isGenuine(new) else { throw Failure("The copy didn't match this app, so it was thrown away. Drag Tellurion to Applications in Finder.") }
        // You've opened it already, past macOS's own check. With the mark of a download still on
        // it, macOS would run the copy from a hidden place too.
        clearDownloadMark(new)
        try files.moveItem(at: new, to: to)
        return to
    }

    /// Read from the file: a `Bundle` remembers what it read first.
    static func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    /// As the updater orders versions.
    static func isOlder(_ one: String, than other: String) -> Bool {
        SUStandardVersionComparator.default.compareVersion(one, toVersion: other) == .orderedAscending
    }

    /// Signed by whoever signed the app that's running, and unchanged since.
    static func isGenuine(_ app: URL) -> Bool {
        var me: SecCode?, own: SecStaticCode?, asked: SecRequirement?, other: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &own) == errSecSuccess, let own,
              SecCodeCopyDesignatedRequirement(own, [], &asked) == errSecSuccess, let asked,
              SecStaticCodeCreateWithPath(app as CFURL, [], &other) == errSecSuccess, let other else { return false }
        return SecStaticCodeCheckValidity(other, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), asked) == errSecSuccess
    }

    static func clearDownloadMark(_ app: URL) {
        let mark = "com.apple.quarantine"
        removexattr(app.path, mark, XATTR_NOFOLLOW)
        guard let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return }
        for case let file as URL in inside { removexattr(file.path, mark, XATTR_NOFOLLOW) }
    }

    // MARK: Reopening

    /// What opens once this process has ended, while it's being quit for that.
    @MainActor private static var waiting: URL?

    /// Quits, and opens `app` in this one's place. Comes back only when you called the quit off;
    /// then nothing opens later, and nothing is resumed at some other launch.
    @MainActor static func reopen(_ app: URL, prepare: () -> Void = ResumeAfterUpdate.prepare,
                                  quit: () -> Void = { NSApp.terminate(nil) }, calledOff: () -> Void = ResumeAfterUpdate.forget) {
        waiting = app
        prepare()
        quit()
        waiting = nil
        calledOff()
    }

    /// The app is closing for good. Only now is it certain, however long you took to confirm it.
    @MainActor static func quitting(open: (URL) throws -> Void = openAfterQuit) {
        guard let app = waiting else { return }
        waiting = nil
        try? open(app)
    }

    /// Opens `app` once this process has ended. Gives up after a minute, so one that hangs while
    /// quitting doesn't open anything later.
    static func openAfterQuit(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "n=0; while kill -0 \"$1\" 2>/dev/null; do n=$((n+1)); [ $n -gt 300 ] && exit; sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh",
                             String(ProcessInfo.processInfo.processIdentifier), app.path]
        try process.run()
    }
}

/// Says that this copy can't update, and moves it.
struct MoveToApplicationsCard: View {
    let place: MoveToApplications.Place
    var moving = false
    var problem: String?
    let move: () -> Void
    let later: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.plus").foregroundColor(Tellurion.gold).font(.system(size: 15)).accessibilityHidden(true)
                Text("Updates can't reach this copy").font(Tellurion.font(.label, weight: .semibold)).foregroundColor(Tellurion.text)
            }
            Text(place == .diskImage ? "Tellurion is running from its disk image, where it can't be changed. Move it to Applications to get updates."
                : "macOS runs a download that hasn't been moved from a read-only place. Move Tellurion to Applications to get updates.")
                .font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted).fixedSize(horizontal: false, vertical: true)
            if let problem {
                Text(problem).font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Button(moving ? "Moving…" : "Move and Reopen", action: move).buttonStyle(TellurionButtonStyle(prominent: true)).disabled(moving)
                    .help("Your tabs, agents and servers reopen where they were")
                Button("Later", action: later).buttonStyle(TellurionButtonStyle()).disabled(moving)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tellurion.Radius.card).fill(Tellurion.gold.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Tellurion.Radius.card).stroke(Tellurion.gold.opacity(0.45), lineWidth: 1))
        .padding(.horizontal, 10).padding(.top, 10)
    }
}

/// The card in the sidebar, in release builds that run where they can't update. "Later" lasts
/// until the next launch.
struct MoveToApplicationsNotice: View {
    @ObservedObject private var state = State.shared

    @MainActor final class State: ObservableObject {
        static let shared = State()
        @Published var place = Bundle.main.infoDictionary?["GhosttyExtremeRelease"] as? Bool == true ? MoveToApplications.place() : nil
        @Published var moving = false
        @Published var problem: String?

        func move() {
            guard !moving else { return }
            moving = true
            problem = nil
            Task {
                do {
                    let app = try await Task.detached { try MoveToApplications.copy(Bundle.main.bundleURL, into: MoveToApplications.folder()) }.value
                    // Not from this task: quitting may ask you first, and until you answered, nothing
                    // else that waits for the main queue would run.
                    RunLoop.main.perform {
                        MainActor.assumeIsolated {
                            MoveToApplications.reopen(app)
                            self.moving = false
                        }
                    }
                } catch {
                    problem = "It couldn't be moved: \(error.localizedDescription)"
                    moving = false
                }
            }
        }
    }

    var body: some View {
        if let place = state.place {
            MoveToApplicationsCard(place: place, moving: state.moving, problem: state.problem, move: { state.move() }, later: { state.place = nil })
        }
    }
}
#endif
