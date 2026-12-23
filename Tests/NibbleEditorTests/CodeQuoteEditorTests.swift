import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor private extension NoteEditorController {
    func fontAt(_ i: Int) -> NSFont { storage.attribute(.font, at: i, effectiveRange: nil) as! NSFont }
    func isMono(_ i: Int) -> Bool { fontAt(i).fontDescriptor.symbolicTraits.contains(.monoSpace) }
    func offset(of s: String) -> Int { (string as NSString).range(of: s).location }
}

@MainActor @Suite struct CodeBlockStyling {
    let text = "T\n- [ ] task\n```swift\n- [ ] not a box **x**\n  # not heading\n```\n**bold** after"

    @Test func codeIsMonoAndLiteral() {
        let (c, _) = makeEditor(text)
        let box = c.offset(of: "- [ ] not")
        #expect(c.isMono(box)); #expect(c.isMono(c.offset(of: "**x**") + 2))
        #expect(c.isMono(c.offset(of: "```swift") + 4))
        #expect(c.storage.attribute(.nibbleMarker, at: box, effectiveRange: nil) == nil)
        #expect(c.storage.attribute(.nibbleCode, at: box, effectiveRange: nil) != nil)
        #expect(c.fontAt(c.offset(of: "# not") + 3).pointSize < 14)  // not heading-sized
        // Hidden in code: only the fence lines (caret away); outside, the trailing **bold** pair.
        c.caret(2)
        let after = c.offset(of: "**bold**")
        let fences = c.hiddenRanges().filter { $0.location < after }
        #expect(fences.allSatisfy { (c.string as NSString).substring(with: $0).hasPrefix("```") })
        #expect(c.hiddenRanges().filter { $0.location >= after } == [NSRange(location: after, length: 2), NSRange(location: after + 6, length: 2)])
        // Caret moving through code content reveals/hides nothing there but the fences.
        c.caret(box + 3)
        #expect(c.hiddenRanges().filter { $0.location < after }.allSatisfy { (c.string as NSString).substring(with: $0).hasPrefix("```") })
        #expect(!c.isMono(after + 3))
        #expect(c.storage.attribute(.nibbleMarker, at: 2, effectiveRange: nil) != nil)   // list above still a list
    }

    @Test func fenceLinesAreSmallAndDim() {
        let (c, _) = makeEditor(text)
        let open = c.offset(of: "```swift")
        #expect(c.fontAt(open).pointSize < c.fontAt(open + 10).pointSize)
        #expect(c.color(at: open) == c.theme.colors.secondaryInk)
        #expect(c.color(at: open + 10) == c.theme.colors.ink)
    }

    @Test func addingAndRemovingFenceRestylesFollowingLines() {
        let (c, _) = makeEditor("T\nabc\n- [ ] a\n**b** c\n- d")
        let item = c.offset(of: "- [ ] a")
        #expect(!c.isMono(item))
        c.caret(2); c.type("```\n")
        #expect(c.isMono(c.offset(of: "- [ ] a")))
        #expect(c.isMono(c.offset(of: "- d")))
        #expect(c.storage.attribute(.nibbleMarker, at: c.offset(of: "- d"), effectiveRange: nil) == nil)
        // Close it: lines after the closing fence are Markdown again.
        c.caret(c.offset(of: "**b**")); c.type("```\n")
        #expect(!c.isMono(c.offset(of: "**b**") + 2))
        #expect(c.storage.attribute(.nibbleMarker, at: c.offset(of: "- d"), effectiveRange: nil) != nil)
        // Remove the opening fence: everything back to normal.
        c.textView.setSelectedRange(NSRange(location: 2, length: 4))
        c.textView.delete(nil)
        #expect(!c.isMono(c.offset(of: "- [ ] a")))
        #expect(c.storage.attribute(.nibbleMarker, at: c.offset(of: "- [ ] a"), effectiveRange: nil) != nil)
    }

