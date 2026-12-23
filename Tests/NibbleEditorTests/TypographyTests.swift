import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor private func editor(_ text: String, theme: EditorTheme = .default, width: CGFloat = 500, scrollPastEnd: Bool = true) -> (NoteEditorController, NSWindow) {
    let c = NoteEditorController(theme: theme, scrollPastEnd: scrollPastEnd)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
    window.contentView = c.scrollView
    c.load(MemDoc(text))
    window.makeFirstResponder(c.textView)
    return (c, window)
}

@MainActor extension NoteEditorController {
    func font(at i: Int) -> NSFont { storage.attribute(.font, at: i, effectiveRange: nil) as! NSFont }
    func color(at i: Int) -> NSColor? { storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor }
    func para(at i: Int) -> NSParagraphStyle { storage.attribute(.paragraphStyle, at: i, effectiveRange: nil) as! NSParagraphStyle }
}

@MainActor @Suite struct TitleAndHeadingStyling {
    let body: CGFloat = 14

    @Test func sizesTitleH1H2Body() {
        let (c, _) = editor("Title\n# One\n## Two\n### three\nbody")
        let title = c.font(at: 0).pointSize, h1 = c.font(at: 8).pointSize, h2 = c.font(at: 15).pointSize
        let h3 = c.font(at: 21).pointSize, b = c.font(at: 31).pointSize
        #expect(b == body); #expect(h3 == (body * EditorTheme.heading3Scale).rounded())
        #expect(title > h1); #expect(h1 > h2); #expect(h2 > h3); #expect(h3 > b)
        #expect(title == (body * EditorTheme.defaultTitleScale).rounded())
        #expect(h1 == (body * EditorTheme.heading1Scale).rounded())
        #expect(h2 == (body * EditorTheme.heading2Scale).rounded())
        #expect(EditorTheme.weight(of: c.font(at: 8)) > EditorTheme.weight(of: c.font(at: 31)))
        #expect(c.para(at: 8).paragraphSpacingBefore > 0)
        #expect(c.para(at: 31).paragraphSpacingBefore == 0)
    }

    @Test func headingOnLineZeroIsStyledOnceAsTitle() {
        let (c, _) = editor("# Title\nx")
        c.caret(9)
        let title = (body * EditorTheme.defaultTitleScale).rounded()
        #expect(c.font(at: 3).pointSize == title)
        #expect(c.font(at: 0).pointSize == title)    // the marker too, so reveal doesn't jump sizes
        #expect(c.para(at: 3).paragraphSpacingBefore == 0)
        #expect(c.hiddenRanges() == [NSRange(location: 0, length: 2)])
        #expect(c.string == "# Title\nx")         // characters untouched
    }

    @Test func listItemOnLineZeroIsTitleSizedButStillAMarker() {
        let (c, _) = editor("- [ ] milk\nx")
        #expect(c.font(at: 7).pointSize == (body * EditorTheme.defaultTitleScale).rounded())
        #expect(c.storage.attribute(.nibbleMarker, at: 0, effectiveRange: nil) as? Int == MarkerDecoration.unchecked.rawValue)
        c.caret(10)
        c.textView.insertNewline(nil)
        #expect(c.string == "- [ ] milk\n- [ ] \nx")
    }

    @Test func boldInsideHeadingIsHeavier() {
        let (c, _) = editor("T\n## a **b**")
        #expect(c.font(at: 9).pointSize == c.font(at: 5).pointSize)
        #expect(EditorTheme.weight(of: c.font(at: 9)) > EditorTheme.weight(of: c.font(at: 5)))
    }

    @Test func typingTurnsLineIntoHeadingAndBack() {
        let (c, _) = editor("T\nabc")
        c.caret(2); c.type("# ")
        #expect(c.font(at: 5).pointSize == (body * EditorTheme.heading1Scale).rounded())
        c.caret(4); c.textView.deleteBackward(nil)
        #expect(c.string == "T\n#abc")
        #expect(c.font(at: 4).pointSize == body)
    }
}

@MainActor @Suite struct HeadingRevealInEditor {
    // "T\n## Sec\nbody": heading line starts at 2, marker [2, 5), content starts at 5.
    let text = "T\n## Sec\nbody"

    @Test func hiddenWhenCaretAway() {
        let (c, _) = editor(text)
        c.caret(12)
        #expect(c.hiddenRanges() == [NSRange(location: 2, length: 3)])
    }

