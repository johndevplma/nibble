import Foundation
import Testing
@testable import NibbleCore

private func roles(_ text: String) -> [CodeLineRole?] {
    let ns = text as NSString
    let blocks = CodeBlocks.find(in: ns)
    return TextLines.lines(in: ns).map { CodeBlocks.role(ofLineAt: $0.range.location, in: blocks) }
}

@Suite struct FenceDetection {
    @Test func openContentClose() {
        #expect(roles("T\n```\nlet x\n```\nafter") == [nil, .openingFence, .content, .closingFence, nil])
    }
    @Test func language() {
        let ns = "T\n```swift\nx\n```" as NSString
        let b = CodeBlocks.find(in: ns)
        #expect(b.count == 1)
        #expect(b[0].language(in: ns) == "swift")
        #expect(b[0].range == NSRange(location: 2, length: ns.length - 2))
        #expect(CodeBlocks.find(in: "T\n```\nx\n```" as NSString)[0].language == nil)
    }
    @Test func unclosedRunsToEnd() {
        #expect(roles("T\n```\na\n- b\n") == [nil, .openingFence, .content, .content, .content])
        let ns = "T\n```\na" as NSString
        #expect(CodeBlocks.find(in: ns)[0].close == nil)
        #expect(CodeBlocks.find(in: ns)[0].range == NSRange(location: 2, length: 5))
    }
    @Test func indentedIsNotAFence() {
        #expect(roles("T\n  ```\nx") == [nil, nil, nil])
        #expect(roles("T\n- ```\nx") == [nil, nil, nil])
    }
    @Test func lineZeroIsNeverAFence() { #expect(roles("```\nx\n```") == [nil, nil, .openingFence]) }
    @Test func infoLineInsideBlockIsContent() {
        // "```swift" can't close a block; the next bare fence does.
        #expect(roles("T\n```\n```swift\n```\nx") == [nil, .openingFence, .content, .closingFence, nil])
    }
    @Test func closingNeedsAsManyBackticks() {
        #expect(roles("T\n````\n```\n````") == [nil, .openingFence, .content, .closingFence])
    }
    @Test func infoWithBackticksIsNotAFence() { #expect(roles("T\n```a`b\nx") == [nil, nil, nil]) }
    @Test func twoBlocks() {
        let b = CodeBlocks.find(in: "T\n```\na\n```\nmid\n```\nb\n```" as NSString)
        #expect(b.count == 2)
        #expect(roles("T\n```\na\n```\nmid\n```\nb\n```")[4] == nil)
    }
    @Test func candidatesSkipMidLineBackticks() {
        #expect(CodeBlocks.fenceCandidates(in: "T\nsay ```x```\n```\n" as NSString) == [14])
    }
    @Test func codeLinesParseLiterally() {
        let (_, lines) = MarkdownParser.parseDocument("T\n```\n- [ ] a **b**\n  # h\n> q\n```" as NSString)
        for l in lines[2...4] {
            #expect(l.isCode); #expect(l.marker == nil); #expect(l.heading == nil); #expect(l.quote == nil); #expect(l.spans.isEmpty)
        }
        #expect(lines[3].indentLength == 2)
    }
    @Test func codeListItemIsNotACollapseParent() {
        let (_, lines) = MarkdownParser.parseDocument("T\n```\n- a\n  - b\n```" as NSString)
        #expect(Collapse.children(of: 2, in: lines) == nil)
        // An item above a fence never takes code lines as children.
        let (_, l2) = MarkdownParser.parseDocument("T\n- a\n```\n  x\n```" as NSString)
        #expect(Collapse.children(of: 1, in: l2) == nil)
    }
}

@Suite struct QuoteParsing {
    @Test func marker() {
        let p = MarkdownParser.parse("> hi **b**")
        #expect(p.quote == NSRange(location: 0, length: 2)); #expect(p.contentStart == 2)
        #expect(p.spans.map(\.style) == [.bold]); #expect(!p.isListItem); #expect(p.heading == nil)
    }
    @Test func bareMarker() {
        let p = MarkdownParser.parse(">")
        #expect(p.quote == NSRange(location: 0, length: 1)); #expect(p.isContentEmpty)
    }
    @Test func notQuotes() {
        #expect(MarkdownParser.parse(">x").quote == nil)
        #expect(MarkdownParser.parse(" > x").quote == nil)
        #expect(MarkdownParser.parse("- > x").quote == nil)
    }
    @Test func markerRevealRule() {
        let p = MarkdownParser.parse("> abc")
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 10, selection: NSRange(location: 20, length: 0)) == [NSRange(location: 10, length: 2)])
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 10, selection: NSRange(location: 15, length: 0)).isEmpty)   // end of the quote line
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 10, selection: NSRange(location: 12, length: 0)).isEmpty)
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 10, selection: NSRange(location: 10, length: 0)).isEmpty)
    }
}