    @Test func undoOfFenceRestyles() {
        let (c, _) = makeEditor("T\nx\n- a")
        c.caret(2); c.type("```\n")
        #expect(c.isMono(c.offset(of: "- a")))
        c.textView.undoManager?.undo()
        #expect(c.string == "T\nx\n- a")
        #expect(!c.isMono(c.offset(of: "- a")))
    }

    @Test func collapsedItemThatBecomesCodeUnfolds() {
        let (c, _) = makeEditor("T\nx\n- a\n  - b", collapsed: [CollapsedLine(line: 2, text: "- a")])
        #expect(!c.styler.foldedRuns(c.storage).isEmpty)
        c.caret(2); c.type("```\n")
        #expect(c.styler.foldedRuns(c.storage).isEmpty)
        #expect(c.collapsedLines.isEmpty)
    }

    @Test func inlineCodeSpanIsMonoWithHiddenTicks() {
        let (c, _) = makeEditor("T\nuse `git` now")
        c.caret(0)
        #expect(c.isMono(7)); #expect(!c.isMono(2))
        #expect(c.hiddenRanges() == [NSRange(location: 6, length: 1), NSRange(location: 10, length: 1)])
    }
}

@MainActor @Suite struct CodeBlockEditing {
    @Test func returnKeepsIndentAndNeverContinuesList() {
        let (c, _) = makeEditor("T\n```\n  - a\n```")
        c.caret(11)
        c.textView.insertNewline(nil)
        #expect(c.string == "T\n```\n  - a\n  \n```")
        c.type("1. x"); c.textView.insertNewline(nil); c.type("1. y")
        #expect(c.string == "T\n```\n  - a\n  1. x\n  1. y\n```")   // no renumbering in code
    }

    @Test func noCheckboxNormalizationInCode() {
        let (c, _) = makeEditor("T\n```\n\n```")
        c.caret(6); c.type("["); c.type("]"); c.type(" ")
        #expect(c.string == "T\n```\n[] \n```")
    }

    @Test func tabAndBacktabInCode() {
        let (c, _) = makeEditor("T\n```\nab\n```")
        c.caret(7)
        c.textView.insertTab(nil)
        #expect(c.string == "T\n```\na  b\n```")
        c.caret(6)
        c.textView.insertBacktab(nil)
        #expect(c.string == "T\n```\na  b\n```")
        c.textView.setSelectedRange(NSRange(location: 6, length: 4))
        c.textView.insertTab(nil)
        #expect(c.string == "T\n```\n  a  b\n```")
        c.textView.insertBacktab(nil)
        #expect(c.string == "T\n```\na  b\n```")
    }

    @Test func inlineTogglesBeepInCode() {
        let (c, _) = makeEditor("T\n```\nword\n```")
        c.textView.setSelectedRange(NSRange(location: 6, length: 4))
        c.toggleInline(.bold)
        #expect(c.string == "T\n```\nword\n```")
    }

    @Test func pasteInCodeIsVerbatim() {
        let (c, _) = makeEditor("T\n```\n\n```\n")
        c.caret(6)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\tif x {\r\n\t\ty()\r\n\t}", forType: .string)
        c.textView.paste(nil)
        #expect(c.string == "T\n```\n\tif x {\n\t\ty()\n\t}\n```\n")
        c.caret(c.string.utf16.count)
        c.textView.paste(nil)
        #expect(c.string.hasSuffix("```\n  if x {\n    y()\n  }"))  // outside code: tabs → indent
    }

    @Test func typingAttributesInCodeAreMono() {
        let (c, _) = makeEditor("T\n```\n\n```")
        c.caret(6)
        #expect((c.textView.typingAttributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true)
        c.caret(0)
        #expect((c.textView.typingAttributes[.font] as? NSFont) == c.theme.font)
    }