    @Test func revealedAtContentStartLineStartAndInside() {
        let (c, _) = editor(text)
        for loc in [5, 2, 3] {
            c.caret(12)
            c.caret(loc)
            #expect(c.hiddenRanges().isEmpty, "caret \(loc)")
        }
        c.caret(7)
        #expect(c.hiddenRanges().isEmpty)     // still on the heading line
        c.caret(10)
        #expect(c.hiddenRanges() == [NSRange(location: 2, length: 3)])
    }

    @Test func typingAHeadingKeepsItsMarkerVisible() {
        let (c, _) = editor("T\nbody")
        c.caret(2)
        c.type("#### new")
        #expect(c.hiddenRanges().isEmpty)
        c.caret(c.string.count)            // move to the end of the note (same line here)
        c.textView.insertNewline(nil)
        #expect(c.hiddenRanges() == [NSRange(location: 2, length: 5)])
    }

    @Test func backspaceAtContentStartDeletesVisibleSpace() {
        let (c, _) = editor(text)
        c.caret(5)
        c.textView.deleteBackward(nil)
        #expect(c.string == "T\n##Sec\nbody")
        #expect(c.hiddenRanges().isEmpty)
    }

    @Test func arrowLeftFromContentWalksIntoMarker() {
        let (c, _) = editor(text)
        c.caret(6)
        c.textView.moveLeft(nil)
        #expect(c.textView.selectedRange().location == 5)
        #expect(c.hiddenRanges().isEmpty)
        c.textView.moveLeft(nil)
        #expect(c.textView.selectedRange().location == 4)
        c.textView.moveRight(nil); c.textView.moveRight(nil); c.textView.moveRight(nil)
        #expect(c.textView.selectedRange().location == 7)
        #expect(c.hiddenRanges().isEmpty)
        c.caret(10)
        #expect(c.hiddenRanges() == [NSRange(location: 2, length: 3)])
    }

    @Test func returnOnHeadingIsPlainNewline() {
        let (c, _) = editor(text)
        c.caret(8)
        c.textView.insertNewline(nil)
        c.type("x")
        #expect(c.string == "T\n## Sec\nx\nbody")
        #expect(c.font(at: 9).pointSize == 14)
    }

    @Test func selectionOverlappingMarkerReveals() {
        let (c, _) = editor(text)
        c.textView.setSelectedRange(NSRange(location: 0, length: 4))
        #expect(c.hiddenRanges().isEmpty)
    }

    @Test func voiceOverValueIsTheFullText() {
        let (c, _) = editor(text + "\n- [ ] a **b**")
        c.caret(0)
        #expect((c.textView.accessibilityValue() as? String) == c.string)
    }
}

