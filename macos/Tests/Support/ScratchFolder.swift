import Foundation

/// A new, empty folder for one test, under the system's temporary folder.
enum ScratchFolder {
    /// Makes a folder named `<name>-<a new id>` and returns it. Nothing removes it afterwards:
    /// a test that wants it gone removes it, as before.
    static func make(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Runs `work` in a new folder, given by its real path (as programs report it), and removes
    /// the folder afterwards.
    static func with(_ name: String, _ work: (URL) throws -> Void) throws {
        let folder = try make(name).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder)
    }
}
