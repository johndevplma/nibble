import Foundation
import Testing
@testable import NibbleCore

@Suite struct HeadingChildren {
    let doc = "T\n# A\na1\n## B\nb1\n### C\nc1\n## D\n```\n# not a heading\n```\nd1\n# E\ne1"

    func kids(_ heading: String) -> String? {
        let ns = doc as NSString
        let line = TextLines.lineRange(in: ns, at: ns.range(of: heading + "\n").location)
        return Collapse.headingChildren(ns, parent: line, blocks: CodeBlocks.find(in: ns)).map { ns.substring(with: $0) }
    }

    @Test func nestedSections() {
        #expect(kids("# A") == "a1\n## B\nb1\n### C\nc1\n## D\n```\n# not a heading\n```\nd1\n")   // up to the next H1
        #expect(kids("## B") == "b1\n### C\nc1\n")                                                    // up to the next H2
        #expect(kids("### C") == "c1\n")
        #expect(kids("## D") == "```\n# not a heading\n```\nd1\n")   // code headings are no boundary
    }
    @Test func endOfDocument() {
        let ns = doc as NSString
        let line = TextLines.lineRange(in: ns, at: ns.range(of: "# E").location)
        #expect(Collapse.headingChildren(ns, parent: line, blocks: CodeBlocks.find(in: ns)).map { ns.substring(with: $0) } == "e1")
    }
    @Test func noChildren() {
        let ns = "T\n## A\n# B\nx" as NSString
        #expect(Collapse.headingChildren(ns, parent: TextLines.lineRange(in: ns, at: 2), blocks: []) == nil)   // higher level follows
        let lower = "T\n# A\n### B\nx" as NSString
        #expect(Collapse.headingChildren(lower, parent: TextLines.lineRange(in: lower, at: 2), blocks: []).map { lower.substring(with: $0) } == "### B\nx") // a lower heading is a child
        let last = "T\nx\n# End" as NSString
        #expect(Collapse.headingChildren(last, parent: TextLines.lineRange(in: last, at: 5), blocks: []) == nil)
        let title = "# Title\nbody" as NSString
        #expect(Collapse.headingChildren(title, parent: TextLines.lineRange(in: title, at: 0), blocks: []) == nil)
    }
    @Test func blankLinesBeforeNextHeadingStayVisible() {
        let ns = "T\n#### h4\nline 1\n\nline 3\n\n \n#### h4\nanother\n\n" as NSString
        let first = TextLines.lineRange(in: ns, at: 2)
        #expect(Collapse.headingChildren(ns, parent: first, blocks: []).map { ns.substring(with: $0) } == "line 1\n\nline 3\n")
        let second = TextLines.lineRange(in: ns, at: ns.range(of: "#### h4", options: .backwards).location)
        #expect(Collapse.headingChildren(ns, parent: second, blocks: []).map { ns.substring(with: $0) } == "another\n\n")   // end of document: all hidden
        let (_, lines) = MarkdownParser.parseDocument(ns)
        #expect(Collapse.children(of: 1, in: lines) == 2..<5)
        #expect(Collapse.children(of: 7, in: lines) == 8..<11)   // end of document: all hidden
        let onlyBlank = "T\n## A\n\n## B" as NSString
        #expect(Collapse.headingChildren(onlyBlank, parent: TextLines.lineRange(in: onlyBlank, at: 2), blocks: []) == nil)
        #expect(Collapse.children(of: 1, in: MarkdownParser.parseDocument(onlyBlank).1) == nil)
    }
    @Test func arrayVersionMatches() {
        let (_, lines) = MarkdownParser.parseDocument(doc as NSString)
        #expect(Collapse.children(of: 1, in: lines) == 2..<12)
        #expect(Collapse.children(of: 3, in: lines) == 4..<7)
        #expect(Collapse.children(of: 7, in: lines) == 8..<12)
        #expect(Collapse.children(of: 12, in: lines) == 13..<14)
        #expect(Collapse.children(of: 0, in: lines) == nil)   // title
        #expect(Collapse.children(of: 9, in: lines) == nil)   // "# not a heading" in code
    }
    @Test func collapsible() {
        let (_, lines) = MarkdownParser.parseDocument("# T\n## Empty\n## Full\nx\n- a\n- b\n  - c" as NSString)
        #expect(!Collapse.isCollapsible(0, in: lines))   // title
        #expect(Collapse.isCollapsible(1, in: lines))    // empty section still collapsible
        #expect(Collapse.isCollapsible(2, in: lines))
        #expect(!Collapse.isCollapsible(4, in: lines))   // list item without children
        #expect(Collapse.isCollapsible(5, in: lines))
    }
    @Test func resolvesPersistedHeading() {
        let ns = doc as NSString
        let infos = TextLines.lines(in: ns)
        let texts = infos.map { ns.substring(with: $0.range) }
        let (_, parsed) = MarkdownParser.parseDocument(ns)
        #expect(Collapse.resolve([CollapsedLine(line: 3, text: "## B"), CollapsedLine(line: 99, text: "# E")], lineTexts: texts, parsed: parsed) == [3, 12])
    }
    @Test func resolveKeepsEmptyHeading() {
        let ns = "T\n## Empty\n## Next\nx\n# Last" as NSString
        let texts = TextLines.lines(in: ns).map { ns.substring(with: $0.range) }
        let (_, parsed) = MarkdownParser.parseDocument(ns)
        let entries = [CollapsedLine(line: 1, text: "## Empty"), CollapsedLine(line: 4, text: "# Last"), CollapsedLine(line: 3, text: "x")]
        #expect(Collapse.resolve(entries, lineTexts: texts, parsed: parsed) == [1, 4])   // plain line dropped
    }
}
