import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor private extension NoteEditorController {
    func off(_ s: String) -> Int { (string as NSString).range(of: s).location }
    func off(_ s: String, after loc: Int) -> Int {
        (string as NSString).range(of: s, range: NSRange(location: loc, length: string.utf16.count - loc)).location
    }
    func truncated() -> [String] { styler.runs(of: .nibbleTruncated, storage).map { (string as NSString).substring(with: $0) } }
    func footers() -> [String: Int] {
        var out: [String: Int] = [:]
        storage.enumerateAttribute(.nibbleTruncFooter, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            if let n = v as? NSNumber { out[TextLines.lineRange(in: string as NSString, at: r.location).range.length > 0 ? (string as NSString).substring(with: TextLines.lineRange(in: string as NSString, at: r.location).range) : ""] = n.intValue }
        }
        return out
    }
    func footerPoint(_ line: String) -> NSPoint {
        layout.ensureLayout(for: textView.textContainer!)
        let r = layout.truncationFooterRect(forLineAt: off(line), origin: textView.textContainerOrigin)
        return NSPoint(x: r.midX, y: r.midY)
    }
}

private func code(_ n: Int) -> String { "T\n```\n" + (1...n).map { "line\($0)" }.joined(separator: "\n") + "\n```\nafter" }
private func quote(_ n: Int) -> String { "T\n" + (1...n).map { "> q\($0)" }.joined(separator: "\n") + "\nafter" }

@MainActor @Suite struct Truncation {
    @Test func thresholdSixVsSeven() {
        let (six, _) = makeEditor(code(6))
        #expect(six.truncated().isEmpty)
        #expect(six.footers().isEmpty)
        let (seven, _) = makeEditor(code(7))
        #expect(seven.truncated() == ["line7\n```\n"])          // includes the closing fence
        #expect(seven.footers() == ["line6": 1])
        let (q, _) = makeEditor(quote(9))
        #expect(q.truncated() == ["> q7\n> q8\n> q9\n"])
        #expect(q.footers() == ["> q6": 3])
        let (q6, _) = makeEditor(quote(6))
        #expect(q6.truncated().isEmpty)
    }

    @Test func footerLabel() {
        #expect(NibbleLayoutManager.truncationFooterLabel(hidden: 1) == "Show 1 more line")
        #expect(NibbleLayoutManager.truncationFooterLabel(hidden: 4) == "Show 4 more lines")
        #expect(NibbleLayoutManager.truncationFooterLabel(hidden: 0) == "Show less")
    }

    @Test func expandAndShowLess() {
        let (c, _) = makeEditor(code(10))
        #expect(c.footers() == ["line6": 4])
        c.caret(c.off("after"))
        #expect(c.handleClick(at: c.footerPoint("line6")))
        #expect(c.truncated().isEmpty)
        #expect(c.footers() == ["```": 0])                     // "Show less" on the closing fence
        let pt = c.footerPoint("```\nafter")
        #expect(c.handleClick(at: pt))
        #expect(c.truncated() == ["line7\nline8\nline9\nline10\n```\n"])
        #expect(c.footers() == ["line6": 4])
        #expect(c.textView.selectedRange().location == c.off("after"))   // clicks don't move the caret
    }

    @Test func caretIntoHiddenLinesExpands() {
        let (c, _) = makeEditor(code(8))
        c.caret(c.off("line6") + 5)
        c.textView.moveDown(nil)
        #expect(c.truncated().isEmpty)
        #expect(c.textView.selectedRange().location > c.off("line6"), "caret \(c.textView.selectedRange()) line6 \(c.off("line6")) line7 \(c.off("line7"))")
        let (u, _) = makeEditor(quote(8))
        u.textView.setSelectedRange(NSRange(location: u.off("q8"), length: 0))   // programmatic (Find etc.)
        #expect(u.truncated().isEmpty)
        #expect(u.textView.selectedRange().location == u.off("q8"))
    }

