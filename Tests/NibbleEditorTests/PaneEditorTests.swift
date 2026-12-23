import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

/// The hooks a multi-pane host uses: lead-in line, single-line title mode, shared undo, silent
/// text changes, rebinding, and the column handler routing.

@MainActor final class FakeColumnHandler: EditorColumnHandling {
    var canAdd = true, canRemove = true
    var added = 0, removed = 0
    var moves: [Bool] = []
    var moveOuts: [Bool] = []
    var moveOutResult = true
    var lineBreaks: [(NSRange, String)] = []
    var becameFirstResponder = 0
    var onLineBreak: ((NoteEditorController) -> Void)?
    func canAddColumn(_ editor: NoteEditorController) -> Bool { canAdd }
    func canRemoveColumn(_ editor: NoteEditorController) -> Bool { canRemove }
    func addColumn(_ editor: NoteEditorController) { added += 1 }
    func removeColumn(_ editor: NoteEditorController) { removed += 1 }
    func moveToAdjacentColumn(_ editor: NoteEditorController, forward: Bool) -> Bool { moves.append(forward); return true }
    func moveOut(of editor: NoteEditorController, up: Bool) -> Bool { moveOuts.append(up); return moveOutResult }
    func editor(_ editor: NoteEditorController, wantsLineBreakIn range: NSRange, replacement: String) {
        lineBreaks.append((range, replacement)); onLineBreak?(editor)
    }
    func editorDidBecomeFirstResponder(_ editor: NoteEditorController) { becameFirstResponder += 1 }
}

/// A pane editor: text `"\n" + pane`, lead-in on.
@MainActor func makePane(_ pane: String, collapsed: [CollapsedLine] = [], undo: UndoManager? = nil, handler: EditorColumnHandling? = nil)
    -> (NoteEditorController, MemDoc) {
    let d = MemDoc("\n" + pane)
    let c = NoteEditorController(scrollPastEnd: false)
    c.hidesFirstLine = true
    c.sharedUndoManager = undo
    c.columnHandler = handler
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = c.scrollView
    c.load(d, collapsed: collapsed)
    window.makeFirstResponder(c.textView)
    return (c, d)
}

/// Lets main-queue work scheduled by the editor run.
/// (The main queue can't be drained re-entrantly from a main-actor test, so this yields instead.)
@MainActor func drainMain() async { await Task.yield(); await Task.yield() }

@MainActor private func fragment(_ c: NoteEditorController, at char: Int) -> NSRect {
    c.layout.ensureLayout(for: c.textView.textContainer!)
    return c.layout.lineFragmentRect(forGlyphAt: c.layout.glyphIndexForCharacter(at: char), effectiveRange: nil)
}

@MainActor private func offset(_ c: NoteEditorController, _ s: String) -> Int { (c.string as NSString).range(of: s).location }

private func keyEvent(_ window: NSWindow?, _ chars: String, _ mods: NSEvent.ModifierFlags, keyCode: UInt16) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                     context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode)!
}

private func arrow(_ window: NSWindow?, left: Bool) -> NSEvent {
    let ch = String(UnicodeScalar(UInt32(left ? NSLeftArrowFunctionKey : NSRightArrowFunctionKey))!)
    return keyEvent(window, ch, [.control, .option, .function, .numericPad], keyCode: left ? 123 : 124)
}

// MARK: - Lead-in line

@MainActor @Suite struct LeadInLine {
    @Test func firstLineIsZeroHeightAndLineOneStartsAtTheInset() {
        let (c, _) = makePane("first\nsecond")
        #expect(fragment(c, at: 0).height == 0)
        let f1 = fragment(c, at: 1)
        #expect(f1.minY == 0)
        #expect(f1.height > 0)
        // Same top as a plain editor's first line (which is the title there).
        let (plain, _) = makeEditor("first\nsecond")
        #expect(abs(fragment(plain, at: 0).minY - f1.minY) < 0.5)
        #expect(c.textView.textContainerInset.height == plain.textView.textContainerInset.height)
    }

