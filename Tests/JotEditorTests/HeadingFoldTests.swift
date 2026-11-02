import AppKit
import Testing
@testable import JotCore
@testable import JotEditor

@MainActor private extension NoteEditorController {
    func off(_ s: String) -> Int { (string as NSString).range(of: s).location }
    func folded() -> [String] { styler.foldedRuns(storage).map { (string as NSString).substring(with: $0) } }
    func toggle(_ heading: String) { toggleCollapse(lineAt: TextLines.lineRange(in: string as NSString, at: off(heading))) }
}

@MainActor @Suite struct HeadingFolding {
    let doc = "T\n# A\na1\n- item\n  - sub\n## B\nb1\n# C\nc1"

    @Test func chevronAndCollapse() {
        var reported: [[CollapsedLine]] = []
        let (c, _) = makeEditor(doc)
        c.onCollapsedChange = { reported.append($0) }
        #expect(c.storage.attribute(.jotFoldable, at: c.off("# A"), effectiveRange: nil) as? NSNumber == false)
        #expect(c.storage.attribute(.jotFoldable, at: c.off("## B"), effectiveRange: nil) != nil)
        #expect(c.storage.attribute(.jotFoldable, at: 0, effectiveRange: nil) == nil)    // title
        c.toggle("## B")
        #expect(c.folded() == ["b1\n"])
        #expect(reported.last == [CollapsedLine(line: 5, text: "## B")])
        c.toggle("# A")
        #expect(c.folded() == ["a1\n- item\n  - sub\n## B\nb1\n"])          // nested fold inside
        #expect(c.collapsedLines == [CollapsedLine(line: 1, text: "# A"), CollapsedLine(line: 5, text: "## B")])
        c.toggle("# A")
        #expect(c.folded() == ["b1\n"])                                     // inner stays collapsed
    }

    @Test func persistenceRoundTrip() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 7, text: "# C"), CollapsedLine(line: 3, text: "- item")])
        #expect(c.folded() == ["  - sub\n", "c1"])
        #expect(c.collapsedLines == [CollapsedLine(line: 3, text: "- item"), CollapsedLine(line: 7, text: "# C")])
    }

    @Test func clickOnChevronToggles() {
        let (c, _) = makeEditor(doc)
        c.caret(0)
        let r = c.layout.foldControlRect(atCharacter: c.off("## B"), origin: c.textView.textContainerOrigin)
        #expect(c.handleClick(at: NSPoint(x: r.midX, y: r.midY)))
        #expect(c.folded() == ["b1\n"])
    }

    @Test func returnAfterCollapsedHeading() {
        let (c, _) = makeEditor(doc, collapsed: [CollapsedLine(line: 5, text: "## B")])
        c.caret(c.off("## B") + 4)
        c.textView.insertNewline(nil)
        c.type("new")
        #expect(c.string == "T\n# A\na1\n- item\n  - sub\n## B\nb1\nnew\n# C\nc1")
        #expect(c.folded().isEmpty)
        #expect(c.collapsedLines.isEmpty)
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
        #expect(c.textView.selectedRange().location == c.off("# C"))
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
