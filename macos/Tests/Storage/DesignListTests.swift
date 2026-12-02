import Foundation
import Testing
@testable import Ghostty

/// My designs as a list: what the read at launch may add, and what a save keeps.
struct DesignListTests {
    private func design(_ id: String, _ name: String = "One") -> TellurionDesign {
        TellurionDesign(id: id, name: name)
    }

    @Test func oneDeletedWhileTheFolderWasReadDoesNotComeBack() {
        // Saved and deleted as the app started: the read had listed its file already.
        let read = [design("a"), design("b")]
        #expect(DesignStore.merged([], read: read, removed: ["a"]).map(\.id) == ["b"])
        // Without that, it would be listed until the next launch, with no file behind it.
        #expect(DesignStore.merged([], read: read, removed: []).map(\.id) == ["a", "b"])
    }

    @Test func oneSavedWhileTheFolderWasReadIsListedOnceAsSaved() {
        let mine = [design("a", "Newer")]
        let merged = DesignStore.merged(mine, read: [design("a", "Older"), design("b")], removed: [])
        #expect(merged.map(\.id) == ["a", "b"])
        #expect(merged[0].name == "Newer")
        // Deleted, then saved again before the read finished: it's there.
        #expect(DesignStore.merged(mine, read: [design("a", "Older")], removed: nil).map(\.name) == ["Newer"])
    }

    @Test func aDesignWhoseFileWasNotWrittenIsNotListed() {
        let mine = [design("a"), design("b", "Before")]
        #expect(DesignStore.listed(mine, saving: design("c"), written: true).map(\.id) == ["c", "a", "b"])
        #expect(DesignStore.listed(mine, saving: design("b", "After"), written: true).map(\.name) == ["After", "One"])
        // Not written: no new entry, and an older version keeps what its file still says.
        #expect(DesignStore.listed(mine, saving: design("c"), written: false) == mine)
        #expect(DesignStore.listed(mine, saving: design("b", "After"), written: false) == mine)
    }

    @Test func aWriteThatFailsSaysSo() throws {
        // A file where the folder should be: nothing can be written under it.
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("design-list-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let blocked = base.appendingPathComponent("designs")
        try Data("x".utf8).write(to: blocked)
        let log = StoredFile.logger("Tests")
        #expect(!StoredFile.write(json: design("a"), to: blocked.appendingPathComponent("a.json"), what: "a test's design", log: log))
        #expect(StoredFile.write(json: design("a"), to: base.appendingPathComponent("kept/a.json"), what: "a test's design", log: log))
    }
}