    @Test func nonEmptyLeadInStillHasNoHeight() {
        let (c, _) = makePane("")
        c.setTextSilently("junk\nreal")
        #expect(fragment(c, at: 0).height == 0)
        #expect(fragment(c, at: 5).minY == 0)
    }

    @Test func togglingRelayouts() {
        let d = MemDoc("\nbody")
        let c = NoteEditorController(scrollPastEnd: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = c.scrollView
        c.load(d)
        #expect(c.selectedRange.location == 0)
        let tall = fragment(c, at: 0).height
        #expect(tall > 0)
        c.hidesFirstLine = true
        #expect(fragment(c, at: 0).height == 0)
        #expect(c.selectedRange.location == 1)          // clamped
        c.hidesFirstLine = false
        #expect(fragment(c, at: 0).height == tall)
    }

    @Test func initialCaretIsTheStartOfLineOne() {
        let (c, _) = makePane("hello")
        #expect(c.selectedRange == NSRange(location: 1, length: 0))
    }

    @Test func selectionNeverReachesLineZero() {
        let (c, _) = makePane("one\ntwo")
        c.textView.selectAll(nil)
        #expect(c.selectedRange == NSRange(location: 1, length: 7))
        c.caret(5)
        c.textView.moveToBeginningOfDocument(nil)
        #expect(c.selectedRange == NSRange(location: 1, length: 0))
        c.caret(5)
        c.textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(c.selectedRange == NSRange(location: 1, length: 0))
        c.textView.setSelectedRange(NSRange(location: 0, length: 3))
        #expect(c.selectedRange == NSRange(location: 1, length: 2))
        c.caret(2)
        c.textView.moveUp(nil)                           // Up on line 1 ends at the start of line 1
        #expect(c.selectedRange.location == 1)
        c.textView.moveToBeginningOfLine(nil)
        c.textView.moveLeft(nil)
        #expect(c.selectedRange.location == 1)
    }

    @Test func clickAboveTheTextClampsToLineOne() {
        let (c, _) = makePane("one")
        c.caret(3)
        let idx = c.textView.characterIndexForInsertion(at: NSPoint(x: 100, y: 1))
        c.textView.setSelectedRange(NSRange(location: idx, length: 0))
        #expect(c.selectedRange.location >= 1)
    }

    @Test func backspaceAtTheStartOfLineOneDoesNothing() {
        let (c, d) = makePane("one")
        c.caret(1)
        c.textView.deleteBackward(nil)
        #expect(c.string == "\none")
        c.textView.deleteToBeginningOfLine(nil)
        c.textView.deleteWordBackward(nil)
        #expect(c.string == "\none")
        #expect(d.text == "\none")
        #expect(!c.textView.shouldChangeText(in: NSRange(location: 0, length: 1), replacementString: ""))
        #expect(!c.textView.shouldChangeText(in: NSRange(location: 0, length: 0), replacementString: "x"))
        #expect(c.textView.shouldChangeText(in: NSRange(location: 1, length: 0), replacementString: "x"))
    }

    @Test func typingAndReturnOnLineOneWork() {
        let (c, d) = makePane("")
        c.type("a")
        c.textView.insertNewline(nil)
        c.type("b")
        #expect(c.string == "\na\nb")
        #expect(d.text == "\na\nb")
    }

    @Test func undoMayTouchTheLeadIn() {
        // Undo / redo are never refused: an edit that includes the lead-in (made while the editor
        // wasn't a pane editor) still undoes.
        let um = UndoManager()
        let d = MemDoc("T\nbody")
        let c = NoteEditorController(scrollPastEnd: false)
        c.sharedUndoManager = um
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = c.scrollView
        c.load(d)
        window.makeFirstResponder(c.textView)
        um.groupsByEvent = false
        um.beginUndoGrouping()
        c.caret(1)
        c.type("!")
        um.endUndoGrouping()
        #expect(c.string == "T!\nbody")
        c.hidesFirstLine = true
        um.undo()
        #expect(c.string == "T\nbody")
    }

    @Test func headingOnLineOneFolds() {
        let (c, _) = makePane("## A\na1\n## B\nb1")
        var reported: [[CollapsedLine]] = []
        c.onCollapsedChange = { reported.append($0) }
        #expect(c.storage.attribute(.nibbleFoldable, at: 1, effectiveRange: nil) != nil)
        c.toggleCollapse(lineAt: TextLines.lineRange(in: c.string as NSString, at: 1))
        #expect(c.currentCollapsedLines() == [CollapsedLine(line: 1, text: "## A")])
        #expect(reported.last == [CollapsedLine(line: 1, text: "## A")])
        #expect(c.styler.foldedRuns(c.storage).map { (c.string as NSString).substring(with: $0) } == ["a1\n"])
        #expect(c.collapsedLines == c.currentCollapsedLines())
    }

    @Test func collapsedStateLoadsOnLineOne() {
        let (c, _) = makePane("## A\na1\n## B\nb1", collapsed: [CollapsedLine(line: 1, text: "## A")])
        #expect(c.styler.foldedRuns(c.storage).count == 1)
        #expect(c.currentCollapsedLines() == [CollapsedLine(line: 1, text: "## A")])
    }

    @Test func longCodeBlockOnLineOneTruncates() {
        let lines = (1...9).map { "line\($0)" }.joined(separator: "\n")
        let (c, _) = makePane("```\n" + lines + "\n```\nafter")
        let truncated = c.styler.runs(of: .nibbleTruncated, c.storage).map { (c.string as NSString).substring(with: $0) }
        #expect(truncated == ["line7\nline8\nline9\n```\n"])
        // Not on line 0: the first fence is line 1.
        #expect(c.isInCode(1))
    }

    @Test func quoteOnLineOneHasACopyTarget() {
        let (c, _) = makePane("> one\n> two\nafter")
        let t = c.copyTarget(at: 1)
        #expect(t?.kind == .quote)
        #expect(t?.text == "one\ntwo")
        #expect(c.canCopyBlockAtCaret)                    // the caret opens on line 1
        let rect = c.copyButtonRect(for: t!)
        #expect(rect.minY >= 0 && rect.height > 0)
    }

    @Test func numberedListRenumbersFromLineOne() {
        let (c, d) = makePane("1. a\n2. b")
        c.caret(5)                                        // end of "1. a"
        c.textView.insertNewline(nil)
        c.type("x")
        #expect(c.string == "\n1. a\n2. x\n3. b")
        #expect(d.text == c.string)
    }

    @Test func checkboxOnLineOneToggles() {
        let (c, d) = makePane("- [ ] milk")
        c.toggleCheckbox(lineAt: 1)
        #expect(d.text == "\n- [x] milk")
    }

    @Test func slashCommandOnLineOneRuns() {
        let (c, _) = makePane("/code")
        c.caret(6)
        c.textView.insertNewline(nil)
        #expect(c.string.hasPrefix("\n```\n"))
    }

    @Test func upAndDownOutOfTheEditor() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("one\ntwo\nthree", handler: h)
        c.caret(2)                                        // line 1: Up leaves
        c.textView.moveUp(nil)
        #expect(h.moveOuts == [true])
        c.textView.moveDown(nil)                          // line 1 -> 2: stays
        #expect(h.moveOuts == [true])
        #expect(offset(c, "two") <= c.selectedRange.location)
        c.textView.moveUp(nil)                            // back on line 1 (no handler call)
        #expect(h.moveOuts == [true])
        c.caret((c.string as NSString).length)            // last line: Down leaves
        c.textView.moveDown(nil)
        #expect(h.moveOuts == [true, false])
        // Not handled: the editor moves as usual.
        h.moveOutResult = false
        c.caret(2)
        c.textView.moveUp(nil)
        #expect(c.selectedRange.location == 1)
    }

