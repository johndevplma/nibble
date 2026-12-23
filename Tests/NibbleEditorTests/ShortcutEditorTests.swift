import AppKit
import NibbleCore
import Testing
@testable import NibbleEditor

/// Synchronous on the main actor: the shared map is back to the defaults before other tests run.
@MainActor @Suite struct ShortcutEditorTests {
    private func press(_ c: NoteEditorController, _ chars: String, _ mods: NSEvent.ModifierFlags) -> Bool {
        c.textView.performKeyEquivalent(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
            characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!)
    }

    @Test func editorFollowsChangedShortcuts() {
        defer { NoteTextView.shortcuts = ShortcutMap() }
        let c = NoteEditorController(scrollPastEnd: false)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = c.textView
        w.makeFirstResponder(c.textView)
        c.textView.insertText("Title\nword", replacementRange: NSRange(location: 0, length: 0))
        let word = NSRange(location: 6, length: 4)

        NoteTextView.shortcuts.set(KeyCombo("j"), for: .bold)
        c.textView.setSelectedRange(word)
        #expect(press(c, "b", .command) == false)
        #expect(c.textView.string == "Title\nword")
        #expect(press(c, "j", .command))
        #expect(c.textView.string == "Title\n**word**")
    }

    @Test func comboConvertsToAppKit() {
        #expect(KeyCombo("left", [.control, .option]).character == Character(UnicodeScalar(UInt32(NSLeftArrowFunctionKey))!))
        #expect(KeyCombo("n", [.command, .shift]).modifierFlags == [.command, .shift])
    }
}
