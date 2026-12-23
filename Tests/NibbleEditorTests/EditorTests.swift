import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor final class MemDoc: EditorDocument {
    var text: String
    var observers: [UUID: (AnyObject?, (String) -> Void)] = [:]
    init(_ t: String) { text = t }
    func setText(_ t: String, from source: AnyObject?) {
        guard t != text else { return }
        text = t
        for (_, o) in observers where o.0 !== source { o.1(t) }
    }
    func addObserver(_ owner: AnyObject, _ handler: @escaping (String) -> Void) -> UUID { let id = UUID(); observers[id] = (owner, handler); return id }
    func removeObserver(_ token: UUID) { observers[token] = nil }
}

@MainActor func makeEditor(_ text: String, collapsed: [CollapsedLine] = [], doc: EditorDocument? = nil) -> (NoteEditorController, EditorDocument) {
    let d = doc ?? MemDoc(text)
    let c = NoteEditorController(scrollPastEnd: true)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = c.scrollView
    c.load(d, collapsed: collapsed)
    window.makeFirstResponder(c.textView)
    return (c, d)
}

extension NoteEditorController {
    var string: String { textView.string }
    func type(_ s: String) { textView.insertText(s, replacementRange: textView.selectedRange()) }
    func caret(_ loc: Int) { textView.setSelectedRange(NSRange(location: loc, length: 0)) }
    func hiddenRanges() -> [NSRange] {
        var out: [NSRange] = []
        storage.enumerateAttribute(.nibbleHidden, in: NSRange(location: 0, length: storage.length)) { v, r, _ in if v != nil { out.append(r) } }
        return out
    }
}

@MainActor @Suite struct EditorBehavior {
    @Test func returnContinuesAndRenumbers() {
        let (c, d) = makeEditor("T\n1. a\n2. b")
        c.caret(8)  // end of "1. a"? "T\n1. a\n" -> line "1. a" ends at 6
        c.caret(6)
        c.textView.insertNewline(nil)
        c.type("x")
        #expect(c.string == "T\n1. a\n2. x\n3. b")
        #expect(d.text == c.string)
    }

    @Test func returnOnEmptyItemEndsList() {
        let (c, _) = makeEditor("T\n- a")
        c.caret(5)
        c.textView.insertNewline(nil)
        c.textView.insertNewline(nil)
        #expect(c.string == "T\n- a\n")
    }

    @Test func tabIndentsAndBacktabOutdents() {
        let (c, _) = makeEditor("T\n- a")
        c.caret(5)
        c.textView.insertTab(nil)
        #expect(c.string == "T\n  - a")
        c.textView.insertBacktab(nil)
        #expect(c.string == "T\n- a")
    }

    @Test func undoRevertsAutoFormatAsOneStep() {
        let (c, _) = makeEditor("T\n1. a\n2. b")
        c.caret(1)  // end of title
        c.caret(6)
        c.textView.insertNewline(nil)
        #expect(c.string == "T\n1. a\n2. \n3. b")
        c.textView.undoManager?.undo()
        #expect(c.string == "T\n1. a\n2. b")
    }

