import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor private extension NoteEditorController {
    func off(_ s: String) -> Int { (string as NSString).range(of: s).location }
    /// Center (view coordinates) of the glyphs for `range`.
    func point(of range: NSRange) -> NSPoint {
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: storage.length))
        let g = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let r = layout.boundingRect(forGlyphRange: g, in: textView.textContainer!)
        let o = textView.textContainerOrigin
        return NSPoint(x: r.midX + o.x, y: r.midY + o.y)
    }
    func key(_ chars: String, _ mods: NSEvent.ModifierFlags) -> Bool {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: textView.window!.windowNumber,
                                 context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!
        return textView.performKeyEquivalent(with: e)
    }
    /// Ends the current undo group the way the end of a real key event does (groupsByEvent).
    func endEvent() { RunLoop.current.run(mode: .default, before: Date()) }
    func paste(_ s: String, raw: Bool = false) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        if raw { textView.pasteAsPlainText(nil) } else { textView.paste(nil) }
    }
}

@MainActor @Suite struct LinkStyling {
    @Test func linkTextAccentUnderlinedMarkersHidden() {
        let (c, _) = makeEditor("T\nsee [docs](https://a.com) and https://b.org.\nend")
        c.caret(c.string.utf16.count)
        let docs = c.off("docs")
        #expect(c.color(at: docs) == c.theme.colors.accent)
        #expect(c.storage.attribute(.underlineStyle, at: docs, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
        let open = c.off("[docs]")
        #expect(c.hiddenRanges() == [NSRange(location: open, length: 1), NSRange(location: open + 5, length: 16)])
        let bare = c.off("https://b.org")
        #expect(c.color(at: bare) == c.theme.colors.accent)
        #expect(c.color(at: bare + 13) != c.theme.colors.accent)   // trailing "." not part of it
        c.caret(docs + 1)
        #expect(c.hiddenRanges().isEmpty)
    }

    @Test func noLinksInCode() {
        let (c, _) = makeEditor("T\n```\n[a](https://a.com) https://b.org\n```")
        c.caret(0)
        #expect(c.hiddenRanges().allSatisfy { (c.string as NSString).substring(with: $0) == "```" })   // only fences
        #expect(c.color(at: c.off("[a]") + 1) == c.theme.colors.ink)
    }
}

@MainActor @Suite struct CommandClick {
    @Test func cmdClickOpensLinkTextAndBareURL() {
        let (c, _) = makeEditor("T\nread [docs](https://a.com/x) or https://b.org now")
        var opened: [URL] = []
        c.openURL = { opened.append($0) }
        c.caret(0)
        let docs = c.point(of: NSRange(location: c.off("docs"), length: 4))
        #expect(c.link(atPoint: docs)?.url.absoluteString == "https://a.com/x")
        #expect(c.openLink(atPoint: docs))
        let bare = c.point(of: NSRange(location: c.off("b.org"), length: 3))
        #expect(c.openLink(atPoint: bare))
        #expect(opened.map(\.absoluteString) == ["https://a.com/x", "https://b.org"])
        // Not on a link.
        let plain = c.point(of: NSRange(location: c.off("read"), length: 4))
        #expect(!c.openLink(atPoint: plain))
        // A plain click on the link is just a click (not a control).
        #expect(!c.handleClick(at: docs))
        #expect(opened.count == 2)
    }

    @Test func unsafeSchemesDoNotOpen() {
        let (c, _) = makeEditor("T\n[x](file:///etc/hosts)")
        var opened: [URL] = []
        c.openURL = { opened.append($0) }
        c.caret(0)
        #expect(!c.openLink(atPoint: c.point(of: NSRange(location: c.off("x]"), length: 1))))
        #expect(opened.isEmpty)
    }
}

@MainActor @Suite struct LinkEditing {
    @Test func cmdKBothCases() {
        let (c, _) = makeEditor("T\nsee docs")
        c.textView.setSelectedRange(NSRange(location: 6, length: 4))
        #expect(c.key("k", .command))
        #expect(c.string == "T\nsee [docs]()")
        #expect(c.textView.selectedRange() == NSRange(location: 13, length: 0))
        c.caret(c.string.utf16.count)
        c.insertLink()
        #expect(c.string == "T\nsee [docs]()[]()")
        #expect(c.textView.selectedRange().location == c.string.utf16.count - 3)
        let (code, _) = makeEditor("T\n```\nx")
        code.caret(7); code.insertLink()
        #expect(code.string == "T\n```\nx")
    }