    @Test func longNoteWithCodeBlocksTypesIncrementally() {
        var lines: [String] = []
        for i in 0..<3000 {
            if i % 30 == 10 { lines.append("```swift") }
            else if i % 30 == 20 { lines.append("```") }
            else { lines.append("- item \(i) with **bold** text") }
        }
        let (c, _) = makeEditor("T\n" + lines.joined(separator: "\n"))
        let ns = c.string as NSString
        let inCode = ns.range(of: "- item 1515 ").location   // inside a block (1510…1520)
        let outside = ns.range(of: "- item 1525 ").location
        #expect(c.isInCode(inCode)); #expect(!c.isInCode(outside))
        let clock = ContinuousClock()
        c.caret(inCode + 4)
        let t1 = clock.measure { for _ in 0..<50 { c.type("x") } }
        c.caret(ns.range(of: "- item 1525 ").location + 60)
        c.caret((c.string as NSString).range(of: "- item 1525 ").location + 4)
        let t2 = clock.measure { for _ in 0..<50 { c.type("y") } }
        #expect(t1 < .seconds(1), "50 keystrokes in code took \(t1)")
        #expect(t2 < .seconds(1), "50 keystrokes outside code took \(t2)")
    }
}

@MainActor @Suite struct QuoteEditing {
    @Test func returnContinuesAndEnds() {
        let (c, _) = makeEditor("T\n> a")
        c.caret(5)
        c.textView.insertNewline(nil)
        c.type("b")
        #expect(c.string == "T\n> a\n> b")
        c.textView.insertNewline(nil)
        c.textView.insertNewline(nil)
        #expect(c.string == "T\n> a\n> b\n")
    }

    @Test func markerHiddenWithCaretRevealAndBar() {
        let (c, _) = makeEditor("T\n> quote *it*\nx")
        c.caret(c.string.utf16.count)
        #expect(c.hiddenRanges().contains(NSRange(location: 2, length: 2)))
        c.caret(4)
        #expect(!c.hiddenRanges().contains(NSRange(location: 2, length: 2)))
        #expect(c.storage.attribute(.nibbleQuote, at: 5, effectiveRange: nil) != nil)
        #expect(c.para(at: 5).headIndent == c.theme.quoteIndent)
        #expect(c.para(at: 5).firstLineHeadIndent == c.theme.quoteIndent)
        #expect(c.storage.attribute(.nibbleQuote, at: c.string.utf16.count - 1, effectiveRange: nil) == nil)
    }

    @Test func titleQuoteHidesMarkerButHasNoBar() {
        let (c, _) = makeEditor("> Title\nx")
        c.caret(9)
        #expect(c.hiddenRanges() == [NSRange(location: 0, length: 2)])
        #expect(c.storage.attribute(.nibbleQuote, at: 3, effectiveRange: nil) == nil)
    }
}

@MainActor @Suite struct SlashCommands {
    @Test func codeViaReturnAndUndo() {
        let (c, d) = makeEditor("T\n/code")
        c.caret(7)
        c.textView.insertNewline(nil)
        #expect(c.string == "T\n```\n\n```")
        #expect(c.textView.selectedRange() == NSRange(location: 6, length: 0))
        #expect(d.text == c.string)
        c.textView.undoManager?.undo()
        #expect(c.string == "T\n/code")
    }

    @Test func codeViaInsertedNewline() {
        let (c, _) = makeEditor("T\n/CODE\nafter")
        c.caret(7)
        c.type("\n")
        #expect(c.string == "T\n```\n\n```\nafter")
        #expect(c.textView.selectedRange().location == 6)
    }

    @Test func quoteViaSpace() {
        let (c, _) = makeEditor("T\n/quote")
        c.caret(8)
        c.type(" ")
        #expect(c.string == "T\n> ")
        #expect(c.textView.selectedRange().location == 4)
        c.textView.undoManager?.undo()
        #expect(c.string == "T\n/quote")
    }