@MainActor @Suite struct ThemeBehavior {
    static let paper = NSColor(name: "testPaper") { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.97, blue: 0.94, alpha: 1)
    }
    static let colors = EditorColors(paper: paper, ink: .systemBrown, secondaryInk: .systemGray, accent: .systemOrange, onAccent: .black)

    @Test func legacyInitKeepsSystemColors() {
        let t = EditorTheme(font: .systemFont(ofSize: 13))
        #expect(t.colors == .system); #expect(t.maxTextWidth == 0)
    }

    @Test func colorChangeRestylesLive() {
        let (c, _) = editor("T\nbody\n- [x] done\n1. n")
        c.theme = EditorTheme(font: .systemFont(ofSize: 14), colors: Self.colors)
        #expect(c.color(at: 3) == .systemBrown)
        #expect(c.color(at: 15) == .systemGray)    // checked-item text
        #expect(c.color(at: 20) == .systemGray)    // number
        #expect(c.textView.backgroundColor == Self.paper)
        #expect(c.scrollView.backgroundColor == Self.paper)
        #expect(c.textView.insertionPointColor == .systemOrange)
        #expect(c.layout.colors == Self.colors)
        #expect(c.textView.selectedTextAttributes[.backgroundColor] != nil)
        #expect((c.textView.typingAttributes[.foregroundColor] as? NSColor) == .systemBrown)
    }

    @Test func fontChangeRestyles() {
        let (c, _) = editor("T\n## h\nbody")
        c.theme = EditorTheme(font: .systemFont(ofSize: 20))
        #expect(c.font(at: 8).pointSize == 20)
        #expect(c.font(at: 5).pointSize == 24)
        #expect(c.font(at: 0).pointSize == (20 * EditorTheme.defaultTitleScale).rounded())
    }

    @Test func appearanceChangeRedrawsPaper() {
        let (c, window) = editor("T\nbody", theme: EditorTheme(font: .systemFont(ofSize: 14), colors: Self.colors))
        func pixel() -> NSColor? {
            let v = c.textView
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            return rep.colorAt(x: Int(rep.pixelsWide) - 3, y: Int(rep.pixelsHigh) - 3)?.usingColorSpace(.sRGB)
        }
        window.appearance = NSAppearance(named: .aqua)
        let light = pixel()
        window.appearance = NSAppearance(named: .darkAqua)
        let dark = pixel()
        #expect((light?.brightnessComponent ?? 0) > 0.85)
        #expect((dark?.brightnessComponent ?? 1) < 0.3)
        window.appearance = NSAppearance(named: .aqua)
        #expect((pixel()?.brightnessComponent ?? 0) > 0.85)
    }

    @Test func selectionColorResolvesPerAppearance() {
        let sel = Self.colors.selection
        var light: NSColor?, dark: NSColor?
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance { light = sel.usingColorSpace(.sRGB) }
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance { dark = sel.usingColorSpace(.sRGB) }
        #expect(light!.alphaComponent > 0.1 && light!.alphaComponent < 0.5)
        #expect(dark!.alphaComponent > light!.alphaComponent)
    }

    @Test func measureCentersColumnAndTracksResize() {
        let (c, window) = editor("T\nbody", theme: EditorTheme(font: .systemFont(ofSize: 14), maxTextWidth: 600), width: 1000)
        #expect(c.textView.textContainerInset.width == 180)   // (1000 - 600 - 2*20) / 2
        #expect(c.textView.textContainer!.size.width == 640)
        #expect(c.textView.textContainer!.lineFragmentPadding == 20)
        window.setContentSize(NSSize(width: 800, height: 400))
        #expect(c.textView.textContainerInset.width == 80)
        window.setContentSize(NSSize(width: 600, height: 400))
        #expect(c.textView.textContainerInset.width == 24)    // narrower than the measure: minimum margin
        c.theme = EditorTheme(font: .systemFont(ofSize: 14), maxTextWidth: 0)
        #expect(c.textView.textContainerInset.width == 24)
    }

    @Test func popoverWidthIsCompactWithoutScrollPastEnd() {
        let (c, _) = editor("T\nbody", theme: EditorTheme(font: .systemFont(ofSize: 14), maxTextWidth: 600), width: 380, scrollPastEnd: false)
        #expect(c.textView.textContainerInset.width == 8)
        #expect(c.textView.frame.height <= c.scrollView.contentSize.height + 0.5)
    }

    @Test func scrollPastEndInMainEditor() {
        let body = (0..<80).map { "line \($0)" }.joined(separator: "\n")
        let (c, _) = editor("T\n" + body, theme: EditorTheme(font: .systemFont(ofSize: 14), maxTextWidth: 600), width: 900)
        let used = c.layout.usedRect(for: c.textView.textContainer!).height
        #expect(c.textView.frame.height > used + c.scrollView.contentSize.height * 0.5)
    }
}

@MainActor @Suite struct CheckAnimation {
    @Test func checkingStartsAnimation() {
        let (c, _) = editor("T\n- [ ] a")
        c.reduceMotionOverride = false
        c.toggleCheckbox(lineAt: 2)
        #expect(c.layout.checkAnimations[2] != nil)
        #expect(c.layout.checkProgress(at: 2) < 1)
        c.toggleCheckbox(lineAt: 2)   // unchecking doesn't add one
        #expect(c.layout.checkAnimations.count == 1)
    }

    @Test func reduceMotionSkipsAnimation() {
        let (c, _) = editor("T\n- [ ] a")
        c.reduceMotionOverride = true
        c.toggleCheckbox(lineAt: 2)
        #expect(c.string == "T\n- [x] a")
        #expect(c.layout.checkAnimations.isEmpty)
        #expect(c.layout.checkProgress(at: 2) == 1)
    }

