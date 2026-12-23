import Foundation
import Testing
@testable import NibbleCore

@Suite struct HeadingParsing {
    @Test func h1() {
        let p = MarkdownParser.parse("# Title")
        #expect(p.heading == HeadingMarker(level: 1, range: NSRange(location: 0, length: 2)))
        #expect(p.marker == nil); #expect(!p.isListItem); #expect(p.contentStart == 2)
    }
    @Test func h2() {
        let p = MarkdownParser.parse("## Section")
        #expect(p.heading == HeadingMarker(level: 2, range: NSRange(location: 0, length: 3)))
        #expect(p.contentStart == 3)
    }
    @Test(arguments: 1...6) func levelsOneToSix(_ n: Int) {
        let p = MarkdownParser.parse(String(repeating: "#", count: n) + " Deep")
        #expect(p.heading == HeadingMarker(level: n, range: NSRange(location: 0, length: n + 1)))
        #expect(p.marker == nil); #expect(p.contentStart == n + 1)
    }
    @Test func sevenHashesArePlain() { let p = MarkdownParser.parse("####### x"); #expect(p.heading == nil); #expect(p.marker == nil) }
    @Test func noHeadingInsideCode() {
        let ns = "T\n```\n### x\n```\n### y" as NSString
        let (_, lines) = MarkdownParser.parseDocument(ns)
        #expect(lines[2].heading == nil); #expect(lines[2].isCode)
        #expect(lines[4].heading?.level == 3)
    }
    @Test func snippetStripsAllLevels() {
        #expect(NoteListing.snippet(of: "T\n###### Six") == "Six")
        #expect(NoteListing.snippet(of: "T\n### Three **b**") == "Three b")
    }
    @Test func indentedIsPlain() { #expect(MarkdownParser.parse(" # x").heading == nil); #expect(MarkdownParser.parse("  ## x").heading == nil) }
    @Test func needsSpace() { #expect(MarkdownParser.parse("#tag").heading == nil); #expect(MarkdownParser.parse("##").heading == nil); #expect(MarkdownParser.parse("#").heading == nil) }
    @Test func emptyHeadingContent() { let p = MarkdownParser.parse("# "); #expect(p.heading?.level == 1); #expect(!p.isBlank) }
    @Test func inlineSpansInContent() {
        let p = MarkdownParser.parse("# a **b** *c*")
        #expect(p.spans.map(\.style) == [.bold, .italic])
        #expect(p.spans[0].openRange == NSRange(location: 4, length: 2))
    }
    @Test func bulletWithHashIsBullet() {
        let p = MarkdownParser.parse("- # x")
        #expect(p.heading == nil); #expect(p.marker?.kind == .bullet)
    }
    @Test func notACollapseParent() {
        let ns = "# H\n  - a" as NSString
        let infos = TextLines.lines(in: ns)
        let parsed = infos.map { MarkdownParser.parse(ns.substring(with: $0.range)) }
        #expect(Collapse.children(of: 0, in: parsed) == nil)
    }
}

@Suite struct HeadingEditing {
    func ret(_ text: String, caret: Int) -> EditResult? {
        MarkdownEditing.returnEdit(in: text as NSString, selection: NSRange(location: caret, length: 0))
    }
    @Test func returnIsPlainNewline() {
        #expect(ret("# Title", caret: 7) == nil)
        #expect(ret("## Sec", caret: 6) == nil)
        #expect(ret("x\n# Title", caret: 4) == nil)
        #expect(ret("x\n#### Four", caret: 11) == nil)
    }
    @Test func tabIndentsLikePlainLine() {
        let r = MarkdownEditing.indent(in: "# T" as NSString, selection: NSRange(location: 3, length: 0))
        #expect(r.apply(to: "# T") == "  # T")
        #expect(r.selection == NSRange(location: 5, length: 0))
        let o = MarkdownEditing.outdent(in: "# T" as NSString, selection: NSRange(location: 3, length: 0))
        #expect(o.edits.isEmpty)
    }
    @Test func boldToggleInsideHeading() {
        let r = MarkdownEditing.toggleInline(.bold, in: "# ab" as NSString, selection: NSRange(location: 2, length: 2))
        #expect(r?.apply(to: "# ab") == "# **ab**")
    }
    @Test func notRenumberedOrNormalized() {
        #expect(MarkdownEditing.checkboxNormalization(in: "# [ ] x" as NSString, selection: NSRange(location: 7, length: 0)) == nil)
    }
}

@Suite struct HeadingReveal {
    let line = MarkdownParser.parse("## Sec")
    func hidden(_ caret: Int, length: Int = 0) -> [NSRange] {
        InlineReveal.hiddenMarkerRanges(line, lineStart: 10, selection: NSRange(location: caret, length: length))
    }
    @Test func hiddenWhenCaretAway() {
        #expect(hidden(0) == [NSRange(location: 10, length: 3)])
        #expect(hidden(17) == [NSRange(location: 10, length: 3)])   // next line
        #expect(InlineReveal.hiddenMarkerRanges(line, lineStart: 10, selection: nil) == [NSRange(location: 10, length: 3)])
    }
    @Test func revealedAtEdgesAndInside() {
        #expect(hidden(10).isEmpty)   // line start
        #expect(hidden(11).isEmpty)   // inside the marker
        #expect(hidden(13).isEmpty)   // content start
    }
    @Test func selectionOverlapReveals() {
        #expect(hidden(12, length: 3).isEmpty)
        #expect(hidden(13, length: 3).isEmpty)                            // on the line, after the marker
        #expect(hidden(17, length: 3) == [NSRange(location: 10, length: 3)])  // on another line
    }
    @Test func staysRevealedWhileTypingTheHeading() {
        #expect(hidden(14).isEmpty)
        #expect(hidden(16).isEmpty)   // end of line
    }
    @Test func titleKeepsTheMarkerRule() {
        let title = MarkdownParser.parse("# Title")
        #expect(InlineReveal.hiddenMarkerRanges(title, lineStart: 0, selection: NSRange(location: 7, length: 0)) == [NSRange(location: 0, length: 2)])
        #expect(InlineReveal.hiddenMarkerRanges(title, lineStart: 0, selection: NSRange(location: 2, length: 0)).isEmpty)
    }
    @Test func headingAndInlineTogether() {
        let l = MarkdownParser.parse("# a **b**")
        let r = InlineReveal.hiddenMarkerRanges(l, lineStart: 0, selection: NSRange(location: 3, length: 0))
        #expect(r == [NSRange(location: 0, length: 2), NSRange(location: 4, length: 2), NSRange(location: 7, length: 2)])
    }
}