    @Test func typedLetterByLetter() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        for ch in "/quote " { c.type(String(ch)) }
        #expect(c.string == "T\n> ")
    }

    @Test func notInsideCodeOrMidLine() {
        let (c, _) = makeEditor("T\n```\n/code\n```")
        c.caret(11)
        c.type("\n")
        #expect(c.string == "T\n```\n/code\n\n```")
        let (m, _) = makeEditor("T\n/code x")
        m.caret(7); m.type(" ")
        #expect(m.string == "T\n/code  x")
    }

    @Test func notDuringMarkedText() {
        let (c, _) = makeEditor("T\n/code")
        c.caret(7)
        c.textView.setMarkedText(" ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(c.string == "T\n/code ")
        c.textView.unmarkText()
        #expect(c.string == "T\n/code ")
    }
}

@MainActor @Suite struct BlockMenuCommands {
    @Test func insertCodeBlockAroundSelection() {
        let (c, _) = makeEditor("T\na\nb")
        c.textView.setSelectedRange(NSRange(location: 2, length: 3))
        c.insertCodeBlock()
        #expect(c.string == "T\n```\na\nb\n```")
        #expect(c.isMono(6))
        c.textView.undoManager?.undo()
        #expect(c.string == "T\na\nb")
    }

    @Test func insertEmptyCodeBlock() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        c.insertCodeBlock()
        #expect(c.string == "T\n```\n\n```")
        #expect(c.textView.selectedRange().location == 6)
    }

    @Test func toggleQuote() {
        let (c, _) = makeEditor("T\nline")
        c.caret(4)
        c.insertQuote()
        #expect(c.string == "T\n> line")
        #expect(c.textView.selectedRange().location == 6)
        c.insertQuote()
        #expect(c.string == "T\nline")
    }

    @Test func keyEquivalents() {
        let (c, _) = makeEditor("T\nline")
        c.caret(4)
        func key(_ chars: String, _ mods: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: c.textView.window!.windowNumber,
                             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!
        }
        #expect(c.textView.performKeyEquivalent(with: key("'", .command)))
        #expect(c.string == "T\n> line")
        c.caret(c.string.utf16.count)
        #expect(c.textView.performKeyEquivalent(with: key("c", [.command, .option])))
        #expect(c.string == "T\n> line\n```\n\n```")
    }
}

@MainActor @Suite struct CopyButtons {
    let text = "T\n```swift\n\tlet a = 1\n```\n> one\n> two\nplain"

