import Testing
@testable import Ghostty

struct CommandPathTests {
    private let bin = "/opt/example/.ghostty-extreme/bin"

    @Test func theFolderGoesLastSoItNeverTakesACommandsPlace() {
        #expect(CommandPath.adding(bin, to: "/usr/bin:/bin") == "/usr/bin:/bin:\(bin)")
        #expect(CommandPath.adding(bin, to: "/opt/homebrew/bin:/usr/bin").hasSuffix(":\(bin)"))
    }

    @Test func itIsAddedOnce() {
        let once = CommandPath.adding(bin, to: "/usr/bin:/bin")
        #expect(CommandPath.adding(bin, to: once) == once)
        #expect(CommandPath.adding(bin, to: "\(bin):/usr/bin") == "\(bin):/usr/bin")
        // A longer folder that only starts the same is not the same entry.
        #expect(CommandPath.adding(bin, to: "\(bin)2:/usr/bin") == "\(bin)2:/usr/bin:\(bin)")
    }

    @Test func aMissingPathStillHasTheSystemsFolders() {
        #expect(CommandPath.adding(bin, to: nil) == "/usr/bin:/bin:/usr/sbin:/sbin:\(bin)")
        #expect(CommandPath.adding(bin, to: "") == "/usr/bin:/bin:/usr/sbin:/sbin:\(bin)")
    }

    @Test func aFolderThatCantBeOneEntryIsLeftOut() {
        for odd in ["", "/tmp/a:/tmp/evil", "relative/bin", "."] {
            #expect(CommandPath.adding(odd, to: "/usr/bin") == "/usr/bin", "\(odd)")
        }
        // An empty entry in the user's PATH (the current folder, to a shell) is kept as it was.
        #expect(CommandPath.adding(bin, to: "/usr/bin::/bin") == "/usr/bin::/bin:\(bin)")
    }
}
