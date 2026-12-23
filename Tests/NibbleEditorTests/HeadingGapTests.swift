import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

/// Regression: a hidden marker at a paragraph start must not change where the line sits
/// (TextKit 1 attached null glyphs after a line break to the previous fragment, dropping the
/// heading's paragraphSpacingBefore until the marker was revealed).
@MainActor @Suite struct HeadingGapTests {
    func geometry(_ c: NoteEditorController, line: String) -> (y: CGFloat, top: CGFloat) {
        c.layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: c.storage.length))
        let ns = c.string as NSString
        let start = ns.range(of: line).location
        let content = start + MarkdownParser.parse(line).contentStart
        let g = c.layout.glyphIndexForCharacter(at: content)
        var r = NSRange()
        let frag = c.layout.lineFragmentRect(forGlyphAt: g, effectiveRange: &r)
        let used = c.layout.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
        // The fragment must start at the line start (marker included), else spacing is lost.
        #expect(c.layout.characterIndexForGlyph(at: r.location) == start, "\(line): fragment starts mid-line")
        return (used.minY, used.minY - frag.minY)
    }

    @Test(arguments: ["# One", "## Two", "### Three", "#### Four", "##### Five", "###### Six", "> quoted"])
    func sameGapHiddenRevealedAndRestyled(_ line: String) {
        let (c, _) = makeEditor("Apps Scripts\nbody line\n\(line)\n```js\nx\n```\nafter")
        let end = c.storage.length
        let load = geometry(c, line: line)
        let start = (c.string as NSString).range(of: line).location
        c.caret(start + 1)
        #expect(c.hiddenRanges().allSatisfy { $0.location != start })
        let revealed = geometry(c, line: line)
        c.caret(end)
        let hidden = geometry(c, line: line)
        c.restyleAll()
        let restyled = geometry(c, line: line)
        #expect(load.y == revealed.y && revealed.y == hidden.y && hidden.y == restyled.y, "\(line): \(load) \(revealed) \(hidden) \(restyled)")
        // The heading's spacing before is honored.
        let before = c.para(at: start).paragraphSpacingBefore
        #expect(abs(load.top - before) < 0.01, "\(line): top \(load.top) vs \(before)")
    }

    @Test func headingRightAfterTitle() {
        let (c, _) = makeEditor("Apps Scripts\n### Back Up (F)\n```js\nx\n```")
        let a = geometry(c, line: "### Back Up (F)")
        c.caret(16); let b = geometry(c, line: "### Back Up (F)")
        c.caret(0); let d = geometry(c, line: "### Back Up (F)")
        #expect(a.y == b.y && b.y == d.y)
        #expect(a.top > 0)
    }
}