    @Test func copyBlockAtCaret() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "let"))
        #expect(c.canCopyBlockAtCaret)
        #expect(c.copyBlockAtCaret())
        #expect(NSPasteboard.general.string(forType: .string) == "\tlet a = 1")
        #expect(c.layout.copiedBlock == 2)
        c.caret(c.offset(of: "two"))
        #expect(c.copyBlockAtCaret())
        #expect(NSPasteboard.general.string(forType: .string) == "one\ntwo")
        c.caret(c.offset(of: "plain"))
        #expect(!c.canCopyBlockAtCaret)
        #expect(!c.copyBlockAtCaret())
        #expect(c.string == text)   // never edits
    }

    @Test func buttonShowsForCaretBlockOnly() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "plain"))
        #expect(c.layout.copyButtonBlocks.isEmpty)
        c.caret(c.offset(of: "let"))
        #expect(c.layout.copyButtonBlocks == [2])
        c.caret(c.offset(of: "one"))
        #expect(c.layout.copyButtonBlocks == [c.offset(of: "> one")])
    }

    @Test func clickOnButtonCopiesWithoutMovingCaret() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "let"))
        let t = c.copyTarget(at: c.offset(of: "let"))!
        let rect = c.copyButtonRect(for: t)
        #expect(rect.width > 0)
        // Inside the panel's top-right, on the opening fence line.
        #expect(c.copyTarget(atPoint: NSPoint(x: rect.midX, y: rect.midY))?.range == t.range)
        NSPasteboard.general.clearContents()
        let sel = c.textView.selectedRange()
        #expect(c.handleClick(at: NSPoint(x: rect.midX, y: rect.midY)))
        #expect(NSPasteboard.general.string(forType: .string) == "\tlet a = 1")
        #expect(c.textView.selectedRange() == sel)
        // A click elsewhere on the block is not the button.
        #expect(!c.isOnCopyButton(NSPoint(x: rect.minX - 120, y: rect.midY)))
        #expect(!c.handleClick(at: NSPoint(x: rect.minX - 120, y: rect.midY)))
    }

    @Test func hoverShowsQuoteButton() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "plain"))
        let q = c.copyTarget(at: c.offset(of: "one"))!
        let r = c.copyButtonRect(for: q)
        c.hover(at: NSPoint(x: r.midX, y: r.midY))
        #expect(c.layout.copyButtonBlocks == [q.range.location])
        #expect(c.isOnCopyButton(NSPoint(x: r.midX, y: r.midY)))
        c.hover(at: nil)
        #expect(c.layout.copyButtonBlocks.isEmpty)
    }

    @Test func copiedCheckClears() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "let"))
        c.copyBlockAtCaret()
        #expect(c.layout.copiedBlock != nil)
        c.clearCopied()
        #expect(c.layout.copiedBlock == nil)
    }

    @Test func hitRectEqualsChipRect() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "let"))
        let t = c.copyTarget(at: c.offset(of: "let"))!
        let rect = c.copyButtonRect(for: t)
        #expect(rect.width == NibbleLayoutManager.copyButtonSide && rect.height == NibbleLayoutManager.copyButtonSide)
        let sel = c.textView.selectedRange()
        let inside = NSPoint(x: rect.minX + 0.5, y: rect.minY + 0.5)
        let outside = NSPoint(x: rect.minX - 0.5, y: rect.minY + 0.5)
        #expect(!c.isOnCopyButton(outside))
        NSPasteboard.general.clearContents()
        #expect(!c.handleClick(at: outside) || NSPasteboard.general.string(forType: .string) == nil)
        #expect(c.isOnCopyButton(inside))
        #expect(c.handleClick(at: inside))
        #expect(NSPasteboard.general.string(forType: .string) == "\tlet a = 1")
        #expect(c.textView.selectedRange() == sel)
    }

    @Test func longQuoteLineKeepsChipRect() {
        let short = makeEditor(text).0
        let long = makeEditor("T\n```swift\n\tlet a = 1\n```\n> " + String(repeating: "word ", count: 40) + "\n> two\nplain").0
        let a = short.copyButtonRect(for: short.copyTarget(at: short.offset(of: "one"))!)
        let b = long.copyButtonRect(for: long.copyTarget(at: long.offset(of: "word"))!)
        #expect(a == b)
    }

    @Test func longQuoteLineWrapsBeforeChip() {
        let (c, _) = makeEditor("T\n> " + String(repeating: "word ", count: 40) + "\n> two\nplain")
        let t = c.copyTarget(at: c.offset(of: "word"))!
        let chip = c.copyButtonRect(for: t)
        let first = c.layout.glyphRange(forCharacterRange: NSRange(location: c.offset(of: "word"), length: 1), actualCharacterRange: nil)
        var line = NSRange()
        _ = c.layout.lineFragmentRect(forGlyphAt: first.location, effectiveRange: &line)
        #expect(line.length < t.range.length)                               // the quote did wrap
        // Last letter on the first line (the used rect counts the trailing space hanging past the wrap).
        let chars = c.layout.characterRange(forGlyphRange: line, actualGlyphRange: nil)
        let lastLetter = (c.string as NSString).rangeOfCharacter(from: CharacterSet.whitespaces.inverted, options: .backwards, range: chars)
        let ink = c.layout.boundingRect(forGlyphRange: c.layout.glyphRange(forCharacterRange: lastLetter, actualCharacterRange: nil), in: c.textView.textContainer!)
        #expect(c.textView.textContainerOrigin.x + ink.maxX <= chip.minX - EditorTheme.copyChipGap)
    }

    @Test func copiedStateSwitchesSymbol() {
        let (c, _) = makeEditor(text)
        let lm = c.layout
        #expect(lm.copyChipStyle(copied: false).symbol == "doc.on.doc")
        #expect(lm.copyChipStyle(copied: false).ink == lm.colors.ink)
        #expect(lm.copyChipStyle(copied: true).symbol == "checkmark")
        #expect(lm.copyChipStyle(copied: true).ink == lm.colors.accent)
        #expect(lm.copyChipStyle(copied: false).fill == lm.colors.paper)
        lm.increaseContrastOverride = true
        #expect(lm.copyChipStyle(copied: false).border == lm.colors.secondaryInk)
    }

    @Test func copiedPopRespectsReduceMotion() {
        let (c, _) = makeEditor(text)
        c.layout.reduceMotionOverride = true
        c.caret(c.offset(of: "let"))
        c.copyBlockAtCaret()
        #expect(c.layout.copiedAt == nil)
        #expect(c.layout.copiedIconScale() == 1)
        c.clearCopied()
        c.layout.reduceMotionOverride = false
        c.copyBlockAtCaret()
        let start = c.layout.copiedAt!
        #expect(abs(c.layout.copiedIconScale(now: start) - 0.8) < 0.001)
        #expect(c.layout.copiedIconScale(now: start + 1) == 1)
    }

    /// Long code line runs under the chip; the chip (drawn after glyphs) stays opaque paper.
    @Test func chipDrawsAboveText() {
        let (c, _) = makeEditor("T\n```swift\n" + String(repeating: "MMMMMMMMMM", count: 12) + "\n```\nplain")
        c.caret(c.offset(of: "MMM"))
        let t = c.copyTarget(at: c.offset(of: "MMM"))!
        let rect = c.copyButtonRect(for: t)
        let v = c.textView
        v.appearance = NSAppearance(named: .aqua)
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { Issue.record("no rep"); return }
        v.cacheDisplay(in: v.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / v.bounds.width
        // Just inside the chip's corner area, away from the icon and hairline.
        let p = NSPoint(x: rect.minX + 4, y: rect.midY)
        guard let px = rep.colorAt(x: Int(p.x * scale), y: Int(p.y * scale))?.usingColorSpace(.sRGB) else { Issue.record("no px"); return }
        var paper = NSColor.white
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance { paper = c.layout.colors.paper.usingColorSpace(.sRGB)! }
        #expect(abs(px.redComponent - paper.redComponent) < 0.03)
        #expect(abs(px.greenComponent - paper.greenComponent) < 0.03)
    }

    @Test func accessibilityCustomAction() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "let"))
        #expect(c.textView.accessibilityCustomActions()?.contains { $0.name == "Copy code block" } == true)
        c.caret(c.offset(of: "plain"))
        #expect(c.textView.accessibilityCustomActions()?.contains { $0.name.hasPrefix("Copy") } != true)
    }
}