    @Test func pasteURLOverSelectionMakesLinkOneUndo() {
        let (c, _) = makeEditor("T\nsee docs")
        c.textView.setSelectedRange(NSRange(location: 6, length: 4))
        c.paste("https://a.com")
        #expect(c.string == "T\nsee [docs](https://a.com)")
        c.textView.undoManager?.undo()
        #expect(c.string == "T\nsee docs")
    }

    @Test func pasteURLReplacesExistingLinkURL() {
        let (c, _) = makeEditor("T\n[docs](https://old.com)")
        c.textView.setSelectedRange(NSRange(location: 3, length: 4))
        c.paste("https://new.com")
        #expect(c.string == "T\n[docs](https://new.com)")
    }

    @Test func pasteFallbacks() {
        let (c, _) = makeEditor("T\nsee docs")
        c.textView.setSelectedRange(NSRange(location: 6, length: 4))
        c.paste("plain words")
        #expect(c.string == "T\nsee plain words")
        c.textView.setSelectedRange(NSRange(location: 6, length: 5))
        c.paste("https://a.com", raw: true)                       // Paste and Match Style: raw
        #expect(c.string == "T\nsee https://a.com words")
        let (code, _) = makeEditor("T\n```\nname\n```")
        code.textView.setSelectedRange(NSRange(location: 6, length: 4))
        code.paste("https://a.com")
        #expect(code.string == "T\n```\nhttps://a.com\n```")
        code.caret(code.off("```\n") + 4)
        code.paste("\tx")
        #expect(code.string.contains("\tx"))                       // still verbatim in code
    }

    @Test func pasteAndMatchStyleKey() {
        let (c, _) = makeEditor("T\nab")
        c.textView.setSelectedRange(NSRange(location: 2, length: 2))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("https://a.com", forType: .string)
        #expect(c.key("v", [.command, .option, .shift]))
        #expect(c.string == "T\nhttps://a.com")
    }
}

@MainActor @Suite struct RuleRendering {
    @Test func ruleHiddenUnlessCaretOnLine() {
        let (c, _) = makeEditor("T\nabove\n---\nbelow")
        let rule = c.off("---")
        c.caret(c.string.utf16.count)
        #expect(c.hiddenRanges() == [NSRange(location: rule, length: 3)])
        #expect(c.storage.attribute(.nibbleRule, at: rule, effectiveRange: nil) != nil)
        c.caret(rule + 1)
        #expect(c.hiddenRanges().isEmpty)
        #expect(c.color(at: rule) == c.theme.colors.secondaryInk)
        let r = c.layout.ruleRect(forLineAt: rule, origin: c.textView.textContainerOrigin)
        #expect(r.height > 0 && r.height <= 1)
        #expect(r.width > 300)
        // Revealed: the hairline starts after the characters; hidden: across the whole column.
        c.caret(c.string.utf16.count)
        let hidden = c.layout.ruleRect(forLineAt: rule, origin: c.textView.textContainerOrigin)
        #expect(r.minX > hidden.minX + 10)
        // Between the lines above and below.
        let above = c.point(of: NSRange(location: c.off("above"), length: 5)).y
        let below = c.point(of: NSRange(location: c.off("below"), length: 5)).y
        #expect(r.midY > above && r.midY < below)
    }

    @Test func titleAndCodeAreNotRules() {
        let (c, _) = makeEditor("---\nx\n```\n***\n```")
        c.caret(5)
        #expect(c.storage.attribute(.nibbleRule, at: 0, effectiveRange: nil) == nil)
        #expect(c.storage.attribute(.nibbleRule, at: c.off("***"), effectiveRange: nil) == nil)
        #expect(c.hiddenRanges().allSatisfy { (c.string as NSString).substring(with: $0) == "```" })   // only fences
    }

    @Test func dashedRuleIsNotAList() {
        let (c, _) = makeEditor("T\n- - -")
        #expect(c.storage.attribute(.nibbleMarker, at: 2, effectiveRange: nil) == nil)
        #expect(c.storage.attribute(.nibbleRule, at: 2, effectiveRange: nil) != nil)
    }

