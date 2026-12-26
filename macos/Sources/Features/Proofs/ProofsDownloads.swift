#if os(macOS)
import AppKit

/// What Proofs has downloaded: the proof engine and the shared Mathlib, about 7 GB. The proofs
/// themselves, their ledger and Tellurion's checks of them are never part of it.
struct ProofsDownloads {
    /// What setting up brings in, for the text that says so before it starts.
    static let expected = "about 7 GB"

    var root = Proofs.folder

    /// The folders that hold nothing but downloads. Setting up again brings them back.
    var folders: [URL] {
        [root.appendingPathComponent("engine", isDirectory: true),
         root.appendingPathComponent("workspaces/_base", isDirectory: true)]
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false }
    }

    /// The space they take. Walks a lot of files: call off the main thread.
    func size() -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        return folders.reduce(0) { total, folder in
            var sum = total
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys))
            while let file = files?.nextObject() as? URL {
                guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
                sum += Int64(values.totalFileAllocatedSize ?? 0)
            }
            return sum
        }
    }

    /// Deletes them. Slow: call off the main thread.
    func delete() throws {
        for folder in folders { try FileManager.default.removeItem(at: folder) }
    }
}
#endif
