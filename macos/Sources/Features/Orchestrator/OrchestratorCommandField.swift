#if os(macOS)
import AppKit
import SwiftUI

/// The board's bar's text field (and an orchestrator's): Return sends, ↑ recalls, Escape goes back to
/// the board, @ lists the tiles, and holding Space in an empty field dictates. Where `onImages`
/// is set, pasting a picture hands it over instead of pasting (see BoardFieldEditor).
struct OrchestratorCommandField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// The board it's on; nil for an orchestrator's field in a window of its own.
    let controller: BoardController?
    /// An orchestrator's field: @ lists only these tiles, and ⌘L stays with the bar.
    var mentions: Set<UUID>?
    /// Off a board: the names @ lists, each with what it says when pointed at.
    var names: (() -> [(label: String, tip: String?)])?
    /// Takes the pictures pasted into the field, if it takes any.
    var onImages: (([ImageAttachment]) -> Void)?
    let onSubmit: () -> Void
    let onRecall: () -> Void
    let onHold: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = BoardAssistantTextField()
        field.onImages = onImages
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13.5)
        field.textColor = Tellurion.chrome.text.nsColor
        field.lineBreakMode = .byTruncatingHead
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setAccessibilityLabel(mentions == nil ? "Ask the board" : "Command the orchestrator")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        context.coordinator.field = field
        if mentions == nil {
            controller?.assistantField = field
        } else {
            field.font = .systemFont(ofSize: 12.5)
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        (field as? BoardAssistantTextField)?.onImages = onImages
        if field.stringValue != text { field.stringValue = text }
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: Tellurion.chrome.dim.nsColor, .font: NSFont.systemFont(ofSize: mentions == nil ? 13.5 : 12.5),
        ])
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: OrchestratorCommandField
        weak var field: NSTextField? {
            didSet { installMonitor() }
        }
        private var monitor: Any?
        /// Space is down in an empty field; after a moment it starts dictation.
        private var holding = false
        private var dictating = false
        private var hold: DispatchWorkItem?
        private var lastLength = 0

        init(_ parent: OrchestratorCommandField) {
            self.parent = parent
        }

        deinit { removeMonitor() }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private var editing: Bool {
            guard let field, let editor = field.currentEditor() else { return false }
            return field.window?.firstResponder === editor
        }

        private func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                // Letting go of Space always counts while holding, even if focus moved away.
                guard let self, event.keyCode == 49, event.window === self.field?.window,
                      self.editing || (event.type == .keyUp && self.holding),
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return event }
                return self.space(event)
            }
        }

        private func space(_ event: NSEvent) -> NSEvent? {
            if event.type == .keyDown {
                if holding { return nil }
                guard field?.stringValue.isEmpty == true, !event.isARepeat else { return event }
                holding = true
                let work = DispatchWorkItem { [weak self] in
                    self?.dictating = true
                    self?.parent.onHold(true)
                }
                hold = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
                return nil
            }
            guard holding else { return event }
            holding = false
            if dictating {
                dictating = false
                parent.onHold(false)
            } else {
                hold?.cancel()
            }
            return nil
        }

        /// Focus left the bar mid-hold: stop listening rather than wait for a Space that won't come.
        func controlTextDidEndEditing(_ notification: Notification) {
            guard holding else { return }
            holding = false
            hold?.cancel()
            if dictating {
                dictating = false
                parent.onHold(false)
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field else { return }
            let value = field.stringValue
            parent.text = value
            defer { lastLength = value.count }
            // Typed "@" at the start or after a space: pick a tile.
            guard value.count == lastLength + 1, let editor = field.currentEditor() as? NSTextView else { return }
            let caret = editor.selectedRange().location
            let string = value as NSString
            guard caret >= 1, string.substring(with: NSRange(location: caret - 1, length: 1)) == "@",
                  caret == 1 || string.substring(with: NSRange(location: caret - 2, length: 1)) == " " else { return }
            showTiles(in: editor, at: caret)
        }

        private func showTiles(in editor: NSTextView, at caret: Int) {
            guard let board = parent.controller else { return showNames(in: editor, at: caret) }
            let only = parent.mentions
            let tiles = board.tileLabels().filter { only?.contains($0.id) ?? true }
            let groups = only == nil ? board.model.groups : []
            guard let field, !tiles.isEmpty || !groups.isEmpty else { return }
            let menu = NSMenu()
            // Groups first: @Backend reaches every tile in it.
            for group in groups {
                let item = NSMenuItem(title: group.name, action: #selector(pick(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = group.name
                item.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
                item.toolTip = "Every tile in \(group.name) (\(group.tiles.count))"
                menu.addItem(item)
            }
            if !groups.isEmpty, !tiles.isEmpty { menu.addItem(.separator()) }
            for tile in tiles {
                let item = NSMenuItem(title: tile.label, action: #selector(pick(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = tile.label
                if let info = VerticalTabsAgents.shared.info(for: tile.surface) {
                    item.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil)
                    item.toolTip = info.activity.label
                }
                menu.addItem(item)
            }
            let glyph = editor.firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
            let inWindow = field.window?.convertPoint(fromScreen: glyph.origin) ?? .zero
            menu.popUp(positioning: nil, at: field.convert(inWindow, from: nil), in: field)
        }

        /// The same menu off a board, from `names`.
        private func showNames(in editor: NSTextView, at caret: Int) {
            guard let field, let names = parent.names?(), !names.isEmpty else { return }
            let menu = NSMenu()
            for name in names {
                let item = NSMenuItem(title: name.label, action: #selector(pick(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = name.label
                item.toolTip = name.tip
                menu.addItem(item)
            }
            let glyph = editor.firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
            let inWindow = field.window?.convertPoint(fromScreen: glyph.origin) ?? .zero
            menu.popUp(positioning: nil, at: field.convert(inWindow, from: nil), in: field)
        }

        @objc private func pick(_ item: NSMenuItem) {
            guard let label = item.representedObject as? String, let field,
                  let editor = field.currentEditor() as? NSTextView else { return }
            field.window?.makeFirstResponder(field)
            editor.insertText(label + " ", replacementRange: editor.selectedRange())
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.moveUp(_:)):
                parent.onRecall()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                guard let board = parent.controller else { return false }
                if let surface = board.focusedSurface ?? board.model.focused?.value {
                    Ghostty.moveFocus(to: surface)
                } else {
                    control.window?.makeFirstResponder(board.canvas)
                }
                return true
            default:
                return false
            }
        }
    }
}

