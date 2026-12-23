import Foundation
import Testing
@testable import Ghostty

/// A pane on Venice stays on Venice: what's saved for it, and what's typed into it.
struct VeniceCodexTests {
    @Test func aVeniceSessionAsksForAProjectRatherThanStartingAnywhere() {
        #expect(VeniceCodex.needsFolder(nil, home: "/Users/me"))
        #expect(VeniceCodex.needsFolder("", home: "/Users/me"))
        #expect(VeniceCodex.needsFolder("/", home: "/Users/me"))
        #expect(VeniceCodex.needsFolder("/Users/me/", home: "/Users/me"))
        #expect(!VeniceCodex.needsFolder("/Users/me/project", home: "/Users/me"))
    }

    @Test func startingCodexInAVenicePaneGoesThroughTellurion() {
        let adapted = VeniceCodex.adapted("codex\n")
        #expect(adapted.hasPrefix(" "))
        #expect(adapted.hasSuffix("tellurion' venice codex\n") || adapted.hasSuffix("tellurion venice codex\n"))
        #expect(VeniceCodex.adapted(" codex resume abc\n").contains("venice codex resume abc\n"))
        #expect(VeniceCodex.adapted("codex --yolo\n").contains("venice codex --yolo\n"))
    }

    @Test func otherCommandsInAVenicePaneAreLeftAlone() {
        for line in ["claude\n", "codexx\n", "ls\n", "echo codex\n"] {
            #expect(VeniceCodex.adapted(line) == line)
        }
    }

    @Test func aResumePlanFromBeforeVeniceStillLoads() throws {
        let saved = #"{"kind":"codex","surface":"s","cwd":null,"value":"v"}"#
        let entry = try JSONDecoder().decode(ResumeAfterUpdate.Entry.self, from: Data(saved.utf8))
        #expect(entry.venice == nil)
    }

    @Test func aSessionOnVeniceResumesThroughTellurion() {
        var session = ActivitySession(id: "s1", agent: "codex")
        #expect(!session.onVenice)
        session.codexProvider = "openai"
        #expect(!session.onVenice)
        session.codexProvider = VeniceCodex.provider
        #expect(session.onVenice)
        let line = VeniceCodex.resumeLine("s1")
        #expect(line.hasPrefix(" "))
        #expect(line.hasSuffix(" venice codex resume s1\n"))
    }
}