    @Test func undoLandingInsideExpands() {
        let (c, _) = makeEditor(code(8))
        c.caret(c.off("line8") + 5)          // expands
        c.type("X")
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])   // Show less
        #expect(!c.truncated().isEmpty)
        c.textView.undoManager?.undo()
        #expect(c.string == code(8))
        #expect(c.truncated().isEmpty)
    }

    @Test func growingBlockDoesNotTruncateUnderYou() {
        let (c, _) = makeEditor(code(6))
        c.caret(c.off("line6") + 5)
        c.textView.insertNewline(nil)
        c.type("line7")
        #expect(c.truncated().isEmpty)
        #expect(c.footers() == ["```": 0])                   // long now: offers "Show less"
        let (r, _) = makeEditor(c.string)
        #expect(r.truncated() == ["line7\n```\n"])            // next load: truncated
    }

    @Test func copyIsWholeBlockWhileTruncated() {
        let (c, _) = makeEditor(code(8))
        c.caret(c.off("line2"))
        #expect(!c.truncated().isEmpty)
        #expect(c.copyBlockAtCaret())
        #expect(NSPasteboard.general.string(forType: .string) == (1...8).map { "line\($0)" }.joined(separator: "\n"))
        let t = c.copyTarget(at: c.off("line2"))!
        #expect(c.copyButtonRect(for: t).minY < c.footerPoint("line6").y)   // chip stays at the top
    }

    @Test func notPersistedAndIndependentPerEditor() {
        var reported: [[CollapsedLine]] = []
        let d = MemDoc(code(9))
        let (main, _) = makeEditor(code(9), doc: d)
        let (pop, _) = makeEditor(code(9), doc: d)
        main.onCollapsedChange = { reported.append($0) }
        main.toggleTruncation(main.styler.longBlocks(main.storage)[0])
        #expect(main.truncated().isEmpty)
        #expect(!pop.truncated().isEmpty)                    // own view state
        #expect(reported.isEmpty)
        #expect(main.collapsedLines.isEmpty)
        #expect(d.text == code(9))                           // file untouched
        // An edit in the expanded editor inside the tail stays hidden in the other one.
        main.caret(main.off("line8") + 5)
        main.type("Z")
        #expect(pop.string == main.string)
        #expect(pop.truncated() == ["line7\nline8Z\nline9\n```\n"])
    }

    @Test func truncatedBlockInsideCollapsedSectionHidesWithIt() {
        let text = "T\n## S\n" + code(8).dropFirst(2) + "\n## N"
        let (c, _) = makeEditor(text, collapsed: [CollapsedLine(line: 1, text: "## S")])
        #expect(!c.truncated().isEmpty)
        #expect(c.styler.foldedRuns(c.storage).count == 1)
        #expect(c.collapsedLines == [CollapsedLine(line: 1, text: "## S")])
    }

    @Test func longBlockAtEndWithBottomClick() {
        let text = "T\n```\n" + (1...8).map { "line\($0)" }.joined(separator: "\n") + "\n```"
        let (c, _) = makeEditor(text)
        #expect(c.truncated() == ["line7\nline8\n```"])
        c.caret(2)
        c.layout.ensureLayout(for: c.textView.textContainer!)
        let used = c.layout.usedRect(for: c.textView.textContainer!)
        #expect(c.handleClick(at: NSPoint(x: 80, y: c.textView.textContainerOrigin.y + used.maxY + 40)))
        #expect(c.string == text + "\n")
        #expect(c.truncated() == ["line7\nline8\n```\n"])     // still truncated; the break joins the tail
        #expect(c.textView.selectedRange().location == c.string.utf16.count)
        c.type("next")
        #expect(c.truncated() == ["line7\nline8\n```\n"])
    }

    @Test func footerNeverOverlapsLastVisibleLine() {
        for tail in ["```", "```\n", "```\nafter"] {   // block ending the note without / with a break
            let text = "T\n```\n" + (1...8).map { "a\($0)" }.joined(separator: "\n") + "\n" + tail
            let (c, _) = makeEditor(text)
            let tc = c.textView.textContainer!
            c.layout.ensureLayout(for: tc)
            let a6 = c.off("a6")
            let g = c.layout.glyphRange(forCharacterRange: NSRange(location: a6, length: 2), actualCharacterRange: nil)
            let line = c.layout.boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: 0, dy: c.textView.textContainerOrigin.y)
            let footer = c.layout.truncationFooterRect(forLineAt: a6, origin: c.textView.textContainerOrigin)
            #expect(footer.minY >= line.maxY - 0.5, "\(tail.debugDescription): footer \(footer) line \(line)")
        }
    }

    @Test func keyboardIntoTruncatedBlockAtEndExpands() {
        let text = "T\n```\n" + (1...8).map { "a\($0)" }.joined(separator: "\n") + "\n```"
        let (c, _) = makeEditor(text)
        c.caret(c.off("a6") + 2)
        c.textView.moveDown(nil)
        #expect(c.truncated().isEmpty)
        #expect(c.string == text)                             // nothing inserted
        let (e, _) = makeEditor(text)
        e.caret(2)
        e.textView.moveToEndOfDocument(nil)
        #expect(e.truncated().isEmpty)
        #expect(e.textView.selectedRange().location == text.utf16.count)
    }

    @Test func blockInsideCollapsedSectionDrawsNothing() {
        func render(_ hidden: String) -> (NoteEditorController, Data) {
            let text = "T\n## S\n" + hidden + "\n## N\nafter"
            let (c, _) = makeEditor(text, collapsed: [CollapsedLine(line: 1, text: "## S")])
            c.caret(c.off("after"))
            c.layout.ensureLayout(for: c.textView.textContainer!)
            let r = NSRect(x: 0, y: 0, width: c.textView.bounds.width, height: 300)
            let rep = c.textView.bitmapImageRepForCachingDisplay(in: r)!
            c.textView.cacheDisplay(in: r, to: rep)
            return (c, rep.tiffRepresentation!)
        }
        let code = "```\n" + (1...10).map { "line\($0)" }.joined(separator: "\n") + "\n```"
        let (c, withBlock) = render(code)
        let (_, plain) = render((1...12).map { "p\($0)" }.joined(separator: "\n"))
        #expect(withBlock == plain)                 // no panel / footer / fade over the collapsed heading
        let b = c.styler.longBlocks(c.storage)[0]
        #expect(c.layout.truncationFooterRect(forLineAt: b.visibleLast.range.location, origin: c.textView.textContainerOrigin) == .zero)
        #expect(c.truncationFooter(at: NSPoint(x: 40, y: 80)) == nil)
    }

    @Test func showLessFooterSitsBelowTheBlock() {
        for tail in ["```", "```\n", "```\nafter"] {   // block ending the note without / with a break
            let text = "T\n```\n" + (1...8).map { "a\($0)" }.joined(separator: "\n") + "\n" + tail
            let (c, _) = makeEditor(text)
            c.toggleTruncation(c.styler.longBlocks(c.storage)[0])          // expand → "Show less"
            let tc = c.textView.textContainer!
            c.layout.ensureLayout(for: tc)
            let b = c.styler.longBlocks(c.storage)[0]
            #expect(c.truncated().isEmpty)
            let g = c.layout.glyphRange(forCharacterRange: c.styler.isTruncated(c.storage, b) ? b.visibleLast.range : b.last.range, actualCharacterRange: nil)
            let fence = c.layout.boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: 0, dy: c.textView.textContainerOrigin.y)
            let a8 = c.layout.boundingRect(forGlyphRange: c.layout.glyphRange(forCharacterRange: NSRange(location: c.off("a8"), length: 2), actualCharacterRange: nil), in: tc)
                .offsetBy(dx: 0, dy: c.textView.textContainerOrigin.y)
            let footer = c.layout.truncationFooterRect(forLineAt: b.last.range.location, origin: c.textView.textContainerOrigin)
            #expect(footer.height > 0, "\(tail.debugDescription)")
            #expect(footer.minY >= max(fence.maxY, a8.maxY) - 0.5, "\(tail.debugDescription): footer \(footer) fence \(fence) a8 \(a8)")
        }
    }

    @Test func blockArrivingFromOtherEditorOpensTruncated() {
        let d = MemDoc("T\nintro")
        let (main, _) = makeEditor("T\nintro", doc: d)
        let (pop, _) = makeEditor("T\nintro", doc: d)
        pop.caret(2)
        // Pasted in the main window: arrives whole in the popover.
        main.caret(main.string.utf16.count)
        main.type("\n" + code(9).dropFirst(2))
        #expect(main.truncated().isEmpty)                    // pasted where you are: not hidden under you
        #expect(pop.string == main.string)
        #expect(pop.truncated() == ["line7\nline8\nline9\n```\n"])   // the other editor: like on load
    }

    @Test func blockGrowingInOtherEditorTruncatesThereOnly() {
        let d = MemDoc(code(6))
        let (main, _) = makeEditor(code(6), doc: d)
        let (pop, _) = makeEditor(code(6), doc: d)
        pop.caret(pop.off("after"))
        main.caret(main.off("line6") + 5)
        main.textView.insertNewline(nil)
        main.type("line7")
        #expect(main.truncated().isEmpty)                    // the typist keeps seeing it
        #expect(pop.truncated() == ["line7\n```\n"])
    }

    @Test func expandedBlockStaysExpandedWhenOtherEditorEditsElsewhere() {
        let d = MemDoc(code(9))
        let (main, _) = makeEditor(code(9), doc: d)
        let (pop, _) = makeEditor(code(9), doc: d)
        pop.toggleTruncation(pop.styler.longBlocks(pop.storage)[0])      // Show all in the popover
        #expect(pop.truncated().isEmpty)
        main.caret(main.off("after") + 5)
        main.type(" more")
        #expect(pop.string == main.string)
        #expect(pop.truncated().isEmpty)                     // your choice is kept
    }

    /// Gap between a code panel's bottom and the top of the line after the block.
    func gapBelowPanel(_ text: String) -> CGFloat {
        let (c, _) = makeEditor(text)
        c.caret(c.off("after"))
        let tc = c.textView.textContainer!
        c.layout.ensureLayout(for: tc)
        let o = c.textView.textContainerOrigin
        var full = NSRange()
        _ = c.storage.attribute(.nibbleCode, at: c.off("```"), longestEffectiveRange: &full, in: NSRange(location: 0, length: c.storage.length))
        let panel = c.layout.codePanelRect(full, origin: o)
        let g = c.layout.glyphRange(forCharacterRange: NSRange(location: c.off("after"), length: 5), actualCharacterRange: nil)
        return c.layout.boundingRect(forGlyphRange: g, in: tc).minY + o.y - panel.maxY
    }

    @Test func truncatedBlockKeepsTheGapBelowIt() {
        let short = gapBelowPanel(code(3))
        #expect(short > 0)
        #expect(abs(gapBelowPanel(code(9)) - short) < 0.5, "truncated \(gapBelowPanel(code(9))) vs short \(short)")
        let (q, _) = makeEditor(quote(9))
        #expect(q.truncated() == ["> q7\n> q8\n> q9\n"])
    }

    @Test func closedBlockEndingNoteDoesNotCoverTheNextEmptyLine() {
        for (text, covers) in [("T\n```\na\n```\n", false), ("T\n```\na\nb\n", true)] {   // closed / unclosed
            let (c, _) = makeEditor(text)
            c.caret(c.string.utf16.count)
            c.layout.ensureLayout(for: c.textView.textContainer!)
            let panel = c.layout.codePanelRect(NSRange(location: 2, length: c.storage.length - 2), origin: c.textView.textContainerOrigin)
            let empty = c.layout.extraLineFragmentRect.offsetBy(dx: 0, dy: c.textView.textContainerOrigin.y)
            #expect((panel.maxY > empty.midY) == covers, "\(text.debugDescription): panel \(panel) empty line \(empty)")
        }
    }

    /// Glyph rects of `text`'s characters now vs after a full relayout: equal = no stale fragments.
    func layoutIsFresh(_ c: NoteEditorController, after text: String) -> Bool {
        let tc = c.textView.textContainer!
        func rects() -> [NSRect] {
            c.layout.ensureLayout(for: tc)
            let start = c.off(text)
            return (start..<start + text.utf16.count).map { c.layout.boundingRect(forGlyphRange: c.layout.glyphRange(forCharacterRange: NSRange(location: $0, length: 1), actualCharacterRange: nil), in: tc) }
        }
        let now = rects()
        let all = NSRange(location: 0, length: c.storage.length)
        c.layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        c.layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        return now == rects()
    }

    @Test func textAfterBlockSurvivesShowLessAndShowMore() {
        let (c, _) = makeEditor(code(9))
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])      // expand
        c.caret(c.string.utf16.count)
        c.type(" text")
        #expect(c.layout.ensureLayout(for: c.textView.textContainer!) == ())
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])      // Show less
        #expect(!c.truncated().isEmpty)
        #expect(layoutIsFresh(c, after: "after text"))              // first char after the block not lost
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])      // Show more
        #expect(layoutIsFresh(c, after: "after text"))
    }

    @Test func textAfterSectionSurvivesFoldToggles() {
        let (c, _) = makeEditor("T\n## S\ns1\ns2\n## N\nn1")
        c.caret(c.string.utf16.count)
        c.type("x")
        let line = TextLines.lineRange(in: c.string as NSString, at: c.off("## S"))
        c.toggleCollapse(lineAt: line)
        #expect(layoutIsFresh(c, after: "## N"))
        c.toggleCollapse(lineAt: TextLines.lineRange(in: c.string as NSString, at: c.off("## S")))
        #expect(layoutIsFresh(c, after: "## N"))
    }

    @Test func returnAtEndOfFenceKeepsShowLessOnTheFence() {
        for tail in ["", "\ntext"] {
            let text = "T\n```\n" + (1...9).map { "line\($0)" }.joined(separator: "\n") + "\n```" + tail
            let (c, _) = makeEditor(text)
            c.toggleTruncation(c.styler.longBlocks(c.storage)[0])      // expand → "Show less"
            c.caret(c.off("```", after: c.off("line9")) + 3)            // end of the closing fence
            c.textView.insertNewline(nil)
            var runs: [String] = []
            c.storage.enumerateAttribute(.nibbleTruncFooter, in: NSRange(location: 0, length: c.storage.length)) { v, r, _ in
                if v != nil { runs.append((c.string as NSString).substring(with: r)) }
            }
            #expect(runs == ["```\n"], "\(tail.debugDescription)")
        }
    }

    @Test func textTypedAfterFinalBlockSurvivesShowLess() {
        let text = "T\n```\n" + (1...9).map { "line\($0)" }.joined(separator: "\n") + "\n```"
        let (c, _) = makeEditor(text)
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])      // expand
        c.caret(c.string.utf16.count)                              // end of the closing fence
        c.textView.insertNewline(nil)
        c.type("text")
        #expect(c.string == text + "\ntext")
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])      // Show less
        #expect(c.truncated() == ["line7\nline8\nline9\n```\n"])
        #expect(layoutIsFresh(c, after: "text"))
        c.caret(c.off("text") + 1)
        c.type("some")
        #expect(c.string.hasSuffix("\ntsomeext"))
        #expect(layoutIsFresh(c, after: "tsomeext"))
    }

    /// Line fragment of each character of `word` as drawing would ask for it (lazy layout, no
    /// ensureLayout): all the same = the word sits on one visible line.
    func fragments(_ c: NoteEditorController, _ word: String) -> Set<CGFloat> {
        let start = c.off(word)
        return Set((start..<start + word.utf16.count).map { c.layout.lineFragmentRect(forGlyphAt: c.layout.glyphIndexForCharacter(at: $0), effectiveRange: nil).minY })
    }

    @Test func firstCharacterAfterHiddenTextStaysOnItsLine() {
        // Truncated block ending the note, then Return + text after it, then Show less.
        let text = "T\n```\n" + (1...9).map { "line\($0)" }.joined(separator: "\n") + "\n```"
        let (c, _) = makeEditor(text)
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])
        c.textView.display()
        c.caret(c.string.utf16.count)
        c.textView.insertNewline(nil)
        c.type("text")
        c.textView.display()
        c.toggleTruncation(c.styler.longBlocks(c.storage)[0])
        #expect(fragments(c, "text").count == 1)          // the "t" was laid out with the hidden fence
        // Same for a fold.
        let (f, _) = makeEditor("T\n## S\ns1\ns2\n## N")
        f.textView.display()
        f.toggleCollapse(lineAt: TextLines.lineRange(in: f.string as NSString, at: f.off("## S")))
        #expect(fragments(f, "## N").count == 1)
    }
}