    @Test func checkboxNormalizesWhenTyped() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        c.type("[")
        c.type("]")
        c.type(" ")
        #expect(c.string == "T\n- [ ] ")
    }

    @Test func inlineMarkersHideAndReveal() {
        let (c, _) = makeEditor("T\nsome **bold** text")
        c.caret(0)
        #expect(c.hiddenRanges() == [NSRange(location: 7, length: 2), NSRange(location: 13, length: 2)])
        c.caret(10)  // inside the span
        #expect(c.hiddenRanges().isEmpty)
        c.caret(17)
        #expect(c.hiddenRanges().count == 2)
    }

    @Test func toggleBoldAtSelection() {
        let (c, _) = makeEditor("T\nword")
        c.textView.setSelectedRange(NSRange(location: 2, length: 4))
        c.toggleInline(.bold)
        #expect(c.string == "T\n**word**")
        c.toggleInline(.bold)
        #expect(c.string == "T\nword")
    }

    @Test func pasteConvertsTabs() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\t- a", forType: .string)
        c.textView.paste(nil)
        #expect(c.string == "T\n  - a")
    }

    @Test func collapsedStateLoadsAndFolds() {
        let (c, _) = makeEditor("T\n- a\n  - b\n- c", collapsed: [CollapsedLine(line: 1, text: "- a")])
        #expect(c.styler.foldedRuns(c.storage) == [NSRange(location: 6, length: 6)])
        #expect(c.storage.attribute(.nibbleFoldable, at: 2, effectiveRange: nil) as? NSNumber == true)
        #expect(c.collapsedLines == [CollapsedLine(line: 1, text: "- a")])
    }

    @Test func caretSkipsFoldedLines() {
        let (c, _) = makeEditor("T\n- a\n  - b\n- c", collapsed: [CollapsedLine(line: 1, text: "- a")])
        c.caret(5)
        c.textView.moveRight(nil)  // would enter the hidden child line
        #expect(c.textView.selectedRange().location == 12)
        c.textView.moveLeft(nil)
        #expect(c.textView.selectedRange().location == 5)
    }

    @Test func toggleCollapseReportsChange() {
        var reported: [[CollapsedLine]] = []
        let (c, _) = makeEditor("T\n- a\n  - b")
        c.onCollapsedChange = { reported.append($0) }
        c.toggleCollapse(lineAt: TextLines.lineRange(in: c.storage.string as NSString, at: 2))
        #expect(reported == [[CollapsedLine(line: 1, text: "- a")]])
        c.toggleCollapse(lineAt: TextLines.lineRange(in: c.storage.string as NSString, at: 2))
        #expect(reported.last == [])
    }

    @Test func checkboxToggleIsUndoable() {
        let (c, d) = makeEditor("T\n- [ ] a")
        c.toggleCheckbox(lineAt: 2)
        #expect(d.text == "T\n- [x] a")
        c.textView.undoManager?.undo()
        #expect(c.string == "T\n- [ ] a")
    }

    @Test func externalChangeKeepsCaret() {
        let (c, d) = makeEditor("T\nhello world")
        c.caret(13)
        d.setText("T\nhello brave world", from: nil)
        #expect(c.string == "T\nhello brave world")
        #expect(c.textView.selectedRange().location == 19)
    }

    @Test func returnOnCollapsedItemAddsAfterHiddenChildren() {
        let (c, _) = makeEditor("T\n- a\n  - b\n- c", collapsed: [CollapsedLine(line: 1, text: "- a")])
        c.caret(5)  // end of "- a"
        c.textView.insertNewline(nil)
        #expect(c.string == "T\n- a\n  - b\n- \n- c")
        #expect(c.styler.foldedRuns(c.storage) == [NSRange(location: 6, length: 6)])  // "  - b\n" still hidden
    }

    @Test func backspaceIntoHiddenTextUnfoldsInsteadOfDeleting() {
        let (c, _) = makeEditor("T\n- a\n  - b\n- c", collapsed: [CollapsedLine(line: 1, text: "- a")])
        c.caret(12)  // start of "- c"
        c.textView.deleteBackward(nil)
        #expect(c.string == "T\n- a\n  - b\n- c")
        #expect(c.styler.foldedRuns(c.storage).isEmpty)
    }

    @Test func markedTextIsNotSyncedUntilCommitted() {
        let (c, d) = makeEditor("T\n")
        c.caret(2)
        c.textView.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(d.text == "T\n")
        c.textView.insertText("か", replacementRange: c.textView.markedRange())
        #expect(d.text == "T\nか")
    }

    @Test func largeDocumentTypingIsIncremental() {
        let body = (0..<3000).map { "- item \($0) with **bold** text" }.joined(separator: "\n")
        let (c, _) = makeEditor("T\n" + body)
        c.caret(c.storage.length / 2)
        let clock = ContinuousClock()
        let t = clock.measure { for _ in 0..<50 { c.type("x") } }
        #expect(t < .seconds(1), "50 keystrokes took \(t)")
    }
}

