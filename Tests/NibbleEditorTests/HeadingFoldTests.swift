import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor private extension NoteEditorController {
    func off(_ s: String) -> Int { (string as NSString).range(of: s).location }
    func folded() -> [String] { styler.foldedRuns(storage).map { (string as NSString).substring(with: $0) } }
    func toggle(_ heading: String) { toggleCollapse(lineAt: TextLines.lineRange(in: string as NSString, at: off(heading))) }
    var caretAt: Int { textView.selectedRange().location }
    /// A point in the empty area below the last visible line.
    var pointBelowText: NSPoint {
        layout.ensureLayout(for: textView.textContainer!)
        let used = layout.usedRect(for: textView.textContainer!)
        return NSPoint(x: textView.textContainerOrigin.x + 60, y: textView.textContainerOrigin.y + used.maxY + 40)
    }
    /// Reopens the current text with the current collapse state (relaunch / switch notes and back).
    func reopened() -> NoteEditorController { makeEditor(string, collapsed: collapsedLines).0 }
}

@MainActor @Suite struct HeadingFolding {
    let doc = "T\n# A\na1\n- item\n  - sub\n## B\nb1\n# C\nc1"

    @Test func nestedChevronsAndCollapse() {
        var reported: [[CollapsedLine]] = []
        let (c, _) = makeEditor(doc)
        c.onCollapsedChange = { reported.append($0) }
        #expect(c.storage.attribute(.nibbleFoldable, at: c.off("# A"), effectiveRange: nil) as? NSNumber == false)
        #expect(c.storage.attribute(.nibbleFoldable, at: c.off("## B"), effectiveRange: nil) != nil)
        #expect(c.storage.attribute(.nibbleFoldable, at: 0, effectiveRange: nil) == nil)    // title
        c.toggle("## B")
        #expect(c.folded() == ["b1\n"])
        #expect(reported.last == [CollapsedLine(line: 5, text: "## B")])
        c.toggle("# A")
        #expect(c.folded() == ["a1\n- item\n  - sub\n## B\nb1\n"])          // the H2 nests inside the H1
        #expect(c.collapsedLines == [CollapsedLine(line: 1, text: "# A"), CollapsedLine(line: 5, text: "## B")])
        c.toggle("# A")
        #expect(c.folded() == ["b1\n"])                                     // the inner H2 stays collapsed
    }