    @Test func animationFinishes() {
        let (c, _) = editor("T\n- [ ] a")
        c.reduceMotionOverride = false
        c.toggleCheckbox(lineAt: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        #expect(c.layout.checkAnimations.isEmpty)
    }

    @Test func partialCheckPath() {
        let pts = [NSPoint(x: 0, y: 0), NSPoint(x: 10, y: 0), NSPoint(x: 10, y: 10)]
        #expect(NibbleLayoutManager.partialPolyline(pts, fraction: 0.25).currentPoint == NSPoint(x: 5, y: 0))
        #expect(NibbleLayoutManager.partialPolyline(pts, fraction: 1).currentPoint == NSPoint(x: 10, y: 10))
    }
}

@MainActor @Suite struct InitialCaretTests {
    @Test func headingTitleOpensWithMarkerHidden() {
        let (c, _) = makeEditor("# Title\nbody")
        #expect(c.textView.selectedRange() == NSRange(location: 7, length: 0))
        #expect(c.hiddenRanges() == [NSRange(location: 0, length: 2)])
        let (p, _) = makeEditor("Plain\nbody")
        #expect(p.textView.selectedRange().location == 0)
    }
}


@MainActor @Suite struct TitleScaleTests {
    @Test func titleSizeFollowsThemeLive() {
        let (c, _) = makeEditor("Title\nbody")
        let body = c.font(at: 7).pointSize
        #expect(c.font(at: 0).pointSize == (body * EditorTheme.defaultTitleScale).rounded())
        var t = c.theme; t.titleScale = 1.3; c.theme = t
        #expect(c.font(at: 0).pointSize == (body * 1.3).rounded())
        #expect(c.font(at: 7).pointSize == body)
    }
}

@MainActor @Suite struct IndentWidthTests {
    @Test func indentLevelIsTwoRealSpaces() {
        let (c, _) = makeEditor("T\n- a\n  - b\n    - c")
        let space = (" " as NSString).size(withAttributes: [.font: c.theme.font]).width
        // Leading spaces are not stretched.
        let kern = (c.storage.attribute(.kern, at: 6, effectiveRange: nil) as? CGFloat) ?? 0
        #expect(abs(kern) < 0.001)
        // Wrapped lines hang under the item text: indent + marker.
        let marker = c.para(at: 2).headIndent
        #expect(abs(c.para(at: 8).headIndent - (2 * space + marker)) < 0.5)
        #expect(abs(c.para(at: 14).headIndent - (4 * space + marker)) < 0.5)
    }
}

@MainActor @Suite struct SystemDesignFontTests {
    @Test(arguments: ["serif", "mono"])
    func titleHeadingsBoldItalicStayInFamily(_ design: String) {
        let font = design == "serif"
            ? NSFont(descriptor: NSFont.systemFont(ofSize: 16).fontDescriptor.withDesign(.serif)!, size: 16)!
            : NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)
        let (c, _) = makeEditor("Title\n# Head\nplain **bold** *it*")
        c.theme = EditorTheme(font: font)
        let family = font.familyName
        let title = c.font(at: 0), h1 = c.font(at: 8), body = c.font(at: 13)
        let bold = c.font(at: 21), italic = c.font(at: 29)
        for f in [title, h1, body, bold, italic] { #expect(f.familyName == family) }
        #expect(title.pointSize > h1.pointSize)
        #expect(NSFontManager.shared.traits(of: bold).contains(.boldFontMask))
        #expect(NSFontManager.shared.traits(of: title).contains(.boldFontMask))
        let italicOK = NSFontManager.shared.traits(of: italic).contains(.italicFontMask)
            || c.storage.attribute(.obliqueness, at: 29, effectiveRange: nil) != nil
        #expect(italicOK)
    }
}

@MainActor @Suite struct MarkerWidthTests {
    @Test func checkboxMatchesTextSize() {
        let f = NSFont.systemFont(ofSize: 16)
        let r = NibbleLayoutManager.checkboxRect(markerRect: NSRect(x: 0, y: 0, width: 21, height: 20), font: f, baseline: 16)
        #expect(r.height == (f.capHeight * 1.12).rounded())
        #expect(r.height < f.pointSize)                       // smaller than the old ~1 em box
        #expect(abs(r.midY - (16 - f.capHeight / 2)) <= 0.5)  // centered on the capitals
    }

    @Test func bulletsAreTighterThanCheckboxes() {
        let (c, _) = makeEditor("T\n- bullet\n- [ ] task\n1. one")
        c.theme = EditorTheme(font: .systemFont(ofSize: 16))
        #expect(c.para(at: 2).headIndent == 16)    // 1.0 × font
        #expect(c.para(at: 11).headIndent == 21)   // 1.3 × font, rounded (cap-height box)
        #expect(c.para(at: 22).headIndent >= 23)   // numbers: 1.45 × font
    }
}