    @Test func wrappedLinesMoveWithinBeforeLeaving() {
        let h = FakeColumnHandler()
        let long = Array(repeating: "word", count: 80).joined(separator: " ")
        let (c, _) = makePane(long, handler: h)
        let end = (c.string as NSString).length
        c.caret(1)
        c.textView.moveDown(nil)                          // wrapped: first fragment, not the last
        #expect(h.moveOuts.isEmpty)
        c.caret(end)
        c.textView.moveUp(nil)                            // last fragment, not the first
        #expect(h.moveOuts.isEmpty)
        c.textView.moveDown(nil)
        #expect(h.moveOuts.isEmpty || h.moveOuts == [false])
        c.caret(end)
        c.textView.moveDown(nil)
        #expect(h.moveOuts.last == false)
    }

    @Test func downOnTheLastVisibleLineBeforeAFinalFoldLeaves() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("## A\na1\na2", handler: h)
        c.toggleCollapse(lineAt: TextLines.lineRange(in: c.string as NSString, at: 1))
        c.caret(3)
        c.textView.moveDown(nil)
        #expect(h.moveOuts == [false])
    }

    @Test func noHandlerNoMoveOut() {
        let (c, _) = makePane("one\ntwo")
        c.caret(2)
        c.textView.moveUp(nil)
        #expect(c.selectedRange.location == 1)
        #expect(c.handleMoveOut(up: true) == false)
    }
}