@Suite struct InlineCodeParsing {
    @Test func span() {
        let p = MarkdownParser.parse("a `x *y*` b")
        #expect(p.spans.map(\.style) == [.code])     // nothing parsed inside
        #expect(p.spans[0].contentRange == NSRange(location: 3, length: 5))
    }
    @Test func notSpans() {
        #expect(MarkdownParser.parse("``").spans.isEmpty)
        #expect(MarkdownParser.parse("```swift").spans.isEmpty)
        #expect(MarkdownParser.parse("a ` b").spans.isEmpty)
    }
    @Test func emphasisDoesNotCloseInsideCode() {
        #expect(MarkdownParser.parse("*a `b*` c").spans.map(\.style) == [.code])
        #expect(MarkdownParser.parse("**a `b` c**").spans.map(\.style) == [.bold, .code])
    }
    @Test func snippetStripsBackticks() { #expect(NoteListing.plain("use `git` now") == "use git now") }
}

private func ed(_ text: String, _ caret: Int, _ len: Int = 0) -> (NSString, NSRange) { (text as NSString, NSRange(location: caret, length: len)) }

@Suite struct CodeQuoteEditing {
    @Test func quoteReturnContinues() {
        let (ns, sel) = ed("T\n> hello", 9)
        let r = MarkdownEditing.returnEdit(in: ns, selection: sel)!
        #expect(r.apply(to: ns as String) == "T\n> hello\n> ")
        #expect(r.selection == NSRange(location: 12, length: 0))
    }
    @Test func quoteReturnOnEmptyEnds() {
        for t in ["T\n> a\n> ", "T\n> a\n>"] {
            let ns = t as NSString
            let r = MarkdownEditing.returnEdit(in: ns, selection: NSRange(location: ns.length, length: 0))!
            #expect(r.apply(to: t) == "T\n> a\n")
        }
    }
    @Test func codeReturnKeepsIndentNoList() {
        let (ns, sel) = ed("T\n```\n    - [ ] x\n```", 17)
        let r = MarkdownEditing.returnEdit(in: ns, selection: sel)!
        #expect(r.apply(to: ns as String) == "T\n```\n    - [ ] x\n    \n```")
        let (ns2, sel2) = ed("T\n```\n1. a", 10)
        #expect(MarkdownEditing.returnEdit(in: ns2, selection: sel2)!.apply(to: ns2 as String) == "T\n```\n1. a\n")
    }
    @Test func codeTabAtCaretAndLines() {
        let (ns, sel) = ed("T\n```\nab\n```", 7)
        #expect(MarkdownEditing.indent(in: ns, selection: sel).apply(to: ns as String) == "T\n```\na  b\n```")
        let t = "T\n```\na\nb\n```"
        let r = MarkdownEditing.indent(in: t as NSString, selection: NSRange(location: 2, length: 9))
        #expect(r.apply(to: t) == "T\n```\n  a\n  b\n```")   // fences untouched
        let o = MarkdownEditing.outdent(in: "T\n```\n   a\n\tb\n```" as NSString, selection: NSRange(location: 6, length: 7))
        #expect(o.apply(to: "T\n```\n   a\n\tb\n```") == "T\n```\n a\n\tb\n```")  // spaces only
        #expect(MarkdownEditing.indent(in: "T\n```\n" as NSString, selection: NSRange(location: 5, length: 0)).edits.isEmpty)  // on a fence
    }
    @Test func pasteInCodeIsVerbatim() {
        #expect(MarkdownEditing.sanitizePaste("\ta\r\n\tb\r", inCode: true) == "\ta\n\tb\n")
        #expect(MarkdownEditing.sanitizePaste("\ta", inCode: false) == "  a")
    }
    @Test func slashCommands() {
        let code = "T\n/code\n" as NSString
        let r = MarkdownEditing.slashCommandEdit(in: code, insertedAt: 7, inserted: "\n")!
        #expect(r.apply(to: code as String) == "T\n```\n\n```")
        #expect(r.selection == NSRange(location: 6, length: 0))
        let quote = "T\n/Quote \nx" as NSString
        let q = MarkdownEditing.slashCommandEdit(in: quote, insertedAt: 8, inserted: " ")!
        #expect(q.apply(to: quote as String) == "T\n> \nx")
        #expect(q.selection == NSRange(location: 4, length: 0))
        #expect(MarkdownEditing.slashCommandEdit(in: "/code\n" as NSString, insertedAt: 5, inserted: "\n") == nil)          // title
        #expect(MarkdownEditing.slashCommandEdit(in: "T\n /code\n" as NSString, insertedAt: 8, inserted: "\n") == nil)      // not column 0
        #expect(MarkdownEditing.slashCommandEdit(in: "T\n/codex\n" as NSString, insertedAt: 8, inserted: "\n") == nil)
        #expect(MarkdownEditing.slashCommandEdit(in: "T\n```\n/code\n" as NSString, insertedAt: 11, inserted: "\n") == nil) // in code
    }
    @Test func menuCodeBlock() {
        let t = "T\nline a\nline b\n"
        let r = MarkdownEditing.insertCodeBlock(in: t as NSString, selection: NSRange(location: 3, length: 10))!
        #expect(r.apply(to: t) == "T\n```\nline a\nline b\n```\n")
        let e = MarkdownEditing.insertCodeBlock(in: "T\n" as NSString, selection: NSRange(location: 2, length: 0))!
        #expect(e.apply(to: "T\n") == "T\n```\n\n```"); #expect(e.selection.location == 6)
        let after = MarkdownEditing.insertCodeBlock(in: "T\nabc" as NSString, selection: NSRange(location: 3, length: 0))!
        #expect(after.apply(to: "T\nabc") == "T\nabc\n```\n\n```"); #expect(after.selection.location == 10)
        #expect(MarkdownEditing.insertCodeBlock(in: "T\n```\nx" as NSString, selection: NSRange(location: 7, length: 0)) == nil)
    }
    @Test func menuQuoteToggles() {
        let t = "T\na\nb"
        let r = MarkdownEditing.toggleQuote(in: t as NSString, selection: NSRange(location: 2, length: 3))!
        let quoted = r.apply(to: t)
        #expect(quoted == "T\n> a\n> b")
        let u = MarkdownEditing.toggleQuote(in: quoted as NSString, selection: NSRange(location: 2, length: 7))!
        #expect(u.apply(to: quoted) == t)
        #expect(MarkdownEditing.toggleQuote(in: "T" as NSString, selection: NSRange(location: 0, length: 0)) == nil)
    }
}

@Suite struct BlockCopyTests {
    @Test func codeCopiesContentOnly() {
        let t = "T\n```swift\n\tlet a = 1\n  - [ ] b\n```\nafter" as NSString
        let c = BlockCopy.target(at: 14, in: t)!
        #expect(c.kind == .code)
        #expect(c.text == "\tlet a = 1\n  - [ ] b")
        #expect(c.range.location == 2)
        #expect(BlockCopy.target(at: 4, in: t)?.text == c.text)   // on the fence line too
        #expect(BlockCopy.target(at: t.length - 1, in: t) == nil)
    }
    @Test func emptyAndUnclosedCode() {
        #expect(BlockCopy.target(at: 4, in: "T\n```\n\n```" as NSString)?.text == "")
        #expect(BlockCopy.target(at: 7, in: "T\n```\nab\ncd\n" as NSString)?.text == "ab\ncd")
    }
    @Test func quoteStripsMarkers() {
        let t = "T\nbefore\n> one **b**\n>\n> two\nafter" as NSString
        let q = BlockCopy.target(at: 24, in: t)!
        #expect(q.kind == .quote)
        #expect(q.text == "one **b**\n\ntwo")
        #expect(q.range == NSRange(location: 9, length: 20))
        #expect(BlockCopy.target(at: 3, in: t) == nil)
        #expect(BlockCopy.target(at: 0, in: "> title\nx" as NSString) == nil)
    }
    @Test func snippetsSkipFencesAndStripQuotes() {
        #expect(NoteListing.snippet(of: "T\n```swift\nlet x = 1\n```") == "let x = 1")
        #expect(NoteListing.snippet(of: "T\n> quoted *text*") == "quoted text")
        #expect(NoteListing.snippet(of: "T\n```\n```\n\nbody") == "body")
    }
}