/// The bar's and the orchestrators' text field; it edits with BoardFieldEditor.
final class BoardAssistantTextField: NSTextField {
    /// Takes the pictures pasted into the field; nil where the field takes text only.
    var onImages: (([ImageAttachment]) -> Void)?
    /// Its field editor, handed to the window when it starts editing.
    private(set) lazy var editor: BoardFieldEditor = {
        let editor = BoardFieldEditor()
        editor.isFieldEditor = true
        return editor
    }()

    var acceptsImages: Bool { onImages != nil }

    /// The pasteboard's pictures become attachments; true when there were any.
    @discardableResult
    func attach(from pasteboard: NSPasteboard) -> Bool {
        guard let onImages else { return false }
        let images = ImageAttachment.read(from: pasteboard)
        guard !images.isEmpty else { return false }
        onImages(images)
        return true
    }
}

/// The field editor behind BoardAssistantTextField: a pasted picture attaches to a field that
/// takes pictures; text pastes as it always did.
final class BoardFieldEditor: NSTextView {
    /// Tests: how many pastes reached a field editor.
    static var pastes = 0

    /// The field being edited. AppKit sets the field as the editor's delegate, which Swift's
    /// type of `delegate` doesn't show, so the cast goes through AnyObject.
    private var field: BoardAssistantTextField? { delegate.map { $0 as AnyObject } as? BoardAssistantTextField }

    override func paste(_ sender: Any?) {
        Self.pastes += 1
        if let field, field.attach(from: .general) { return }
        super.paste(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), let field, field.acceptsImages,
           ImageAttachment.mayHoldImages(.general) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }
}
#endif