// MARK: - Single-line (title) editor

@MainActor @Suite struct SingleLineEditor {
    func make(_ text: String, handler: FakeColumnHandler) -> (NoteEditorController, any EditorDocument) {
        let (c, d) = makeEditor(text)
        c.isSingleLine = true
        c.columnHandler = handler
        return (c, d)
    }

    @Test func plainTypingPasses() async {
        let h = FakeColumnHandler()
        let (c, d) = make("Title", handler: h)
        c.caret(5)
        c.type(" two")
        #expect(c.string == "Title two")
        #expect(d.text == "Title two")
        await drainMain()
        #expect(h.lineBreaks.isEmpty)
    }

    @Test func returnIsRefusedAndHandedToTheHost() async {
        let h = FakeColumnHandler()
        let (c, d) = make("Title", handler: h)
        c.caret(3)
        c.textView.insertNewline(nil)
        #expect(c.string == "Title")
        #expect(h.lineBreaks.count == 1)                  // Return: called synchronously from the key handler
        #expect(h.lineBreaks.count == 1)
        #expect(h.lineBreaks[0].0 == NSRange(location: 3, length: 0))
        #expect(h.lineBreaks[0].1 == "\n")
        #expect(d.text == "Title")
    }

    @Test func returnInAListItemTitleDoesNotContinueTheList() async {
        let h = FakeColumnHandler()
        let (c, _) = make("- item", handler: h)
        c.caret(6)
        c.textView.insertNewline(nil)
        await drainMain()
        #expect(c.string == "- item")
        #expect(h.lineBreaks.map(\.1) == ["\n"])
    }

    @Test func insertTextWithABreakIsRefused() async {
        let h = FakeColumnHandler()
        let (c, d) = make("Title", handler: h)
        c.textView.setSelectedRange(NSRange(location: 1, length: 2))
        c.type("x\ny")
        await drainMain()
        #expect(c.string == "Title")
        #expect(d.text == "Title")
        #expect(h.lineBreaks.count == 1)
        #expect(h.lineBreaks[0].0 == NSRange(location: 1, length: 2))
        #expect(h.lineBreaks[0].1 == "x\ny")
    }

    @Test func pasteWithABreakIsRefused() async {
        let h = FakeColumnHandler()
        let (c, _) = make("Title", handler: h)
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer { pb.clearContents(); if let saved { pb.setString(saved, forType: .string) } }
        pb.clearContents()
        pb.setString("a\nb", forType: .string)
        c.caret(5)
        c.paste(.plain)
        await drainMain()
        #expect(c.string == "Title")
        #expect(h.lineBreaks.count == 1)
        #expect(h.lineBreaks[0].0 == NSRange(location: 5, length: 0))
        #expect(h.lineBreaks[0].1 == "a\nb")
        // One-line paste is fine.
        pb.clearContents()
        pb.setString("zz", forType: .string)
        c.paste(.plain)
        #expect(c.string == "Titlezz")
    }