    @Test func lastLineRuleHasGeometry() {
        let (c, _) = makeEditor("T\nabove\n___")
        c.caret(0)
        let rule = c.off("___")
        let r = c.layout.ruleRect(forLineAt: rule, origin: c.textView.textContainerOrigin)
        let above = c.point(of: NSRange(location: c.off("above"), length: 5)).y
        #expect(r.midY > above)
    }
}

@MainActor @Suite struct UnderscoreInEditor {
    @Test func hiddenAndToggles() {
        let (c, _) = makeEditor("T\na _it_ snake_case_name")
        c.caret(c.string.utf16.count)
        let it = c.off("_it_")
        #expect(c.hiddenRanges() == [NSRange(location: it, length: 1), NSRange(location: it + 3, length: 1)])
        c.textView.setSelectedRange(NSRange(location: it + 1, length: 2))
        c.toggleInline(.italic)
        #expect(c.string == "T\na it snake_case_name")
    }
}

@MainActor @Suite struct CheckboxKey {
    @Test func cmdLCyclesAndUndo() {
        let (c, d) = makeEditor("T\nmilk")
        c.caret(6)
        #expect(c.key("l", .command))
        #expect(c.string == "T\n- milk")
        c.checkboxCommand()
        #expect(c.string == "T\n- [ ] milk")
        c.reduceMotionOverride = false
        c.checkboxCommand()
        #expect(c.string == "T\n- [x] milk")
        #expect(c.layout.checkAnimations[2] != nil)
        c.endEvent()
        c.checkboxCommand()
        #expect(d.text == "T\n- milk")
        c.textView.undoManager?.undo()
        #expect(c.string == "T\n- [x] milk")
    }

    @Test func reduceMotionNoAnimation() {
        let (c, _) = makeEditor("T\n- [ ] a")
        c.reduceMotionOverride = true
        c.caret(8)
        c.checkboxCommand()
        #expect(c.string == "T\n- [x] a")
        #expect(c.layout.checkAnimations.isEmpty)
    }

    @Test func emptyLineCaretAfterMarkerAndSelection() {
        let (c, _) = makeEditor("T\n\n- b\n1. n")
        c.caret(2)
        c.checkboxCommand()
        #expect(c.string == "T\n- \n- b\n1. n")
        #expect(c.textView.selectedRange().location == 4)
        c.type("a")
        #expect(c.string == "T\n- a\n- b\n1. n")
        c.endEvent()
        c.textView.setSelectedRange(NSRange(location: 2, length: c.string.utf16.count - 2))
        c.checkboxCommand()
        #expect(c.string == "T\n- [ ] a\n- [ ] b\n1. n")
        c.textView.undoManager?.undo()
        #expect(c.string == "T\n- a\n- b\n1. n")
        let (code, _) = makeEditor("T\n```\nx")
        code.caret(7); code.checkboxCommand()
        #expect(code.string == "T\n```\nx")
    }
}

@MainActor @Suite struct LineDeleteKeys {
    @Test func cmdDeleteToLineStartThenJoins() {
        let (c, _) = makeEditor("T\nfirst\nsecond line")
        c.caret(c.string.utf16.count)
        c.textView.deleteToBeginningOfLine(nil)
        #expect(c.string == "T\nfirst\n")
        #expect(c.textView.selectedRange().location == 8)
        c.textView.deleteToBeginningOfLine(nil)
        #expect(c.string == "T\nfirst")
        #expect(c.textView.selectedRange().location == 7)
    }

    @Test func optDeleteStopsAtLineStartThenJoins() {
        let (c, _) = makeEditor("T\nfirst\nab cd")
        c.caret(c.string.utf16.count)
        c.textView.deleteWordBackward(nil)
        #expect(c.string == "T\nfirst\nab ")
        c.textView.deleteWordBackward(nil)
        #expect(c.string == "T\nfirst\n")
        c.textView.deleteWordBackward(nil)
        #expect(c.string == "T\nfirst")
        #expect(c.textView.selectedRange().location == 7)
    }

    @Test func optDeleteMidLineDoesNotCrossLineStart() {
        let (c, _) = makeEditor("T\nfirst\n  ab")
        c.caret(c.string.utf16.count - 2)
        c.textView.deleteWordBackward(nil)
        #expect(c.string == "T\nfirst\nab")
        #expect(c.textView.selectedRange().location == 8)
    }
}
