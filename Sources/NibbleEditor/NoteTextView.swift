import AppKit
import NibbleCore

/// The one editor text view, used by the main window and the popover.
/// Key handling is forwarded to `NoteEditorController`.
public final class NoteTextView: NSTextView {
    weak var controller: NoteEditorController?
    /// Extra height below the text so the last line can scroll up to the top ("scroll past end").
    var scrollPastEnd = false { didSet { if oldValue != scrollPastEnd { setFrameSize(frame.size) } } }

    public override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        if scrollPastEnd, let lm = layoutManager, let tc = textContainer, let clip = enclosingScrollView?.contentView {
            // Recompute from the used rect each time so the extra never accumulates.
            let used = lm.usedRect(for: tc).height + textContainerInset.height * 2
            let line = lm.defaultLineHeight(for: font ?? .systemFont(ofSize: 14))
            size.height = max(clip.bounds.height, used + max(0, clip.bounds.height - line - textContainerInset.height * 2))
        }
        let oldHeight = frame.height
        super.setFrameSize(size)
        if abs(frame.height - oldHeight) > 0.01 { controller?.onHeightChange?() }
    }

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let c = controller { c.columnHandler?.editorDidBecomeFirstResponder(c); DispatchQueue.main.async { c.focusChanged() } }
        return ok
    }

    public override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok, let c = controller { DispatchQueue.main.async { c.focusChanged() } }
        return ok
    }

    /// True while an input method sets or commits marked text (shouldChangeText can't tell that apart from typing).
    /// (A depth: unmarkText calls setMarkedText itself.)
    private var markedTextDepth = 0
    var isSettingMarkedText: Bool { markedTextDepth > 0 }

    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedTextDepth += 1
        defer { markedTextDepth -= 1 }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    /// Committing composed text is part of the composition too.
    public override func unmarkText() {
        markedTextDepth += 1
        defer { markedTextDepth -= 1 }
        super.unmarkText()
    }

    public override func insertNewline(_ sender: Any?) {
        if !hasMarkedText(), controller?.handleReturn() == true { return }
        super.insertNewline(sender)
    }

    /// Up on the first visible line: a multi-pane host may take the caret (to the title above).
    public override func moveUp(_ sender: Any?) {
        if !hasMarkedText(), controller?.handleMoveOut(up: true) == true { return }
        super.moveUp(sender)
    }

    /// Down on the last visible line / ⌘↓ with a collapsed section at the end: the caret goes to
    /// a visible line after it (nothing expands). A multi-pane host may take it first.
    public override func moveDown(_ sender: Any?) {
        if !hasMarkedText(), controller?.handleMoveOut(up: false) == true { return }
        if !hasMarkedText(), controller?.moveDownIntoFinalFold() == true { return }
        if !hasMarkedText() { controller?.expandTruncatedBelowCaret() }
        super.moveDown(sender)
    }

    public override func moveToEndOfDocument(_ sender: Any?) {
        if !hasMarkedText(), controller?.moveBelowFinalFold(truncated: false) == true { return }
        super.moveToEndOfDocument(sender)
    }

    /// ⌘⌫: deletes back to the start of the (logical) line; at the start of a line it joins the
    /// previous one, leaving the caret at its end (like ⌫).
    public override func deleteToBeginningOfLine(_ sender: Any?) {
        guard let (start, caret) = caretAndLineStart() else { return super.deleteToBeginningOfLine(sender) }
        if caret == start { return deleteBackward(sender) }
        deleteBack(to: start, from: caret)
    }

    /// ⌥⌫: deletes the previous word but stops at the start of the line; at the start of a line
    /// it joins the previous one, leaving the caret at its end (like ⌫).
    public override func deleteWordBackward(_ sender: Any?) {
        guard let (start, caret) = caretAndLineStart(), let storage = textStorage else { return super.deleteWordBackward(sender) }
        if caret == start { return deleteBackward(sender) }
        deleteBack(to: max(start, storage.nextWord(from: caret, forward: false)), from: caret)
    }

    /// The caret and its line's start, when there is a plain caret (no selection, no marked text).
    private func caretAndLineStart() -> (Int, Int)? {
        let sel = selectedRange()
        guard sel.length == 0, !hasMarkedText(), let storage = textStorage else { return nil }
        let caret = min(sel.location, storage.length)
        return (TextLines.lineRange(in: storage.string as NSString, at: caret).range.location, caret)
    }

    private func deleteBack(to start: Int, from caret: Int) {
        let r = NSRange(location: start, length: caret - start)
        guard r.length > 0, let storage = textStorage, shouldChangeText(in: r, replacementString: "") else { return }
        storage.replaceCharacters(in: r, with: "")
        didChangeText()
        setSelectedRange(NSRange(location: start, length: 0))
        undoManager?.setActionName("Delete")
    }

    public override func insertTab(_ sender: Any?) {
        if !hasMarkedText(), controller?.handleIndent(outdent: false) == true { return }
        super.insertTab(sender)
    }

    public override func insertBacktab(_ sender: Any?) {
        if !hasMarkedText(), controller?.handleIndent(outdent: true) == true { return }
        super.insertBacktab(sender)
    }

    /// The shortcuts in use (Settings → Shortcuts), shared by every editor.
    public static var shortcuts = ShortcutMap()

    /// Runs the editor command the key press is a shortcut for. Called from both
    /// `performKeyEquivalent` and `keyDown` (whichever the event reaches first; no menu bar in the
    /// popover). Column commands need a multi-pane host.
    private func handleShortcut(_ event: NSEvent) -> Bool {
        guard let controller, let action = KeyCombo.candidates(for: event).lazy.compactMap(Self.shortcuts.action(for:)).first else { return false }
        switch action {
        case .bold: controller.toggleInline(.bold)
        case .italic: controller.toggleInline(.italic)
        case .strikethrough: controller.toggleInline(.strikethrough)
        case .link: controller.insertLink()
        case .checkbox: controller.checkboxCommand()
        case .codeBlock: controller.insertCodeBlock()
        case .quote: controller.insertQuote()
        case .copyBlock: controller.copyBlockAtCaret()
        case .pastePlain: controller.paste(.plain)
        case .addColumn, .removeColumn, .nextColumn, .previousColumn:
            guard controller.columnHandler != nil else { return false }
            switch action {
            case .addColumn: controller.addColumnCommand()
            case .removeColumn: controller.removeColumnCommand()
            default: controller.moveToAdjacentColumn(forward: action == .nextColumn)
            }
        case .newNote, .newFolder, .newWindow, .openMainWindow, .focusMode, .backToNotes: return false   // menus and buttons
        }
        return true
    }

    public override func keyDown(with event: NSEvent) {
        if handleShortcut(event) { return }
        super.keyDown(with: event)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, let controller else { return super.performKeyEquivalent(with: event) }
        if handleShortcut(event) { return true }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if mods == .command {
            switch key {
            case "u" where Self.shortcuts.action(for: KeyCombo("u")) == nil: return true   // no underline
            // Standard editing keys handled here too, so they work in the popover
            // while the app has no visible menu bar (.accessory).
            case "z": undoManager?.undo(); return true
            case "a": selectAll(nil); return true
            case "c": copy(nil); return true
            case "x": cut(nil); return true
            case "v": pastePlain(); return true
            default: break
            }
        }
        if mods == [.command, .option, .shift], key == "v" { controller.paste(.plain); return true }
        if mods == [.command, .shift], key == "z" { undoManager?.redo(); return true }
        return super.performKeyEquivalent(with: event)
    }

    // Menu actions so a Format menu can target the first responder.
    @objc public func toggleBoldface(_ sender: Any?) { controller?.toggleInline(.bold) }
    @objc public func toggleItalics(_ sender: Any?) { controller?.toggleInline(.italic) }
    @objc public func toggleStrikethrough(_ sender: Any?) { controller?.toggleInline(.strikethrough) }
    public override func underline(_ sender: Any?) {}
    @objc public func insertCodeBlock(_ sender: Any?) { controller?.insertCodeBlock() }
    @objc public func toggleQuote(_ sender: Any?) { controller?.insertQuote() }
    @objc public func copyBlock(_ sender: Any?) { controller?.copyBlockAtCaret() }
    @objc public func insertLink(_ sender: Any?) { controller?.insertLink() }
    @objc public func toggleCheckboxLine(_ sender: Any?) { controller?.checkboxCommand() }

    // Column commands (forwarded to the multi-pane host, if any).
    @objc public func addColumn(_ sender: Any?) { controller?.addColumnCommand() }
    @objc public func removeColumn(_ sender: Any?) { controller?.removeColumnCommand() }
    @objc public func selectNextColumn(_ sender: Any?) { controller?.moveToAdjacentColumn(forward: true) }
    @objc public func selectPreviousColumn(_ sender: Any?) { controller?.moveToAdjacentColumn(forward: false) }

    /// The standard text menu; with a multi-pane host also "Add Column" / "Remove Column".
    public override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard let c = controller, c.columnHandler != nil else { return menu }
        menu.addItem(.separator())
        let add = NSMenuItem(title: "Add Column", action: #selector(addColumn(_:)), keyEquivalent: "")
        let remove = NSMenuItem(title: "Remove Column", action: #selector(removeColumn(_:)), keyEquivalent: "")
        for (item, action) in [(add, ShortcutAction.addColumn), (remove, .removeColumn)] {
            guard let combo = Self.shortcuts[action] else { continue }
            item.keyEquivalent = String(combo.character)
            item.keyEquivalentModifierMask = combo.modifierFlags
        }
        for item in [add, remove] { item.target = self; menu.addItem(item) }
        return menu
    }

    public override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(addColumn(_:)) { return controller.map { $0.columnHandler?.canAddColumn($0) == true } ?? false }
        if item.action == #selector(removeColumn(_:)) { return controller.map { $0.columnHandler?.canRemoveColumn($0) == true } ?? false }
        if item.action == #selector(selectNextColumn(_:)) || item.action == #selector(selectPreviousColumn(_:)) { return controller?.columnHandler != nil }
        if item.action == #selector(copyBlock(_:)) { return controller?.canCopyBlockAtCaret ?? false }
        if item.action == #selector(insertCodeBlock(_:)) || item.action == #selector(toggleQuote(_:)) { return isEditable }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: VoiceOver

    public override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions = super.accessibilityCustomActions() ?? []
        if let c = controller, let t = c.copyTarget(at: selectedRange().location) {
            let name = t.kind == .code ? "Copy code block" : "Copy quote"
            actions.append(NSAccessibilityCustomAction(name: name) { [weak c] in c?.copyBlockAtCaret() ?? false })
        }
        return actions
    }

    // MARK: Hover (copy buttons)

    private var hoverArea: NSTrackingArea?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = hoverArea { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(a)
        hoverArea = a
    }

    /// Over a control (chevron, checkbox, copy button, footer) only our cursor is set: NSTextView's
    /// own mouseMoved / cursorUpdate set the I-beam first, and the I-beam → hand switch on every
    /// move flickers.
    public override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        controller?.hover(at: p)   // first: the copy button shows on hover, and counts as a control
        if let c = controller?.cursor(at: p, modifiers: event.modifierFlags) { c.set() } else { super.mouseMoved(with: event) }
    }

    public override func cursorUpdate(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let c = controller?.cursor(at: p, modifiers: event.modifierFlags) { c.set() } else { super.cursorUpdate(with: event) }
    }

    /// ⌘ pressed / released while the pointer rests over a link: switch the cursor.
    public override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let w = window else { return }
        let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(p) else { return }
        updateCursor(at: p, modifiers: event.modifierFlags, reset: true)
    }

    func updateCursor(at p: NSPoint, modifiers: NSEvent.ModifierFlags, reset: Bool = false) {
        if let c = controller?.cursor(at: p, modifiers: modifiers) { c.set() }
        else if reset { NSCursor.iBeam.set() }
    }

    // MARK: Link tooltips

    /// Owns the tooltip strings (a separate object so NSTextView's own tooltip handling is untouched).
    final class ToolTipOwner: NSObject, NSViewToolTipOwner {
        var texts: [NSView.ToolTipTag: String] = [:]
        func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
            texts[tag] ?? ""
        }
    }
    let toolTipOwner = ToolTipOwner()
    /// The link tooltips currently installed (for tests).
    private(set) var linkToolTipRects: [(rect: NSRect, text: String)] = []

    /// Replaces the link tooltip rects (view coordinates).
    func setLinkToolTips(_ tips: [(rect: NSRect, text: String)]) {
        removeAllToolTips()
        toolTipOwner.texts = [:]
        for t in tips { toolTipOwner.texts[addToolTip(t.rect, owner: toolTipOwner, userData: nil)] = t.text }
        linkToolTipRects = tips
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        controller?.hover(at: nil)
    }

    // MARK: Plain-text paste

    /// ⌘V: with formatting (rich text → Markdown).
    public override func paste(_ sender: Any?) { controller?.paste(.formatted) }
    /// ⇧⌘V "Paste as Plain Text" and ⌥⇧⌘V "Paste and Match Style": values only.
    public override func pasteAsPlainText(_ sender: Any?) { controller?.paste(.plain) }
    public override func pasteAsRichText(_ sender: Any?) { controller?.paste(.formatted) }

    func pastePlain() { controller?.paste(.formatted) }

    public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    // MARK: Clicks on checkboxes and disclosure triangles

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        // ⌘-click on a link opens it; a plain click just places the caret.
        if event.modifierFlags.contains(.command), controller?.openLink(atPoint: p) == true { return }
        if controller?.handleClick(at: p) == true { return }
        super.mouseDown(with: event)
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        controller?.addControlCursorRects()
    }
}