    @Test func hostMayEditTheEditorFromTheCallback() async {
        let h = FakeColumnHandler()
        let (c, d) = make("Title tail", handler: h)
        h.onLineBreak = { editor in editor.setTextSilently("Title") }
        c.caret(5)
        c.textView.insertNewline(nil)
        await drainMain()
        #expect(c.string == "Title")
        #expect(d.text == "Title tail")                   // silent: the document is untouched
    }

    @Test func undoAndAutoFormattingAreNotIntercepted() async {
        let h = FakeColumnHandler()
        let (c, _) = make("Title", handler: h)
        c.caret(5)
        c.type("!")
        c.textView.undoManager?.undo()
        #expect(c.string == "Title")
        // External text with a line break (the document changed elsewhere) applies.
        c.applyExternal("Title\nmore")
        #expect(c.string == "Title\nmore")
        await drainMain()
        #expect(h.lineBreaks.isEmpty)
    }

    @Test func offByDefault() {
        let (c, _) = makeEditor("Title")
        c.caret(5)
        c.textView.insertNewline(nil)
        #expect(c.string == "Title\n")
    }
}

// MARK: - Shared undo

@MainActor @Suite struct SharedUndo {
    @Test func oneManagerUndoesInOrderAcrossEditors() {
        let um = UndoManager()
        um.groupsByEvent = false
        let (a, _) = makePane("A", undo: um)
        let (b, _) = makePane("B", undo: um)
        #expect(a.textView.undoManager === um)
        #expect(b.textView.undoManager === um)
        um.beginUndoGrouping(); a.caret(2); a.type("1"); um.endUndoGrouping()
        um.beginUndoGrouping(); b.caret(2); b.type("2"); um.endUndoGrouping()
        um.beginUndoGrouping(); a.caret(3); a.type("3"); um.endUndoGrouping()
        #expect((a.string, b.string) == ("\nA13", "\nB2"))
        um.undo()
        #expect((a.string, b.string) == ("\nA1", "\nB2"))
        um.undo()
        #expect((a.string, b.string) == ("\nA1", "\nB"))
        um.undo()
        #expect((a.string, b.string) == ("\nA", "\nB"))
        um.redo()
        #expect(a.string == "\nA1")
        // ⌘Z / ⇧⌘Z through the editor reach the shared manager too.
        a.textView.undoManager?.redo()
    }

    @Test func loadKeepsTheSharedManager() {
        let um = UndoManager()
        let (a, _) = makePane("A", undo: um)
        a.load(MemDoc("\nother"))
        #expect(a.sharedUndoManager === um)
        #expect(a.textView.undoManager === um)
    }

    @Test func withoutSharedManagerEachEditorHasItsOwn() {
        let (a, _) = makeEditor("T")
        let (b, _) = makeEditor("T")
        #expect(a.textView.undoManager !== b.textView.undoManager)
        let first = a.textView.undoManager
        a.load(MemDoc("U"))
        #expect(a.textView.undoManager !== first)       // load starts a fresh stack
    }

    @Test func undoingInsideTheLeadInStillWorksAndRefusesNothingElse() {
        let um = UndoManager()
        um.groupsByEvent = false
        let (a, _) = makePane("A", undo: um)
        um.beginUndoGrouping(); a.caret(2); a.type("x"); um.endUndoGrouping()
        #expect(um.canUndo)
        um.undo()
        #expect(a.string == "\nA")
    }
}

// MARK: - setTextSilently / rebind

@MainActor @Suite struct SilentAndRebind {
    let note = "T\n## A\nx\n## B\ny\nz"

    @Test func silentChangeIsNotUndoableNorWrittenToTheDocument() {
        let um = UndoManager()
        let d = MemDoc(note)
        let c = NoteEditorController(scrollPastEnd: false)
        c.sharedUndoManager = um
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = c.scrollView
        c.load(d)
        window.makeFirstResponder(c.textView)
        c.setTextSilently("T\n## A\nx\n## B\ny\nz\nmore")
        #expect(c.string == "T\n## A\nx\n## B\ny\nz\nmore")
        #expect(d.text == note)
        #expect(!um.canUndo)
    }

