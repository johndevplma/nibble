import AppKit
import Testing
@testable import JotCore
@testable import JotEditor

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
        #expect(c.storage.attribute(.jotMarker, at: box, effectiveRange: nil) == nil)
        #expect(c.storage.attribute(.jotCode, at: box, effectiveRange: nil) != nil)
        #expect(c.fontAt(c.offset(of: "# not") + 3).pointSize < 14)  // not heading-sized
        // Hidden ranges only outside code: the trailing **bold** pair.
        c.caret(2)
        let after = c.offset(of: "**bold**")
        #expect(c.hiddenRanges() == [NSRange(location: after, length: 2), NSRange(location: after + 6, length: 2)])
        // Caret moving through code reveals/hides nothing there.
        c.caret(box + 3)
        #expect(c.hiddenRanges().allSatisfy { $0.location >= after })
        #expect(!c.isMono(after + 3))
        #expect(c.storage.attribute(.jotMarker, at: 2, effectiveRange: nil) != nil)   // list above still a list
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
        #expect(c.storage.attribute(.jotMarker, at: c.offset(of: "- d"), effectiveRange: nil) == nil)
        // Close it: lines after the closing fence are Markdown again.
        c.caret(c.offset(of: "**b**")); c.type("```\n")
        #expect(!c.isMono(c.offset(of: "**b**") + 2))
        #expect(c.storage.attribute(.jotMarker, at: c.offset(of: "- d"), effectiveRange: nil) != nil)
        // Remove the opening fence: everything back to normal.
        c.textView.setSelectedRange(NSRange(location: 2, length: 4))
        c.textView.delete(nil)
        #expect(!c.isMono(c.offset(of: "- [ ] a")))
        #expect(c.storage.attribute(.jotMarker, at: c.offset(of: "- [ ] a"), effectiveRange: nil) != nil)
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
        #expect(c.storage.attribute(.jotQuote, at: 5, effectiveRange: nil) != nil)
        #expect(c.para(at: 5).headIndent == c.theme.quoteIndent)
        #expect(c.para(at: 5).firstLineHeadIndent == c.theme.quoteIndent)
        #expect(c.storage.attribute(.jotQuote, at: c.string.utf16.count - 1, effectiveRange: nil) == nil)
    }

    @Test func titleQuoteHidesMarkerButHasNoBar() {
        let (c, _) = makeEditor("> Title\nx")
        c.caret(9)
        #expect(c.hiddenRanges() == [NSRange(location: 0, length: 2)])
        #expect(c.storage.attribute(.jotQuote, at: 3, effectiveRange: nil) == nil)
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
