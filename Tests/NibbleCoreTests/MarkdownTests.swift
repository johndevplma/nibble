import Foundation
import Testing
@testable import NibbleCore

private func caretText(_ s: String) -> (NSString, NSRange) {
    // "|" marks the caret, "[" "]" are not used; "«»" mark a selection.
    if let a = s.range(of: "«"), let b = s.range(of: "»") {
        let pre = String(s[..<a.lowerBound]), mid = String(s[a.upperBound..<b.lowerBound]), post = String(s[b.upperBound...])
        return ((pre + mid + post) as NSString, NSRange(location: (pre as NSString).length, length: (mid as NSString).length))
    }
    let r = s.range(of: "|")!
    let pre = String(s[..<r.lowerBound])
    return ((pre + String(s[r.upperBound...])) as NSString, NSRange(location: (pre as NSString).length, length: 0))
}

private func render(_ text: String, _ sel: NSRange) -> String {
    let m = NSMutableString(string: text)
    if sel.length == 0 { m.insert("|", at: sel.location) } else { m.insert("»", at: NSMaxRange(sel)); m.insert("«", at: sel.location) }
    return m as String
}

private func run(_ r: EditResult?, _ ns: NSString) -> String {
    guard let r else { return "nil" }
    return render(r.apply(to: ns as String), r.selection)
}