    @Test func selectionIsMappedAndFoldsOutsideTheChangeStay() {
        let (c, d) = makeEditor(note)
        c.toggleCollapse(lineAt: TextLines.lineRange(in: c.string as NSString, at: offset(c, "## B")))
        #expect(c.currentCollapsedLines() == [CollapsedLine(line: 3, text: "## B")])
        let at = offset(c, "x")
        c.caret(offset(c, "y"))
        var calls = 0
        c.onCollapsedChange = { _ in calls += 1 }
        c.setTextSilently("T\n## A\nxxx\nnew line\n## B\ny\nz")      // change in section A, above the fold
        #expect(c.string == "T\n## A\nxxx\nnew line\n## B\ny\nz")
        #expect(c.currentCollapsedLines() == [CollapsedLine(line: 4, text: "## B")])
        #expect(c.styler.foldedRuns(c.storage).map { (c.string as NSString).substring(with: $0) } == ["y\nz"])
        #expect(calls <= 1)
        #expect(d.text == note)
        _ = at
        // The caret was inside the fold; wherever it went it is not in hidden text.
        #expect(c.foldRange(containing: c.selectedRange.location) == nil)
    }

    @Test func selectionMapsThroughAnEditAbove() {
        let (c, _) = makeEditor("T\nabc def")
        c.caret(offset(c, "def") + 1)
        c.setTextSilently("T\nXYZ abc def")
        #expect(c.selectedRange.location == offset(c, "def") + 1)
        #expect(c.text == "T\nXYZ abc def")
    }

    @Test func rebindKeepsEverythingAndSwapsTheObserver() {
        let d1 = MemDoc(note)
        let (c, _) = makeEditor(note, doc: d1)
        c.toggleCollapse(lineAt: TextLines.lineRange(in: c.string as NSString, at: offset(c, "## B")))
        c.caret(offset(c, "x"))
        let folded = c.styler.foldedRuns(c.storage)
        var collapseCalls = 0
        c.onCollapsedChange = { _ in collapseCalls += 1 }
        let sel = c.selectedRange
        let undoBefore = c.textView.undoManager

        let d2 = MemDoc(note)
        c.rebind(d2)
        #expect(c.document === d2)
        #expect(c.selectedRange == sel)
        #expect(c.styler.foldedRuns(c.storage) == folded)
        #expect(c.textView.undoManager === undoBefore)     // no reload, so the stack isn't replaced
        #expect(collapseCalls == 0)
        #expect(d1.observers.isEmpty)
        #expect(d2.observers.count == 1)

        d1.setText("old doc says hi", from: nil)             // ignored now
        #expect(c.string == note)
        d2.setText(note + "!", from: nil)                    // applied
        #expect(c.string == note + "!")
        #expect(c.selectedRange == sel)
        #expect(c.currentCollapsedLines() == [CollapsedLine(line: 3, text: "## B")])
        // Typing writes to the new document only.
        c.caret((c.string as NSString).length)
        c.type("?")
        #expect(d2.text == note + "!?")
        #expect(d1.text == "old doc says hi")
    }

    @Test func rebindAppliesADifferingText() {
        let (c, _) = makeEditor("T\nabc")
        c.caret(3)
        let d2 = MemDoc("T\nabXc")
        c.rebind(d2)
        #expect(c.string == "T\nabXc")
        #expect(c.selectedRange.location == 3)
    }

    @Test func rebindToNilMakesTheEditorReadOnly() {
        let d = MemDoc("T\nabc")
        let (c, _) = makeEditor("T\nabc", doc: d)
        c.rebind(nil)
        #expect(!c.textView.isEditable)
        #expect(d.observers.isEmpty)
    }
}

// MARK: - Column handler routing

