import Foundation
import Testing
@testable import Ghostty

/// Smaller holes closed after the second security pass, one test each.
struct LowFindingTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("low-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aProjectFileThatWouldRunIsNotOpened() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: notes)
        #expect(!ProjectFileOpen.wouldRun(notes.path))
        // Was: double-clicking one of these opened it, and so ran it.
        let script = folder.appendingPathComponent("setup.command")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        #expect(ProjectFileOpen.wouldRun(script.path))
        let marked = folder.appendingPathComponent("tool")
        try Data("#!/bin/sh\n".utf8).write(to: marked)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: marked.path)
        #expect(ProjectFileOpen.wouldRun(marked.path))
        // A link is judged by what it leads to.
        let link = folder.appendingPathComponent("readme.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: script)
        #expect(ProjectFileOpen.wouldRun(link.path))
        #expect(ProjectFileOpen.wouldRun(folder.appendingPathComponent("gone").path))
    }

    @Test func aListedSkillNamesOneRepositoryOrSiteAndOneSkill() {
        #expect(ListedSkill.isListable(source: "owner/repo", skillId: "writing"))
        #expect(ListedSkill.isListable(source: "skills.example.com", skillId: "writing"))
        for (source, skill) in [("owner/repo", "../other"), ("owner/repo", "a/b"), ("owner/..", "x"), ("../repo", "x"),
                                ("owner/repo/more", "x"), ("example.com:8080", "x"), ("user@example.com", "x"),
                                ("127.0.0.1", "x"), ("localhost", "x"), ("example..com", "x"), ("owner/repo", "..")] {
            #expect(!ListedSkill.isListable(source: source, skillId: skill), "\(source) \(skill)")
        }
    }

    @Test func aSkillFileIsReadOnlyAsAPlainFileAndOnlyItsStart() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("SKILL.md")
        try Data(String(repeating: "a", count: SkillInventory.mostSkillText + 500).utf8).write(to: file)
        #expect(SkillInventory.skillText(file.path)?.utf8.count == SkillInventory.mostSkillText)
        // Was: a SKILL.md that is a link to something endless was read whole.
        #expect(SkillInventory.skillText(folder.path) == nil)
        let endless = folder.appendingPathComponent("LINK.md")
        try FileManager.default.createSymbolicLink(at: endless, withDestinationURL: URL(fileURLWithPath: "/dev/zero"))
        #expect(SkillInventory.skillText(endless.path) == nil)
    }

    @Test func thePhonesScreenCarriesNoSecondSetOfControlCharacters() {
        #expect(PhoneServer.withoutC1("plain \u{1b}[1mbold") == "plain \u{1b}[1mbold")
        #expect(PhoneServer.withoutC1("a\u{9b}31mb\u{9d}52;c;x\u{9c}") == "a31mb52;c;x")
        #expect(PhoneServer.withoutC1("żółw 🐢") == "żółw 🐢")
    }

    @Test func aSavedDiagnosticKeepsItsStacksAndLosesItsFreeText() throws {
        let payload: [String: Any] = ["crashDiagnostics": [["diagnosticMetaData": ["exceptionReason": "secret path", "signal": 6,
                                                                                    "terminationReason": "x"],
                                                            "callStackTree": ["frames": [1, 2]]]]]
        let cleaned = AppHealth.withoutFreeText(try JSONSerialization.data(withJSONObject: payload))
        let text = String(decoding: cleaned, as: UTF8.self)
        #expect(!text.contains("secret path") && !text.contains("terminationReason"))
        #expect(text.contains("callStackTree") && text.contains("signal"))
        #expect(String(decoding: AppHealth.withoutFreeText(Data("not json".utf8)), as: UTF8.self) == "{}")
    }

    @Test func aDocumentTooBigToLayOutIsShownAsText() {
        #expect(MarkdownHTML.bounded("# Title\n\nSome *words*.").contains("<h1"))
        // Was: one very long line of brackets kept the main thread busy for minutes.
        let long = String(repeating: "[", count: MarkdownHTML.longestLine + 1)
        let shown = MarkdownHTML.bounded(long)
        #expect(shown.contains("<pre>") && !shown.contains("<h1"))
        #expect(MarkdownHTML.bounded("<script>" + long).contains("&lt;script&gt;"))
    }

    @Test func onlyThePlanTheAppWroteIsCarriedOut() {
        let plan = Data(#"{"saved":0,"entries":[]}"#.utf8)
        #expect(ResumeAfterUpdate.seal(plan) == ResumeAfterUpdate.seal(plan))
        #expect(ResumeAfterUpdate.seal(plan) != ResumeAfterUpdate.seal(plan + Data(" ".utf8)))
        #expect(ResumeAfterUpdate.seal(plan).count == 64)
    }
}