@Suite struct LineMarkerParsing {
    @Test func bullet() { #expect(MarkdownParser.parse("- a").marker?.kind == .bullet) }
    @Test func bulletNeedsSpace() { #expect(MarkdownParser.parse("-a").marker == nil) }
    @Test func numbered() {
        let p = MarkdownParser.parse("  12. x")
        #expect(p.marker?.kind == .numbered(12)); #expect(p.indentLength == 2); #expect(p.contentStart == 6)
    }
    @Test(arguments: [("[] x", false, false), ("[ ] x", false, false), ("- [ ] x", false, true), ("[x] x", true, false), ("- [x] x", true, true)])
    func checkboxes(_ s: String, _ checked: Bool, _ canonical: Bool) {
        let m = MarkdownParser.parse(s).marker
        #expect(m?.kind == .checkbox(checked: checked)); #expect(m?.isCanonical == canonical)
    }
    @Test func checkboxWinsOverBullet() { #expect(MarkdownParser.parse("- [ ] t").marker?.range.length == 6) }
    @Test func emptyItem() { let p = MarkdownParser.parse("  - "); #expect(p.isContentEmpty); #expect(p.isListItem) }
    @Test func plain() { #expect(MarkdownParser.parse("hello - world").marker == nil) }
    @Test func numberWithoutSpaceIsPlain() { #expect(MarkdownParser.parse("1.5 apples").marker == nil) }
}

@Suite struct InlineParsing {
    func styles(_ s: String) -> [InlineStyle] { MarkdownParser.parse(s).spans.map(\.style) }
    @Test func bold() { #expect(styles("a **b** c") == [.bold]) }
    @Test func italic() { #expect(styles("a *b* c") == [.italic]) }
    @Test func strike() { #expect(styles("~~b~~") == [.strikethrough]) }
    @Test func nested() { #expect(styles("**a *b* c**") == [.bold, .italic]) }
    @Test func tripleStar() { #expect(Set(styles("***x***")) == [.bold, .italic]) }
    @Test func emptyNotSpan() { #expect(styles("****").isEmpty) }
    @Test func spaceAfterOpenerNotSpan() { #expect(styles("a * b *").isEmpty) }
    @Test func markerNotParsedAsItalic() { #expect(styles("- item *x*") == [.italic]) }
    @Test func ranges() {
        let s = MarkdownParser.parse("x **bo**").spans[0]
        #expect(s.openRange == NSRange(location: 2, length: 2)); #expect(s.closeRange == NSRange(location: 6, length: 2))
        #expect(s.contentRange == NSRange(location: 4, length: 2))
    }
}

@Suite struct ListContinuation {
    func ret(_ s: String) -> String { let (ns, sel) = caretText(s); return run(MarkdownEditing.returnEdit(in: ns, selection: sel), ns) }
    @Test func bullet() { #expect(ret("- a|") == "- a\n- |") }
    @Test func numbered() { #expect(ret("1. a|") == "1. a\n2. |") }
    @Test func checkboxContinuesUnchecked() { #expect(ret("- [x] a|") == "- [x] a\n- [ ] |") }
    @Test func keepsIndent() { #expect(ret("  - a|") == "  - a\n  - |") }
    @Test func splitsContent() { #expect(ret("- ab|cd") == "- ab\n- |cd") }
    @Test func emptyItemEndsList() { #expect(ret("- a\n- |") == "- a\n|") }
    @Test func emptyNestedItemOutdents() { #expect(ret("- a\n  - |") == "- a\n- |") }
    @Test func emptyNestedCheckboxOutdentsOneLevel() { #expect(ret("- a\n    - [ ] |") == "- a\n  - [ ] |") }
    @Test func emptyOutdentedItemThenEndsList() { #expect(ret("- a\n- |") == "- a\n|") }
    @Test func plainLineDefault() { #expect(ret("hello|") == "nil") }
    @Test func caretInsideMarkerDefault() { #expect(ret("-| a") == "nil") }
}

@Suite struct Renumbering {
    func renum(_ s: String) -> String {
        let ns = s as NSString
        return EditResult(edits: MarkdownEditing.renumberEdits(in: ns, touching: NSRange(location: 0, length: 0)), selection: NSRange()).apply(to: s)
    }
    @Test func sequential() { #expect(renum("1. a\n1. b\n7. c") == "1. a\n2. b\n3. c") }
    @Test func startsAtTypedNumber() { #expect(renum("5. a\n1. b") == "5. a\n6. b") }
    @Test func nestedIndependent() { #expect(renum("1. a\n  1. x\n  5. y\n3. b") == "1. a\n  1. x\n  2. y\n2. b") }
    @Test func blankLineSplitsLists() { #expect(renum("1. a\n2. b\n\n7. c") == "1. a\n2. b\n\n7. c") }
    @Test func bulletBreaksSequenceAtSameLevel() { #expect(renum("1. a\n- b\n4. c") == "1. a\n- b\n4. c") }
    @Test func widthChange() {
        let s = (1...10).map { _ in "1. x" }.joined(separator: "\n")
        #expect(renum(s).hasSuffix("9. x\n10. x"))
    }
    @Test func blockFoundFromMiddle() {
        let s = "intro\n1. a\n1. b\n1. c"
        let ns = s as NSString
        let edits = MarkdownEditing.renumberEdits(in: ns, touching: NSRange(location: ns.length, length: 0))
        #expect(EditResult(edits: edits, selection: NSRange()).apply(to: s) == "intro\n1. a\n2. b\n3. c")
    }
}

@Suite struct IndentOutdent {
    func ind(_ s: String) -> String { let (ns, sel) = caretText(s); return run(MarkdownEditing.indent(in: ns, selection: sel), ns) }
    func out(_ s: String) -> String { let (ns, sel) = caretText(s); return run(MarkdownEditing.outdent(in: ns, selection: sel), ns) }
    @Test func single() { #expect(ind("- a|") == "  - a|") }
    @Test func multi() { #expect(ind("«- a\n- b»\n- c") == "  «- a\n  - b»\n- c") }
    @Test func selectionEndingAtLineStartExcludesLine() { #expect(ind("«a\n»b") == "  «a\n»b") }
    @Test func outdentSingle() { #expect(out("    - a|") == "  - a|") }
    @Test func outdentUpToTwo() { #expect(out(" - a|") == "- a|") }
    @Test func outdentMulti() { #expect(out("«  a\n    b»") == "«a\n  b»") }
    @Test func outdentNothing() { #expect(out("a|") == "a|") }
    @Test func numberedResetsOnIndent() { #expect(ind("1. a\n3. b|") == "1. a\n  1. b|") }
}

@Suite struct InlineToggle {
    func t(_ style: InlineStyle, _ s: String) -> String { let (ns, sel) = caretText(s); return run(MarkdownEditing.toggleInline(style, in: ns, selection: sel), ns) }
    @Test func wrapSelection() { #expect(t(.bold, "a «bc» d") == "a **«bc»** d") }
    @Test func unwrapSelection() { #expect(t(.bold, "a **«bc»** d") == "a «bc» d") }
    @Test func unwrapWholeSpanSelected() { #expect(t(.bold, "a «**bc**» d") == "a «bc» d") }
    @Test func caretInserts() { #expect(t(.italic, "a |") == "a *|*") }
    @Test func caretInsideRemoves() { #expect(t(.strikethrough, "~~a|b~~") == "a|b") }
    @Test func italicInsideBold() { #expect(t(.italic, "**«x»**") == "***«x»***") }
    @Test func wholeLineSelection() { #expect(t(.bold, "«ab\n»c") == "**«ab»**\nc") }
    @Test func multiLineNoop() { #expect(t(.bold, "«a\nb»") == "nil") }
}

@Suite struct CheckboxEditing {
    @Test func normalize() {
        let (ns, sel) = caretText("[] |")
        #expect(run(MarkdownEditing.checkboxNormalization(in: ns, selection: sel), ns) == "- [ ] |")
    }
    @Test func normalizeChecked() {
        let (ns, sel) = caretText("  [x] a|")
        #expect(run(MarkdownEditing.checkboxNormalization(in: ns, selection: sel), ns) == "  - [x] a|")
    }
    @Test func toggle() {
        let s = "a\n- [ ] b"
        let e = MarkdownEditing.toggleCheckbox(in: s as NSString, lineAt: 3)!
        #expect(EditResult(edits: [e], selection: NSRange()).apply(to: s) == "a\n- [x] b")
        let e2 = MarkdownEditing.toggleCheckbox(in: "[x] b", lineAt: 0)!
        #expect(EditResult(edits: [e2], selection: NSRange()).apply(to: "[x] b") == "- [ ] b")
    }
}

@Suite struct Paste {
    @Test func tabs() { #expect(MarkdownEditing.sanitizePaste("\t- a\r\n\t\tb") == "  - a\n    b") }
}

@Suite struct CollapseAndReveal {
    func parse(_ s: String) -> ([ParsedLine], [LineInfo]) {
        let ns = s as NSString
        let infos = TextLines.lines(in: ns)
        return (infos.map { MarkdownParser.parse(ns.substring(with: $0.range)) }, infos)
    }
    @Test func children() {
        let (p, _) = parse("- a\n  - b\n    c\n- d")
        #expect(Collapse.children(of: 0, in: p) == 1..<3)
        #expect(Collapse.children(of: 1, in: p) == 2..<3)
        #expect(Collapse.children(of: 3, in: p) == nil)
    }
    @Test func plainParentHasNoChildren() { let (p, _) = parse("a\n  b"); #expect(Collapse.children(of: 0, in: p) == nil) }
    @Test func hiddenRange() {
        let s = "- a\n  - b\n- d"
        let (p, i) = parse(s)
        #expect(Collapse.hiddenRange(of: 0, lines: p, infos: i) == NSRange(location: 4, length: 6))
    }
    @Test func hiddenRangeAtEnd() {
        let (p, i) = parse("- a\n  - b")
        #expect(Collapse.hiddenRange(of: 0, lines: p, infos: i) == NSRange(location: 4, length: 5))
    }
    @Test func resolveMovedLine() {
        let s = "new\n- a\n  - b"
        let (p, i) = parse(s)
        let texts = i.map { (s as NSString).substring(with: $0.range) }
        #expect(Collapse.resolve([CollapsedLine(line: 0, text: "- a")], lineTexts: texts, parsed: p) == [1])
        #expect(Collapse.resolve([CollapsedLine(line: 0, text: "gone")], lineTexts: texts, parsed: p).isEmpty)
    }
    @Test func reveal() {
        let line = MarkdownParser.parse("a **b** c")
        #expect(InlineReveal.hiddenMarkerRanges(line, lineStart: 10, selection: NSRange(location: 0, length: 0)).count == 2)
        #expect(InlineReveal.hiddenMarkerRanges(line, lineStart: 10, selection: NSRange(location: 12, length: 0)).isEmpty)  // at span start
        #expect(InlineReveal.hiddenMarkerRanges(line, lineStart: 10, selection: NSRange(location: 17, length: 0)).isEmpty)  // at span end
        #expect(InlineReveal.hiddenMarkerRanges(line, lineStart: 10, selection: NSRange(location: 18, length: 0)).count == 2)
        #expect(InlineReveal.hiddenMarkerRanges(line, lineStart: 10, selection: nil).count == 2)
    }
    @Test func linesTrailingNewline() { #expect(TextLines.lines(in: "a\n").count == 2); #expect(TextLines.lines(in: "").count == 1) }
}