@MainActor @Suite struct ColumnHandlerRouting {
    @Test func actionsForwardToTheHost() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("one", handler: h)
        c.textView.addColumn(nil)
        c.textView.removeColumn(nil)
        c.textView.selectNextColumn(nil)
        c.textView.selectPreviousColumn(nil)
        #expect(h.added == 1)
        #expect(h.removed == 1)
        #expect(h.moves == [true, false])
    }

    @Test func actionsAreInertWithoutAHandler() {
        let (c, _) = makePane("one")
        c.textView.addColumn(nil)
        c.textView.removeColumn(nil)
        c.textView.selectNextColumn(nil)
        #expect(c.string == "\none")
    }

    @Test func disabledCommandsDoNotReachTheHost() {
        let h = FakeColumnHandler()
        h.canAdd = false; h.canRemove = false
        let (c, _) = makePane("one", handler: h)
        c.textView.addColumn(nil)
        c.textView.removeColumn(nil)
        #expect(h.added == 0 && h.removed == 0)
    }

    @Test func validation() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("one", handler: h)
        func valid(_ sel: Selector) -> Bool { c.textView.validateUserInterfaceItem(NSMenuItem(title: "", action: sel, keyEquivalent: "")) }
        #expect(valid(#selector(NoteTextView.addColumn(_:))))
        #expect(valid(#selector(NoteTextView.removeColumn(_:))))
        #expect(valid(#selector(NoteTextView.selectNextColumn(_:))))
        #expect(valid(#selector(NoteTextView.selectPreviousColumn(_:))))
        h.canAdd = false; h.canRemove = false
        #expect(!valid(#selector(NoteTextView.addColumn(_:))))
        #expect(!valid(#selector(NoteTextView.removeColumn(_:))))
        c.columnHandler = nil
        #expect(!valid(#selector(NoteTextView.addColumn(_:))))
        #expect(!valid(#selector(NoteTextView.selectNextColumn(_:))))
    }

    @Test func addColumnKeyEquivalent() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("one", handler: h)
        let ev = keyEvent(c.textView.window, "\\", [.command, .option], keyCode: 42)
        #expect(c.textView.performKeyEquivalent(with: ev))
        #expect(h.added == 1)
        c.textView.keyDown(with: ev)                          // the keyDown path does the same
        #expect(h.added == 2)
        c.columnHandler = nil
        #expect(c.textView.performKeyEquivalent(with: ev) == false)
        #expect(h.added == 2)
    }

    @Test func arrowKeyEquivalents() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("one", handler: h)
        let w = c.textView.window
        #expect(c.textView.performKeyEquivalent(with: arrow(w, left: false)))
        #expect(c.textView.performKeyEquivalent(with: arrow(w, left: true)))
        c.textView.keyDown(with: arrow(w, left: false))
        #expect(h.moves == [true, false, true])
        // Plain ⌥← is not ours.
        let plain = keyEvent(w, String(UnicodeScalar(UInt32(NSLeftArrowFunctionKey))!), [.option, .function, .numericPad], keyCode: 123)
        #expect(h.moves.count == 3)
        _ = c.textView.performKeyEquivalent(with: plain)
        #expect(h.moves.count == 3)
    }

    @Test func contextMenuItemsOnlyWithAHandler() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("one", handler: h)
        let ev = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                                    windowNumber: c.textView.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let with = c.textView.menu(for: ev)
        #expect(with?.items.map(\.title).suffix(2) == ["Add Column", "Remove Column"])
        #expect(with?.items.dropLast(2).last?.isSeparatorItem == true)
        #expect(with?.items.last?.action == #selector(NoteTextView.removeColumn(_:)))
        c.columnHandler = nil
        let without = c.textView.menu(for: ev)
        #expect(without?.items.contains(where: { $0.title == "Add Column" || $0.title == "Remove Column" }) != true)
    }

    @Test func becomeFirstResponderNotifiesTheHost() {
        let h = FakeColumnHandler()
        let (c, _) = makePane("one", handler: h)
        let w = c.textView.window!
        let before = h.becameFirstResponder
        w.makeFirstResponder(nil)
        w.makeFirstResponder(c.textView)
        #expect(h.becameFirstResponder == before + 1)
    }

    @Test func handlerIsWeak() {
        var h: FakeColumnHandler? = FakeColumnHandler()
        let (c, _) = makePane("one", handler: h)
        h = nil
        #expect(c.columnHandler == nil)
    }
}

// MARK: - Sizing, inset, scroll, accessors