    @Test func listFoldInsideCollapsedSectionSurvivesExpand() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "- item"), CollapsedLine(line: 1, text: "# A")])
        #expect(c.folded() == ["a1\n- item\n  - sub\n## B\nb1\n"])
        c.toggle("# A")
        #expect(c.folded() == ["  - sub\n"])
    }

    @Test func persistenceRoundTrip() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 7, text: "# C"), CollapsedLine(line: 3, text: "- item")])
        #expect(c.folded() == ["  - sub\n", "c1"])
        #expect(c.collapsedLines == [CollapsedLine(line: 3, text: "- item"), CollapsedLine(line: 7, text: "# C")])
    }

    @Test func lowerHeadingIsNotAnEmptySection() {
        let (c, _) = makeEditor("T\n# A\n## B\nb\n# C\n## D\n# E")
        #expect(c.storage.attribute(.nibbleFoldEmpty, at: c.off("# A"), effectiveRange: nil) == nil)    // holds ## B
        #expect(c.storage.attribute(.nibbleFoldEmpty, at: c.off("## D"), effectiveRange: nil) != nil)   // next is a higher heading
        #expect(c.storage.attribute(.nibbleFoldEmpty, at: c.off("# E"), effectiveRange: nil) != nil)    // end of the note
        c.toggle("# A")
        #expect(c.folded() == ["## B\nb\n"])
    }

    @Test func expandOuterKeepsNestedHeadingFolds() {
        let text = "T\n# A\na\n## B\nb\n### C\nc\n## D\nd\n# E"
        let (c, _) = makeEditor(text, collapsed: [CollapsedLine(line: 5, text: "### C"), CollapsedLine(line: 3, text: "## B"), CollapsedLine(line: 1, text: "# A")])
        #expect(c.folded() == ["a\n## B\nb\n### C\nc\n## D\nd\n"])
        c.toggle("# A")
        #expect(c.folded() == ["b\n### C\nc\n"])                 // ## B still collapsed (holding ### C)
        c.toggle("## B")
        #expect(c.folded() == ["c\n"])                              // ### C still collapsed
        c.toggle("### C")
        #expect(c.folded().isEmpty)
    }

    @Test func editInsideNestedFoldUnfoldsAllLevels() {
        let text = "T\n# A\n## B\nb1\n# E"
        let (c, _) = makeEditor(text, collapsed: [CollapsedLine(line: 2, text: "## B"), CollapsedLine(line: 1, text: "# A")])
        c.caret(c.off("# E"))
        c.textView.deleteBackward(nil)                 // the break ending hidden "b1"
        #expect(c.string == text)
        #expect(c.folded().isEmpty)
    }

    @Test func emptyHeadingChevronTogglesAndPersists() {
        var reported: [[CollapsedLine]] = []
        let (c, _) = makeEditor("T\n## Empty\n## Next\nx\n# Last")
        c.onCollapsedChange = { reported.append($0) }
        for h in ["## Empty", "# Last"] {
            #expect(c.storage.attribute(.nibbleFoldable, at: c.off(h), effectiveRange: nil) as? NSNumber == false)
            #expect(c.storage.attribute(.nibbleFoldEmpty, at: c.off(h), effectiveRange: nil) != nil)
        }
        #expect(c.storage.attribute(.nibbleFoldEmpty, at: c.off("## Next"), effectiveRange: nil) == nil)
        c.toggle("## Empty")
        #expect(c.folded().isEmpty)                                     // hides nothing
        #expect(c.storage.attribute(.nibbleFoldable, at: c.off("## Empty"), effectiveRange: nil) as? NSNumber == true)
        #expect(reported.last == [CollapsedLine(line: 1, text: "## Empty")])
        let r = c.reopened()
        #expect(r.collapsedLines == [CollapsedLine(line: 1, text: "## Empty")])
    }

    @Test func textAddedUnderEmptyCollapsedHeadingHidesOnReopen() {
        let (c, _) = makeEditor("T\n## Empty\n## Next", collapsed: [CollapsedLine(line: 1, text: "## Empty")])
        c.caret(c.off("## Empty") + 8)
        c.textView.insertNewline(nil)
        c.type("body")
        #expect(c.string == "T\n## Empty\nbody\n## Next")
        #expect(c.folded().isEmpty)                                     // visible this session
        #expect(c.reopened().folded() == ["body\n"])
    }

    @Test func clickOnChevronToggles() {
        let (c, _) = makeEditor(doc)
        c.caret(0)
        let r = c.layout.foldControlRect(atCharacter: c.off("## B"), origin: c.textView.textContainerOrigin)
        #expect(c.handleClick(at: NSPoint(x: r.midX, y: r.midY)))
        #expect(c.folded() == ["b1\n"])
    }

    @Test func returnAfterCollapsedHeadingKeepsItCollapsed() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 5, text: "## B")])
        c.caret(c.off("## B") + 4)
        c.textView.insertNewline(nil)
        c.type("new")
        #expect(c.string == "T\n# A\na1\n- item\n  - sub\n## B\nb1\nnew\n# C\nc1")
        #expect(c.folded() == ["b1\n"])
        #expect(c.collapsedLines == [CollapsedLine(line: 5, text: "## B")])
    }

    @Test func returnAfterFinalCollapsedHeading() {
        let (c, _) = makeEditor("T\n## B\nb1", collapsed: [CollapsedLine(line: 1, text: "## B")])
        c.caret(c.off("## B") + 4)
        c.textView.insertNewline(nil)
        c.type("new")
        #expect(c.string == "T\n## B\nb1\nnew")
        #expect(c.folded() == ["b1\n"])
        #expect(c.reopened().folded() == ["b1\nnew"])
    }

    @Test func editIntoFoldUnfolds() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 5, text: "## B")])
        c.caret(c.off("# C"))
        c.textView.deleteBackward(nil)
        #expect(c.string == doc)
        #expect(c.folded().isEmpty)
    }

    @Test func caretSkipsFold() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 5, text: "## B")])
        c.caret(c.off("## B") + 4)
        c.textView.moveRight(nil)
        #expect(c.caretAt == c.off("# C"))
    }

    @Test func codeFenceInsideSectionIsNoBoundary() {
        let (c, _) = makeEditor("T\n## S\n```\n# x\n```\ntail\n## N", collapsed: [CollapsedLine(line: 1, text: "## S")])
        #expect(c.folded() == ["```\n# x\n```\ntail\n"])
    }

    @Test func popoverIsViewOnly() {
        let (c, _) = makeEditor(doc)
        c.onCollapsedChange = nil
        c.toggle("## B")
        #expect(c.folded() == ["b1\n"])
    }

    @Test func typingWithCollapsedHeadingInLongNote() {
        var lines = ["# Top", "intro"]
        for i in 0..<300 { lines.append("## Section \(i)"); for j in 0..<9 { lines.append("- item \(i).\(j) **b**") } }
        let (c, _) = makeEditor("T\n" + lines.joined(separator: "\n"), collapsed: [CollapsedLine(line: 3, text: "## Section 0")])
        #expect(!c.folded().isEmpty)
        c.caret((c.string as NSString).range(of: "- item 150.4").location + 4)
        let clock = ContinuousClock()
        let t = clock.measure { for _ in 0..<50 { c.type("x") } }
        #expect(t < .seconds(1), "50 keystrokes took \(t)")
    }
}