@MainActor @Suite struct HeadingLevelStyling {
    @Test func sizesAndColors() {
        let (c, _) = makeEditor("T\n### h3\n#### h4\n##### h5\n###### h6\nbody")
        let body = c.theme.font.pointSize
        #expect(c.fontAt(c.offset(of: "h3")).pointSize == (body * 1.1).rounded())
        for h in ["h4", "h5", "h6"] {
            #expect(c.fontAt(c.offset(of: h)).pointSize == body)
            #expect(EditorTheme.weight(of: c.fontAt(c.offset(of: h))) > EditorTheme.weight(of: c.fontAt(c.offset(of: "body"))))
        }
        #expect(c.color(at: c.offset(of: "h6")) == c.theme.colors.secondaryInk)
        #expect(c.color(at: c.offset(of: "h5")) == c.theme.colors.ink)
        #expect(c.para(at: c.offset(of: "h3")).paragraphSpacingBefore > c.para(at: c.offset(of: "h4")).paragraphSpacingBefore)
        #expect(c.para(at: c.offset(of: "h4")).paragraphSpacingBefore > 0)
    }

    @Test func revealForH3AndH6() {
        let (c, _) = makeEditor("T\n### h3\n###### h6\nx")
        c.caret(c.string.utf16.count)
        #expect(c.hiddenRanges() == [NSRange(location: 2, length: 4), NSRange(location: 9, length: 7)])
        c.caret(6)
        #expect(c.hiddenRanges() == [NSRange(location: 9, length: 7)])
        c.caret(16)
        #expect(c.hiddenRanges() == [NSRange(location: 2, length: 4)])
    }