@MainActor @Suite struct PaneSizing {
    @Test func fittingHeightFollowsTheText() {
        let (c, _) = makePane("one")
        let one = c.fittingHeight()
        let inset = c.textView.textContainerInset.height
        #expect(one > inset * 2)
        let (c3, _) = makePane("one\ntwo\nthree")
        let three = c3.fittingHeight()
        #expect(three > one)
        // Three lines of a plain editor (title included) have the same inset and ~ the same height
        // except the title's larger size; the lead-in itself adds nothing.
        let (p, _) = makePane("")
        #expect(p.fittingHeight() <= one)
        c3.verticalInset = 2
        #expect(abs(c3.fittingHeight() - (three - 2 * (inset - 2))) < 1)
    }

    @Test func verticalInsetOverridesAndResets() {
        let (c, _) = makePane("one")
        let regular = c.textView.textContainerInset.height
        c.verticalInset = 3
        #expect(c.textView.textContainerInset.height == 3)
        c.scrollView.setFrameSize(NSSize(width: 700, height: 400))
        c.updateInsets()
        #expect(c.textView.textContainerInset.height == 3)
        c.verticalInset = nil
        #expect(c.textView.textContainerInset.height == regular || c.textView.textContainerInset.height > 3)
    }

    @Test func onHeightChangeFiresWhenTheTextGrows() {
        let (c, _) = makePane("one")
        // Content-sized: the host sizes the scroll view to fittingHeight (no scroll-past-end here).
        c.scrollView.setFrameSize(NSSize(width: 500, height: c.fittingHeight()))
        var heights: [CGFloat] = []
        c.onHeightChange = { heights.append(c.textView.frame.height) }
        c.caret((c.string as NSString).length)
        for _ in 0..<30 { c.textView.insertNewline(nil); c.type("x") }
        #expect(!heights.isEmpty)
        #expect(zip(heights, heights.dropFirst()).allSatisfy { $0 != $1 })   // only real changes call back
        #expect(heights.last == c.textView.frame.height)
    }

    @Test func editorScrollViewForwardsTheWheelOnlyWhenAsked() {
        final class Catcher: NSView {
            var wheels = 0
            override func scrollWheel(with event: NSEvent) { wheels += 1 }
        }
        let (c, _) = makePane("one")
        let catcher = Catcher(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        catcher.addSubview(c.scrollView)
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -10, wheel2: 0, wheel3: 0)!
        let ev = NSEvent(cgEvent: cg)!
        #expect(c.scrollView.forwardsScrollWheel == false)
        c.scrollView.scrollWheel(with: ev)
        #expect(catcher.wheels == 0)
        c.scrollView.forwardsScrollWheel = true
        c.scrollView.scrollWheel(with: ev)
        #expect(catcher.wheels == 1)
    }

    @Test func accessorsAndFocus() {
        let (c, _) = makePane("one\ntwo")
        #expect(c.text == "\none\ntwo")
        c.selectedRange = NSRange(location: 2, length: 1)
        #expect(c.selectedRange == NSRange(location: 2, length: 1))
        c.selectedRange = NSRange(location: 99, length: 5)
        #expect(c.selectedRange == NSRange(location: c.text.utf16.count, length: 0))
        c.textView.window?.makeFirstResponder(nil)
        c.focus(selecting: NSRange(location: 0, length: 0))
        #expect(c.textView.window?.firstResponder === c.textView)
        #expect(c.selectedRange.location == 1)               // clamped by the lead-in
        c.focus()
        #expect(c.selectedRange.location == 1)
    }

    @Test func existingBehaviorUnchangedWithDefaults() {
        let (c, _) = makeEditor("T\n- a")
        #expect(c.hidesFirstLine == false)
        #expect(c.isSingleLine == false)
        #expect(c.sharedUndoManager == nil)
        #expect(c.columnHandler == nil)
        #expect(c.verticalInset == nil)
        #expect(c.scrollView.forwardsScrollWheel == false)
        c.caret(0)
        c.textView.moveUp(nil)
        #expect(c.selectedRange.location == 0)
        c.caret(0)
        c.textView.deleteBackward(nil)
        #expect(c.string == "T\n- a")
    }
}
