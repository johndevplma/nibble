import AppKit
import Testing
@testable import NibbleEditor

/// Layout-manager side of long-block truncation. Attributes are set by hand (the styler sets them in the app).
@MainActor @Suite struct TruncationDraw {
    static let lines = (1...9).map { "line\($0)" }
    static let codeText = "T\n```\n" + lines.joined(separator: "\n") + "\n```\nafter"
    static let quoteText = "T\n" + lines.map { "> " + $0 }.joined(separator: "\n") + "\nafter"

    /// Truncates after the 6th line containing `line6`: footer on that line, hidden tail to `endMarker`'s line end.
    static func truncate(_ c: NoteEditorController, hiddenUntilBefore end: String, hidden: Int) -> (footer: NSRange, tail: NSRange) {
        let s = c.string as NSString
        let footer = s.lineRange(for: NSRange(location: s.range(of: "line6").location, length: 0))
        let endLoc = s.range(of: end).location
        let tail = NSRange(location: NSMaxRange(footer), length: endLoc - NSMaxRange(footer))
        apply(c, footer: footer, value: hidden, tail: tail)
        return (footer, tail)
    }

    static func apply(_ c: NoteEditorController, footer: NSRange, value: Int, tail: NSRange?) {
        let st = c.storage
        let para = (st.attribute(.paragraphStyle, at: footer.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        para.paragraphSpacing += EditorTheme.truncFooterHeight
        st.beginEditing()
        st.addAttribute(.nibbleTruncFooter, value: NSNumber(value: value), range: footer)
        st.addAttribute(.paragraphStyle, value: para, range: footer)
        if let tail { st.addAttribute(.nibbleTruncated, value: true, range: tail) }
        st.endEditing()
        MarkdownStyler.invalidateGlyphs(st, NSRange(location: 0, length: st.length))
        c.layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: st.length))
    }

    @Test func labels() {
        #expect(NibbleLayoutManager.truncationFooterLabel(hidden: 1) == "Show 1 more line")
        #expect(NibbleLayoutManager.truncationFooterLabel(hidden: 7) == "Show 7 more lines")
        #expect(NibbleLayoutManager.truncationFooterLabel(hidden: 0) == "Show less")
    }

    @Test func truncatedLinesHaveZeroHeight() {
        let (c, _) = makeEditor(Self.codeText)
        let (footer, tail) = Self.truncate(c, hiddenUntilBefore: "after", hidden: 4)
        let lm = c.layout
        // The hidden tail takes no vertical space: "after" starts right below the footer line's fragment.
        func frag(_ loc: Int) -> NSRect {
            lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: loc), effectiveRange: nil)
        }
        let afterLoc = (c.string as NSString).range(of: "after").location
        #expect(abs(frag(afterLoc).minY - frag(footer.location).maxY) < 0.5)
        #expect(lm.isCollapsedText(at: tail.location))
        #expect(!lm.isCollapsedText(at: tail.location - 1))
    }

    @Test func codeFooterInsidePanelBelowLastLine() {
        let (c, _) = makeEditor(Self.codeText)
        let (footer, _) = Self.truncate(c, hiddenUntilBefore: "after", hidden: 4)
        let lm = c.layout, o = c.textView.textContainerOrigin
        let rect = lm.truncationFooterRect(forLineAt: footer.location, origin: o)
        #expect(rect.height > 0)
        let g = lm.glyphRange(forCharacterRange: footer, actualCharacterRange: nil)
        let used = lm.lineFragmentUsedRect(forGlyphAt: g.location, effectiveRange: nil)
        #expect(rect.minY >= o.y + used.maxY - 0.5)
        var block = NSRange()
        _ = c.storage.attribute(.nibbleCode, at: footer.location, longestEffectiveRange: &block, in: NSRange(location: 0, length: c.storage.length))
        let panel = lm.codePanelRect(block, origin: o)
        #expect(panel.maxY >= rect.maxY)
        #expect(panel.minX <= rect.minX && panel.maxX >= rect.maxX)
        // Chip still at the top of the block.
        #expect(lm.copyButtonRect(block, code: true, origin: o).minY < used.minY + o.y)
    }

    @Test func showLessPanelContainsFooter() {
        let (c, _) = makeEditor(Self.codeText)
        let s = c.string as NSString
        let fence = s.lineRange(for: NSRange(location: s.range(of: "```\nafter").location, length: 0))
        Self.apply(c, footer: fence, value: 0, tail: nil)
        let o = c.textView.textContainerOrigin
        let rect = c.layout.truncationFooterRect(forLineAt: fence.location, origin: o)
        var block = NSRange()
        _ = c.storage.attribute(.nibbleCode, at: fence.location, longestEffectiveRange: &block, in: NSRange(location: 0, length: c.storage.length))
        #expect(rect.height > 0)
        #expect(c.layout.codePanelRect(block, origin: o).maxY >= rect.maxY)
    }

    @Test func quoteBarEndsAtLastVisibleLine() {
        let (c, _) = makeEditor(Self.quoteText)
        let (footer, _) = Self.truncate(c, hiddenUntilBefore: "after", hidden: 3)
        let lm = c.layout, o = c.textView.textContainerOrigin
        var block = NSRange()
        _ = c.storage.attribute(.nibbleQuote, at: footer.location, longestEffectiveRange: &block, in: NSRange(location: 0, length: c.storage.length))
        let bar = lm.quoteBarRect(block, origin: o)
        let rect = lm.truncationFooterRect(forLineAt: footer.location, origin: o)
        #expect(bar.maxY <= rect.minY + 1)
        #expect(bar.height > 0)
    }
}