/// Live folds are a snapshot; structure is recomputed on reopen and on re-collapse.
@MainActor @Suite struct SnapshotFolds {
    let doc = "T\n# A\na1\n## B\nb1"

    @Test func clickBelowFinalFoldAddsVisibleLine() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")])
        c.caret(2)
        #expect(c.handleClick(at: c.pointBelowText))
        #expect(c.string == doc + "\n")
        #expect(c.folded() == ["b1\n"])                        // the new break joins the fold
        #expect(c.caretAt == c.string.utf16.count)             // on the visible empty line
        #expect(c.collapsedLines == [CollapsedLine(line: 3, text: "## B")])
        // Again: reuses that empty line, no pile-up.
        c.caret(2)
        #expect(c.handleClick(at: c.pointBelowText))
        #expect(c.string == doc + "\n")
        #expect(c.caretAt == c.string.utf16.count)
    }

    @Test func clickBelowReusesExistingTrailingLine() {
        let (c, _) = makeEditor(doc + "\n", collapsed: [CollapsedLine(line: 3, text: "## B")])
        #expect(c.folded() == ["b1\n"])
        c.caret(2)
        #expect(c.handleClick(at: c.pointBelowText))
        #expect(c.string == doc + "\n")
        #expect(c.caretAt == c.string.utf16.count)
    }

    @Test func typedTextStaysVisibleThenFoldsOnReopen() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")])
        _ = c.handleClick(at: c.pointBelowText)
        c.type("more")
        c.textView.insertNewline(nil)
        c.type("still")
        #expect(c.string == "T\n# A\na1\n## B\nb1\nmore\nstill")
        #expect(c.folded() == ["b1\n"])                        // never grows during editing
        #expect(c.reopened().folded() == ["b1\nmore\nstill"])  // still under ## B → folds in
    }

    @Test func newHeadingAfterFoldStaysVisibleOnReopen() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")])
        _ = c.handleClick(at: c.pointBelowText)
        c.type("## C")
        c.textView.insertNewline(nil)
        c.type("c1")
        let r = c.reopened()
        #expect(r.folded() == ["b1\n"])
        #expect(r.collapsedLines == [CollapsedLine(line: 3, text: "## B")])
    }

    @Test func nestedHeadingTypedAfterFoldJoinsOnReopen() {
        let text = "T\n# A\na1"
        let (c, _) = makeEditor(text, collapsed: [CollapsedLine(line: 1, text: "# A")])
        _ = c.handleClick(at: c.pointBelowText)
        c.type("## Sub")
        c.textView.insertNewline(nil)
        c.type("s1")
        #expect(c.folded() == ["a1\n"])                          // visible this session
        #expect(c.reopened().folded() == ["a1\n## Sub\ns1"])     // an H2 is under the H1 → folds in
        c.textView.insertNewline(nil)
        c.type("# New")
        #expect(c.reopened().folded() == ["a1\n## Sub\ns1\n"])  // a new H1 stays visible
    }

    @Test func expandThenCollapsePicksUpNewText() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")])
        _ = c.handleClick(at: c.pointBelowText)
        c.type("more")
        c.toggle("## B")
        #expect(c.folded().isEmpty)
        c.toggle("## B")
        #expect(c.folded() == ["b1\nmore"])
    }

    @Test func typedTextAfterFoldLaysOutLikeAFullRelayout() {
        let (c, _) = makeEditor("T\n# A\na1\n# Final\nf1\nf2", collapsed: [CollapsedLine(line: 3, text: "# Final")])
        _ = c.handleClick(at: c.pointBelowText)
        c.type("typed after")
        let tc = c.textView.textContainer!
        func rects() -> [NSRect] {
            c.layout.ensureLayout(for: tc)
            let ns = c.string as NSString
            let start = ns.range(of: "typed").location
            return (start..<ns.length).map { c.layout.boundingRect(forGlyphRange: c.layout.glyphRange(forCharacterRange: NSRange(location: $0, length: 1), actualCharacterRange: nil), in: tc) }
        }
        let incremental = rects()
        let all = NSRange(location: 0, length: c.storage.length)
        c.layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        c.layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        let full = rects(); #expect(incremental == full, "\(incremental.prefix(3)) vs \(full.prefix(3))")   // no stale fragments (first char was lost before the fix)
    }

    @Test func commandDownLandsAfterFold() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")])
        c.caret(2)
        c.textView.moveToEndOfDocument(nil)
        #expect(c.string == doc + "\n")
        #expect(c.caretAt == c.string.utf16.count)
        #expect(c.folded() == ["b1\n"])
    }

    @Test func downArrowFromLastVisibleLine() {
        let (c, _) = makeEditor(doc + "\n", collapsed: [CollapsedLine(line: 3, text: "## B")])
        c.caret(c.off("## B") + 2)
        c.textView.moveDown(nil)
        #expect(c.caretAt == c.string.utf16.count)
        #expect(c.folded() == ["b1\n"])
        c.type("x")
        #expect(c.string == doc + "\nx")
        #expect(c.folded() == ["b1\n"])
    }

    @Test func caretAtEndAfterFoldIsNotSnappedBack() {
        let (c, _) = makeEditor(doc + "\n", collapsed: [CollapsedLine(line: 3, text: "## B")])
        c.caret(c.string.utf16.count)
        #expect(c.caretAt == c.string.utf16.count)
    }

    @Test func undoRemovesInsertedTrailingLine() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")])
        _ = c.handleClick(at: c.pointBelowText)
        #expect(c.string == doc + "\n")
        c.textView.undoManager?.undo()
        #expect(c.string == doc)
        #expect(c.folded() == ["b1"])
        c.textView.undoManager?.redo()
        #expect(c.string == doc + "\n")
        #expect(c.folded() == ["b1\n"])
    }

    @Test func collapsedListAtEnd() {
        let (c, _) = makeEditor("T\n- a\n  - b", collapsed: [CollapsedLine(line: 1, text: "- a")])
        #expect(c.handleClick(at: c.pointBelowText))
        #expect(c.string == "T\n- a\n  - b\n")
        #expect(c.folded() == ["  - b\n"])
        c.type("after")
        #expect(c.folded() == ["  - b\n"])
    }

    @Test func listReturnAddsItemAfterHiddenChildren() {
        let (c, _) = makeEditor("T\n- a\n  - b\n- c", collapsed: [CollapsedLine(line: 1, text: "- a")])
        c.caret(c.off("- a") + 3)
        c.textView.insertNewline(nil)
        c.type("x")
        #expect(c.string == "T\n- a\n  - b\n- x\n- c")
        #expect(c.folded() == ["  - b\n"])
    }

    @Test func editTouchingHiddenTextStillUnfolds() {
        let (c, _) = makeEditor(doc + "\n", collapsed: [CollapsedLine(line: 3, text: "## B")])
        c.caret(c.string.utf16.count)
        c.textView.deleteBackward(nil)          // the break that ends the hidden line
        #expect(c.string == doc + "\n")
        #expect(c.folded().isEmpty)
    }

    @Test func twoEditorsStayInSync() {
        let d = MemDoc(doc)
        let (main, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")], doc: d)
        let (pop, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 3, text: "## B")], doc: d)
        pop.onCollapsedChange = nil
        _ = main.handleClick(at: main.pointBelowText)
        main.type("more")
        #expect(pop.string == main.string)
        #expect(pop.folded() == ["b1\n"])        // the other editor's fold doesn't grow either
        #expect(main.folded() == ["b1\n"])
        // Text the other editor adds inside a range hidden here stays hidden here.
        let (pop2, _) = makeEditor("T\n## B\nb1\nb2\n# C", collapsed: [CollapsedLine(line: 1, text: "## B")], doc: MemDoc("T\n## B\nb1\nb2\n# C"))
        pop2.applyExternal("T\n## B\nb1\nzz\nb2\n# C")
        #expect(pop2.folded() == ["b1\nzz\nb2\n"])
    }
}