    @Test func returnOnH4IsPlainNewline() {
        let (c, _) = makeEditor("T\n#### Four")
        c.caret(11)
        c.textView.insertNewline(nil)
        c.type("x")
        #expect(c.string == "T\n#### Four\nx")
        #expect(c.fontAt(12).pointSize == c.theme.font.pointSize)
        #expect(EditorTheme.weight(of: c.fontAt(12)) < 0.2)
    }

    @Test func titleWithH3IsStyledOnce() {
        let (c, _) = makeEditor("### Title\nx")
        #expect(c.fontAt(5).pointSize == (c.theme.font.pointSize * EditorTheme.defaultTitleScale).rounded())
        #expect(c.hiddenRanges() == [NSRange(location: 0, length: 4)])
    }
}

@MainActor @Suite struct FenceHiding {
    let text = "T\n```js\nlet a = 1\n```\nafter"

    func hidden(_ c: NoteEditorController, _ s: String) -> Bool {
        let loc = c.offset(of: s)
        var r = NSRange()
        guard c.storage.attribute(.nibbleHidden, at: loc, effectiveRange: &r) != nil else { return false }
        return NSLocationInRange(loc + s.utf16.count - 1, r)
    }

    @Test func fencesHideUnlessCaretOnTheirLine() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "after"))
        #expect(hidden(c, "```js"))
        #expect(c.storage.attribute(.nibbleHidden, at: c.offset(of: "```\nafter"), effectiveRange: nil) != nil)
        #expect(c.storage.attribute(.nibbleHidden, at: c.offset(of: "let"), effectiveRange: nil) == nil)   // content literal
        c.caret(c.offset(of: "```js") + 2)
        #expect(!hidden(c, "```js"))
        #expect(c.storage.attribute(.nibbleHidden, at: c.offset(of: "```\nafter"), effectiveRange: nil) != nil)
        c.caret(c.offset(of: "```\nafter"))
        #expect(hidden(c, "```js"))
        #expect(c.storage.attribute(.nibbleHidden, at: c.offset(of: "```\nafter"), effectiveRange: nil) == nil)
    }

    @Test func hiddenFenceKeepsLineHeight() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "after"))
        let g = c.layout.glyphIndexForCharacter(at: c.offset(of: "let"))
        let hiddenTop = c.layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY
        c.caret(c.offset(of: "```js"))
        let shownTop = c.layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY
        #expect(hiddenTop == shownTop)   // no layout jump when the fence shows / hides
    }

    @Test func labelStillHighlights() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "after"))
        #expect(c.storage.attribute(.nibbleSyntax, at: c.offset(of: "let"), effectiveRange: nil) != nil)
        let js = "const a = 'x';\nfunction f() {\n  const b = document.getElementById(a);\n  if (b !== null) { return b; }\n}"
        let (u, _) = makeEditor("T\n```\n" + js + "\n```\nafter")
        u.caret(u.offset(of: "after"))
        #expect(u.storage.attribute(.nibbleSyntax, at: u.offset(of: "const"), effectiveRange: nil) != nil)   // auto-detected
    }

    @Test func caretWorksOnHiddenFence() {
        let (c, _) = makeEditor(text)
        c.caret(c.offset(of: "let"))
        c.textView.moveUp(nil)
        let sel = c.textView.selectedRange().location
        #expect(sel >= c.offset(of: "```js") && sel <= c.offset(of: "```js") + 5)
        #expect(!hidden(c, "```js"))
    }
}
