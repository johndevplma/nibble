import Foundation
import Testing
@testable import JotCore

@Suite struct HeadingChildren {
    let doc = "T\n# A\na1\n## B\nb1\n### C\nc1\n## D\n```\n# not a heading\n```\nd1\n# E\ne1"

    func kids(_ heading: String) -> String? {
        let ns = doc as NSString
        let line = TextLines.lineRange(in: ns, at: ns.range(of: heading + "\n").location)
        return Collapse.headingChildren(ns, parent: line, blocks: CodeBlocks.find(in: ns)).map { ns.substring(with: $0) }
    }

    @Test func nestedLevels() {
        #expect(kids("# A") == "a1\n## B\nb1\n### C\nc1\n## D\n```\n# not a heading\n```\nd1\n")
        #expect(kids("## B") == "b1\n### C\nc1\n")
        #expect(kids("### C") == "c1\n")
        #expect(kids("## D") == "```\n# not a heading\n```\nd1\n")   // code headings are no boundary
    }
    @Test func endOfDocument() {
        let ns = doc as NSString
        let line = TextLines.lineRange(in: ns, at: ns.range(of: "# E").location)
        #expect(Collapse.headingChildren(ns, parent: line, blocks: CodeBlocks.find(in: ns)).map { ns.substring(with: $0) } == "e1")
    }
    @Test func noChildren() {
        let ns = "T\n## A\n## B\nx" as NSString
        #expect(Collapse.headingChildren(ns, parent: TextLines.lineRange(in: ns, at: 2), blocks: []) == nil)
        let last = "T\nx\n# End" as NSString
        #expect(Collapse.headingChildren(last, parent: TextLines.lineRange(in: last, at: 5), blocks: []) == nil)
        let title = "# Title\nbody" as NSString
        #expect(Collapse.headingChildren(title, parent: TextLines.lineRange(in: title, at: 0), blocks: []) == nil)
    }
    @Test func arrayVersionMatches() {
        let (_, lines) = MarkdownParser.parseDocument(doc as NSString)
        #expect(Collapse.children(of: 1, in: lines) == 2..<12)
        #expect(Collapse.children(of: 3, in: lines) == 4..<7)
        #expect(Collapse.children(of: 7, in: lines) == 8..<12)
        #expect(Collapse.children(of: 0, in: lines) == nil)   // title
        #expect(Collapse.children(of: 9, in: lines) == nil)   // "# not a heading" in code
    }
    @Test func resolvesPersistedHeading() {
        let ns = doc as NSString
        let infos = TextLines.lines(in: ns)
        let texts = infos.map { ns.substring(with: $0.range) }
        let (_, parsed) = MarkdownParser.parseDocument(ns)
        #expect(Collapse.resolve([CollapsedLine(line: 3, text: "## B"), CollapsedLine(line: 99, text: "# E")], lineTexts: texts, parsed: parsed) == [3, 12])
    }
}