@MainActor @Suite struct TabSizeEditor {
    @Test func tabUsesThemeIndent() {
        let (c, _) = makeEditor("T\n- a\n- b")
        var t = c.theme; t.indentSpaces = 4; c.theme = t
        c.caret(c.string.utf16.count)
        c.textView.insertTab(nil)
        #expect(c.string == "T\n- a\n    - b")
        c.textView.insertBacktab(nil)
        #expect(c.string == "T\n- a\n- b")
    }
}

@MainActor @Suite struct CheckboxCursor {
    func markerRange(_ c: NoteEditorController, _ line: String) -> NSRange {
        NSRange(location: (c.string as NSString).range(of: line).location, length: 6)   // "- [ ] "
    }

    @Test func pointingHandOverCheckboxesOnly() {
        let (c, _) = makeEditor("T\n- [ ] todo\n- [x] done\n- bullet")
        c.layout.ensureLayout(for: c.textView.textContainer!)
        for line in ["- [ ] todo", "- [x] done"] {
            let r = c.checkboxHitRect(markerRange(c, line))
            #expect(c.cursor(at: NSPoint(x: r.midX, y: r.midY), modifiers: []) == .pointingHand)
        }
        let text = c.checkboxHitRect(NSRange(location: (c.string as NSString).range(of: "todo").location, length: 4))
        #expect(c.cursor(at: NSPoint(x: text.maxX - 4, y: text.midY), modifiers: []) == nil)        // text: I-beam
        let bullet = c.checkboxHitRect(NSRange(location: (c.string as NSString).range(of: "- bullet").location, length: 2))
        #expect(c.cursor(at: NSPoint(x: bullet.midX, y: bullet.midY), modifiers: []) == nil)        // bullets aren't buttons
        #expect(c.checkboxHitRects().count == 2)
    }

    @Test func handAreaIsTheClickArea() {
        let (c, _) = makeEditor("T\n- [ ] todo")
        c.layout.ensureLayout(for: c.textView.textContainer!)
        let r = c.checkboxHitRect(markerRange(c, "- [ ] todo"))
        let inside = NSPoint(x: r.minX + 0.5, y: r.minY + 0.5), outside = NSPoint(x: r.minX - 0.5, y: r.midY)
        #expect(c.cursor(at: inside, modifiers: []) == .pointingHand)
        #expect(c.cursor(at: outside, modifiers: []) == nil)
        #expect(c.handleClick(at: inside))
        #expect(c.string == "T\n- [x] todo")
    }

    @Test func hiddenCheckboxesGetNoHand() {
        let (c, _) = makeEditor("T\n## S\n- [ ] hidden\n## N", collapsed: [CollapsedLine(line: 1, text: "## S")])
        c.layout.ensureLayout(for: c.textView.textContainer!)
        #expect(c.checkboxHitRects().isEmpty)
    }

    @Test func pointingHandOverChevronsAndSameClickArea() {
        let (c, _) = makeEditor("T\n## H\nbody\n- a\n  - b\n## Empty")
        c.layout.ensureLayout(for: c.textView.textContainer!)
        let chevrons = c.visibleChevrons()
        #expect(chevrons.count == 3)                       // ## H, - a, ## Empty (dimmed but clickable)
        for ch in chevrons {
            #expect(c.cursor(at: NSPoint(x: ch.rect.midX, y: ch.rect.midY), modifiers: []) == .pointingHand)
        }
        let h = chevrons[0].rect
        #expect(c.cursor(at: NSPoint(x: h.maxX + 0.5, y: h.midY), modifiers: []) == nil)   // just outside
        #expect(c.handleClick(at: NSPoint(x: h.minX + 0.5, y: h.minY + 0.5)))              // corner of the hand area
        #expect(c.collapsedLines == [CollapsedLine(line: 1, text: "## H")])
        #expect(c.visibleChevrons().count == 2)            // - a is now hidden inside ## H
    }
}
