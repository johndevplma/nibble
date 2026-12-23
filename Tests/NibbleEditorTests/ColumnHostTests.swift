import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

/// The multi-pane host: structure ops, undo, the title editor, and two hosts on one document.
@MainActor @Suite struct ColumnHost {
    @MainActor final class Doc: EditorDocument {
        var text: String
        var writes = 0
        private var observers: [UUID: (AnyObject?, (String) -> Void)] = [:]
        private var owners: [UUID: WeakOwner] = [:]
        final class WeakOwner { weak var v: AnyObject?; init(_ v: AnyObject) { self.v = v } }
        init(_ t: String) { text = t }
        func setText(_ t: String, from source: AnyObject?) {
            guard t != text else { return }
            text = t; writes += 1
            for (k, o) in observers where owners[k]?.v !== source { o.1(t) }
        }
        func addObserver(_ owner: AnyObject, _ handler: @escaping (String) -> Void) -> UUID {
            let k = UUID(); observers[k] = (nil, handler); owners[k] = WeakOwner(owner); return k
        }
        func removeObserver(_ token: UUID) { observers[token] = nil; owners[token] = nil }
        /// A disk reload.
        func external(_ t: String) { text = t; for (_, o) in observers { o.1(t) } }
    }

    func host(_ doc: Doc, width: CGFloat = 1000, stacked: Bool = false) -> (ColumnEditorView, NSWindow) {
        let v = ColumnEditorView(theme: .default, alwaysStacked: stacked, scrollPastEnd: !stacked)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        w.contentView = v
        v.frame = NSRect(x: 0, y: 0, width: width, height: 600)
        v.bind(doc)
        v.layoutSubtreeIfNeeded()
        return (v, w)
    }

    func focus(_ e: NoteEditorController, _ loc: Int) {
        e.textView.window?.makeFirstResponder(e.textView)
        e.textView.setSelectedRange(NSRange(location: loc, length: 0))
    }

    @Test func onePaneNoteIsOneEditor() {
        let d = Doc("# T\nbody\n")
        let (v, _) = host(d)
        #expect(v.titleEditor == nil)
        #expect(v.paneEditors.count == 1)
        #expect(v.paneEditors[0].text == "# T\nbody\n")
        #expect(v.mode == .single)
    }

    @Test func multiPaneNoteLoadsTitleAndPanes() {
        let d = Doc("# T\na\n<!-- column -->\nb")
        let (v, _) = host(d)
        #expect(v.titleEditor?.text == "# T")
        #expect(v.paneEditors.map(\.text) == ["\na", "\nb"])
        #expect(v.mode == .sideBySide)
    }

    @Test func typingInAPaneWritesTheWholeFile() {
        let d = Doc("# T\na\n<!-- column -->\nb")
        let (v, _) = host(d)
        let p = v.paneEditors[1]
        focus(p, 2)
        p.textView.insertText("c", replacementRange: p.textView.selectedRange())
        #expect(d.text == "# T\na\n<!-- column -->\nbc")
    }

    @Test func toolbarAddsEmptyPaneAndUndoRestores() {
        let d = Doc("# T\nbody\n")
        let (v, _) = host(d)
        focus(v.paneEditors[0], 6)
        v.addEmptyPane()
        #expect(v.paneCount == 2)
        #expect(v.titleEditor?.text == "# T")
        #expect(NoteColumns.parse(d.text).panes.last == "")
        v.undoManagerForEditors.undo()
        #expect(d.text == "# T\nbody\n")
        #expect(v.paneCount == 1)
        v.undoManagerForEditors.redo()
        #expect(v.paneCount == 2)
    }

    @Test func splitAtCaretMovesTheRestRight() {
        let d = Doc("# T\none\ntwo\nthree")
        let (v, _) = host(d)
        let e = v.paneEditors[0]
        focus(e, ("# T\none\n" as NSString).length)   // start of "two"
        v.addColumn(e)
        #expect(d.text == "# T\none\n<!-- column -->\ntwo\nthree")
        #expect(v.paneEditors.map(\.text) == ["\none", "\ntwo\nthree"])
        // Caret in the new pane.
        #expect(v.paneEditors[1].textView.window?.firstResponder === v.paneEditors[1].textView)
    }

    @Test func undoAcrossSplitKeepsEarlierTyping() {
        let d = Doc("# T\nab")
        let (v, _) = host(d)
        let u = v.undoManagerForEditors
        u.groupsByEvent = false          // no run loop here: one explicit group per user action
        func step(_ f: () -> Void) { u.beginUndoGrouping(); f(); u.endUndoGrouping() }
        let e = v.paneEditors[0]
        focus(e, 6)
        step { e.textView.insertText("c", replacementRange: e.textView.selectedRange()) }
        focus(e, 5)
        step { v.addColumn(e) }                         // "# T\na" | "bc"
        #expect(v.paneCount == 2)
        let right = v.paneEditors[1]
        focus(right, 3)
        step { right.textView.insertText("d", replacementRange: right.textView.selectedRange()) }
        #expect(d.text == "# T\na\n<!-- column -->\nbcd")
        u.undo()                                        // "d"
        #expect(d.text == "# T\na\n<!-- column -->\nbc")
        u.undo()                                        // the split
        #expect(d.text == "# T\nabc")
        #expect(v.paneCount == 1)
        u.undo()                                        // "c"
        #expect(d.text == "# T\nab")
        u.redo(); u.redo(); u.redo()
        #expect(d.text == "# T\na\n<!-- column -->\nbcd")
    }

