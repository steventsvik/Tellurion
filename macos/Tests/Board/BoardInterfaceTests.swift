import AppKit
import Testing
@testable import Ghostty

/// The board's controls: one list of what can be added, tools and layouts with keys and
/// symbols of their own.
struct BoardInterfaceTests {
    @Test func everySymbolExists() {
        let symbols = BoardLayout.allCases.map(\.symbol) + BoardAddition.allCases.map(\.symbol)
            + BoardTool.allCases.map(\.symbol) + [BoardLayout.showEverythingSymbol]
        for symbol in symbols {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
        }
    }

    /// Fit to Window resizes the tiles; Show Everything only zooms. They looked the same.
    @Test func layoutsDontShareASymbolWithZoom() {
        let symbols = BoardLayout.allCases.map(\.symbol)
        #expect(Set(symbols).count == symbols.count)
        #expect(!symbols.contains(BoardLayout.showEverythingSymbol))
        #expect(BoardTool.fit.symbol == BoardLayout.showEverythingSymbol)
    }

    @Test func layoutKeysAreOneToSixInMenuOrder() {
        #expect(BoardLayout.allCases.map(\.key) == ["1", "2", "3", "4", "5", "6"])
        #expect(BoardLayout.grid.keys == "⌥⌘1")
    }

    /// By where the key is, so the layouts work on keyboards that need Shift for a digit.
    @Test func layoutDigitsComeFromTheKeyNotTheCharacter() {
        #expect(BoardLayout.digit(keyCode: 18) == "1")
        #expect(BoardLayout.digit(keyCode: 22) == "6")
        #expect(BoardLayout.digit(keyCode: 23) == "5")
        #expect(BoardLayout.digit(keyCode: 46) == nil)
    }

    /// A right-click lists what it places apart from what opens a panel first.
    @Test func documentAndOrchestratorAreNotPlaced() {
        let unplaced = BoardAddition.allCases.filter { !$0.isPlaced }
        #expect(unplaced == [.document, .orchestrator])
    }

    @Test func toolKeysAreDistinct() {
        let keys = BoardTool.allCases.map(\.key)
        #expect(Set(keys).count == keys.count)
    }

    /// Group and Show Everything act at once: they're toolbar buttons, not tools to click with.
    @Test func paletteHoldsOnlyToolsThatWaitForAClick() {
        #expect(!BoardTool.palette.contains(.group))
        #expect(!BoardTool.palette.contains(.fit))
        #expect(BoardTool.palette.first == .select)
        let available = BoardTool.palette.filter { $0.available }
        #expect(available == BoardTool.palette)
    }

    @Test func additionsHaveDistinctNames() {
        let titles = BoardAddition.allCases.map(\.title)
        #expect(Set(titles).count == titles.count)
    }

    /// A terminal and agents have their own buttons beside the Add menu, and a label needs a
    /// place; a right-click has a place, so it offers them all.
    @Test func toolbarLeavesOutWhatHasItsOwnButton() {
        let toolbar = BoardAddition.forToolbar
        #expect(!toolbar.contains(.terminal) && !toolbar.contains(.agent) && !toolbar.contains(.label))
        #expect(BoardAddition.forCanvas.contains(.terminal) && BoardAddition.forCanvas.contains(.agent))
        let canvas = BoardAddition.forCanvas
        #expect(toolbar.filter { canvas.contains($0) } == toolbar)
    }

    /// Both menus are the offered ones: a feature switched off is in neither.
    @Test func menusListOnlyWhatIsOffered() {
        let offered = BoardAddition.allCases.filter { $0.isOffered }
        #expect(BoardAddition.forCanvas == offered)
        #expect(BoardAddition.forToolbar.filter { offered.contains($0) } == BoardAddition.forToolbar)
    }

    /// A page that closes gives the keyboard back to the terminal only when nothing else took
    /// it: picking a note in the list under a page must leave the cursor in the note.
    @MainActor @Test func aClosingPageLeavesTheKeyboardWhereItWasPut() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let note = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        window.contentView?.addSubview(note)
        window.makeFirstResponder(nil)
        #expect(PageHost.keyboardIsFree(in: window))
        window.makeFirstResponder(note)
        #expect(!PageHost.keyboardIsFree(in: window), "the note has the keyboard, so it keeps it")
        window.makeFirstResponder(nil)
        #expect(PageHost.keyboardIsFree(in: window))
    }

    /// A field of the page itself had the cursor (Search sessions): once the page has gone the
    /// keyboard is free again, so the terminal gets it back.
    @MainActor @Test func aPageFieldThatHasGoneLeavesTheKeyboardFree() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        #expect(!PageHost.keyboardIsFree(in: window))
        field.removeFromSuperview()
        #expect(PageHost.keyboardIsFree(in: window))
    }
}
