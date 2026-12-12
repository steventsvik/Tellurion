#if os(macOS)
import Foundation

/// Puts the folder that holds `tellurion` and `localhost` on the PATH every terminal starts
/// with, so they can be run by name: agents are told to run `tellurion task create …`, not a
/// path. It goes last, so it never takes the place of a command the user already has.
enum CommandPath {
    /// `path` with `folder` added at the end, unless it is there already or can't be one entry.
    static func adding(_ folder: String, to path: String?) -> String {
        let path = (path ?? "").isEmpty ? "/usr/bin:/bin:/usr/sbin:/sbin" : (path ?? "")
        guard !folder.isEmpty, !folder.contains(":"), folder.hasPrefix("/") else { return path }
        let entries = path.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        return entries.contains(folder) ? path : path + ":" + folder
    }

    /// Called once at launch, before any terminal starts, so they all inherit it.
    static func install() {
        let current = ProcessInfo.processInfo.environment["PATH"]
        setenv("PATH", adding(HookInstaller.binFolder.path, to: current), 1)
    }
}
#endif