    @Test func removeMergesLeftAndFirstMergesRight() {
        let d = Doc("# T\na\n<!-- column -->\nb\n<!-- column -->\nc")
        let (v, _) = host(d)
        v.removeColumn(v.paneEditors[1])
        #expect(d.text == "# T\na\nb\n<!-- column -->\nc")
        v.removeColumn(v.paneEditors[0])
        #expect(d.text == "# T\na\nb\nc")
        #expect(v.paneCount == 1)
        #expect(!d.text.contains("<!--"))
        v.undoManagerForEditors.undo()
        v.undoManagerForEditors.undo()
        #expect(d.text == "# T\na\n<!-- column -->\nb\n<!-- column -->\nc")
    }

    @Test func capAtFour() {
        let d = Doc("# T\na")
        let (v, _) = host(d, width: 1400)
        v.addEmptyPane(); v.addEmptyPane(); v.addEmptyPane()
        #expect(v.paneCount == 4)
        #expect(!v.canAddPane)
        #expect(!v.canAddColumn(v.paneEditors[0]))
    }

    @Test func returnInTitleMovesTextToFirstPane() {
        let d = Doc("# Title\na\n<!-- column -->\nb")
        let (v, _) = host(d)
        let t = v.titleEditor!
        focus(t, 4)                                     // "# Ti|tle"
        t.textView.insertNewline(nil)
        #expect(d.text == "# Ti\ntle\na\n<!-- column -->\nb")
        #expect(v.titleEditor?.text == "# Ti")
        v.undoManagerForEditors.undo()
        #expect(d.text == "# Title\na\n<!-- column -->\nb")
    }

    @Test func twoHostsStayInSync() {
        let d = Doc("# T\na\n<!-- column -->\nb")
        let (main, _) = host(d)
        let (pop, _) = host(d, width: 380, stacked: true)
        #expect(pop.mode == .stacked)
        let p = pop.paneEditors[1]
        focus(p, 2)
        p.textView.insertText("x", replacementRange: p.textView.selectedRange())
        #expect(main.paneEditors[1].text == "\nbx")
        // A structure change in one host rebuilds the other.
        main.addEmptyPane()
        #expect(pop.paneCount == 3)
        #expect(pop.paneEditors.map(\.text) == main.paneEditors.map(\.text))
    }

    @Test func diskReloadResplits() {
        let d = Doc("# T\na")
        let (v, _) = host(d)
        d.external("# T\na\n<!-- column -->\nb")
        #expect(v.paneCount == 2)
        d.external("# T\na2\n<!-- column -->\nb")
        #expect(v.paneEditors[0].text == "\na2")
    }

    @Test func narrowWindowStacks() {
        let d = Doc("# T\na\n<!-- column -->\nb\n<!-- column -->\nc")
        let (v, w) = host(d, width: 600)
        #expect(v.mode == .stacked)
        w.setContentSize(NSSize(width: 1000, height: 600))
        v.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
        v.layoutSubtreeIfNeeded()
        #expect(v.mode == .sideBySide)
    }

    @Test func collapsedLinesMapToFileLines() {
        let d = Doc("# T\na\n<!-- column -->\n## H\nx\ny")
        var saved: [CollapsedLine] = []
        let v = ColumnEditorView(theme: .default, alwaysStacked: false, scrollPastEnd: true)
        v.saveCollapsed = { saved = $0 }
        v.loadCollapsed = { [CollapsedLine(line: 3, text: "## H")] }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        w.contentView = v
        v.bind(d)
        // Loaded collapsed in pane 2 (editor line 1).
        #expect(v.paneEditors[1].currentCollapsedLines() == [CollapsedLine(line: 1, text: "## H")])
        v.addEmptyPane()
        #expect(saved == [CollapsedLine(line: 3, text: "## H")])
    }

    @Test func structureChangeKeepsPaneScrollPositions() {
        var t = "# T\n"; for i in 1...80 { t += "L\(i)\n" }; t += "<!-- column -->\n"; for i in 1...80 { t += "R\(i)\n" }
        let d = Doc(t)
        let (v, _) = host(d)
        let first = v.paneEditors[0].scrollView
        first.contentView.scroll(to: NSPoint(x: 0, y: 200)); first.reflectScrolledClipView(first.contentView)
        v.addEmptyPane()
        #expect(v.paneEditors[0].scrollView.contentView.bounds.origin.y == 200)
        #expect(v.paneEditors[1].scrollView.contentView.bounds.origin.y == 0)
        v.removeColumn(v.paneEditors[2])   // the caret goes to the join at the end of pane 2, which scrolls there
        #expect(v.paneEditors[0].scrollView.contentView.bounds.origin.y == 200)
    }

    @Test func panesShareTheWidthEquallyAndFollowResizes() {
        let d = Doc("# T\na\n<!-- column -->\nb\n<!-- column -->\nc")
        let (v, w) = host(d, width: 900)
        func widths() -> [CGFloat] { v.paneEditors.map { $0.scrollView.frame.width } }
        #expect(widths().allSatisfy { abs($0 - 300) <= 1 })
        w.setContentSize(NSSize(width: 1200, height: 600))
        v.frame = NSRect(x: 0, y: 0, width: 1200, height: 600)
        v.layoutSubtreeIfNeeded()
        #expect(widths().allSatisfy { abs($0 - 400) <= 1 })
        #expect(v.paneEditors.last.map { $0.scrollView.frame.maxX } == 1200)
    }
}
