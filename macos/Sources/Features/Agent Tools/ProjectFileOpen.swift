#if os(macOS)
import AppKit

/// Opening a file or folder that a project supplied. A project can hold things that run
/// when opened (`.command`, `.terminal`, an application, anything marked executable), so
/// those are shown in the Finder and the rest go to their usual app.
enum ProjectFileOpen {
    /// Whether opening `path` would run it, going by the same rules as a link clicked in a
    /// terminal. Links are followed first: it's the file at the end that would open.
    static func wouldRun(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isExecutableKey]) else { return true }
        return UntrustedURL.isUnsafeFile(url, resourceValues: values)
    }

    static func open(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if wouldRun(path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
#endif
