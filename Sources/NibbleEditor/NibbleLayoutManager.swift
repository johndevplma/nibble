import AppKit
import NibbleCore

/// TextKit 1 layout manager. Hidden inline delimiters and folded lines become null glyphs;
/// fully folded lines get zero-height fragments. Bullets, checkboxes and disclosure
/// triangles are drawn over the (transparent) marker characters.
final class NibbleLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    /// Colors for drawn decorations. Dynamic colors resolve against the drawing appearance.
    var colors: EditorColors = .system
    /// Check animations in flight: marker start character index → start time (CACurrentMediaTime).
    var checkAnimations: [Int: CFTimeInterval] = [:]
    static let checkAnimationDuration: CFTimeInterval = 0.18
    /// Tests can force Increase Contrast; nil = follow the system setting.
    var increaseContrastOverride: Bool?
    var increaseContrast: Bool { increaseContrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    /// Blocks (keyed by their start offset) whose copy button is showing (hover or caret inside).
    var copyButtonBlocks: Set<Int> = []
    /// Block whose copy button shows the "copied" check right now. Setting it starts the
    /// checkmark pop (driven here, so the controller needs no animation hook).
    var copiedBlock: Int? {
        didSet {
            guard copiedBlock != oldValue else { return }
            copiedAt = (copiedBlock == nil || reduceMotion) ? nil : CACurrentMediaTime()
            if copiedAt != nil { startCopiedPop() }
        }
    }
    /// Start of the checkmark pop (CACurrentMediaTime), nil when none runs.
    var copiedAt: CFTimeInterval?
    static let copiedPopDuration: CFTimeInterval = 0.15
    private var copiedPopTimer: Timer?
    /// Tests can force Reduce Motion; nil = follow the system setting.
    var reduceMotionOverride: Bool?
    var reduceMotion: Bool { reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Pane editors: line 0 (the lead-in line) lays out with zero height and draws nothing, so
    /// the pane's first real line is line 1. Set by the controller (`hidesFirstLine`).
    var hidesFirstLine = false

    /// End of the lead-in line including its line break (0 when the lead-in is off). Edits to the
    /// lead-in are refused, so deriving it from the text each time is cheap and always current.
    var leadInEnd: Int {
        guard hidesFirstLine, let s = textStorage else { return 0 }
        let ns = s.string as NSString
        var i = 0
        while i < ns.length { if ns.character(at: i) == 0x0A { return i + 1 }; i += 1 }
        return ns.length
    }

    override init() {
        super.init()
        delegate = self
        allowsNonContiguousLayout = true
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Glyph hiding

    /// Hidden markers (`.nibbleHidden`: inline delimiters, heading / quote markers, rules) become
    /// zero-advance control glyphs, not null glyphs: TextKit 1 attaches null glyphs that follow a
    /// line break to the *previous* line fragment, so a hidden `### ` at a paragraph start moved the
    /// paragraph start out of the heading's fragment and its paragraphSpacingBefore was dropped
    /// (the gap then changed when the marker was revealed and laid out again). Control glyphs are
    /// typeset as real glyphs (correct line breaks and paragraph spacing) but neither drawn nor
    /// advanced. Collapsed text (`.nibbleFolded`, `.nibbleTruncated`) is hidden the same way, plus
    /// zero-height fragments: as null glyphs its line breaks stopped ending lines when TextKit laid
    /// out lazily from inside it (non-contiguous layout), so the first visible character after a
    /// hidden range joined the hidden line's fragment and vanished.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: NSFont, forGlyphRange glyphRange: NSRange) -> Int {
        guard let storage = textStorage, glyphRange.length > 0 else { return 0 }
        var newProps: [NSLayoutManager.GlyphProperty]? = nil
        var runEnd = -1
        var runHidden = false, runFolded = false
        for i in 0..<glyphRange.length {
            let ci = charIndexes[i]
            if ci >= runEnd {
                var r1 = NSRange(), r2 = NSRange(), r3 = NSRange()
                runHidden = storage.attribute(.nibbleHidden, at: ci, effectiveRange: &r1) != nil
                let folded = storage.attribute(.nibbleFolded, at: ci, effectiveRange: &r2) != nil
                let truncated = storage.attribute(.nibbleTruncated, at: ci, effectiveRange: &r3) != nil
                runFolded = folded || truncated
                runEnd = min(NSMaxRange(r1), NSMaxRange(r2), NSMaxRange(r3))
            }
            if runFolded || runHidden {
                if newProps == nil { newProps = Array(UnsafeBufferPointer(start: props, count: glyphRange.length)) }
                newProps![i] = .controlCharacter
            }
        }
        guard let p = newProps else { return 0 }
        p.withUnsafeBufferPointer { setGlyphs(glyphs, properties: $0.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange) }
        return glyphRange.length
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let s = textStorage, charIndex < s.length else { return action }
        let collapsed = isCollapsedText(at: charIndex)
        guard collapsed || s.attribute(.nibbleHidden, at: charIndex, effectiveRange: nil) != nil else { return action }
        let c = (s.string as NSString).character(at: charIndex)
        guard c != 0x0A, c != 0x0D else { return action }        // line breaks keep breaking lines
        if c == 0x09, !collapsed { return action }                // a hidden marker's tab keeps its advance
        return .zeroAdvancement
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        guard let s = textStorage else { return false }
        let cr = characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard cr.length > 0 else { return false }
        if hidesFirstLine, NSMaxRange(cr) <= leadInEnd {
            // Lead-in line: no height at all (paragraph spacing included).
            lineFragmentRect.pointee.size.height = 0
            lineFragmentUsedRect.pointee.size.height = 0
            baselineOffset.pointee = 0
            return true
        }
        guard NSMaxRange(collapsedRun(at: cr.location, in: cr)) >= NSMaxRange(cr) else {
            return addFooterRoomBeforeFinalCollapsedText(cr, lineFragmentRect)
        }
        lineFragmentRect.pointee.size.height = 0
        lineFragmentUsedRect.pointee.size.height = 0
        baselineOffset.pointee = 0
        return true
    }

    /// The last fragment of a document that doesn't end with a line break gets no paragraph
    /// spacing from TextKit 1. When that fragment holds a long block's footer line — the closing
    /// fence of an expanded block ending the note ("Show less"), or a truncated block's last
    /// visible line whose hidden tail runs to the end (its null glyphs are attached to this
    /// fragment) — the footer's room (the line's paragraph spacing) is added back.
    func addFooterRoomBeforeFinalCollapsedText(_ cr: NSRange, _ rect: UnsafeMutablePointer<NSRect>) -> Bool {
        guard let s = textStorage, NSMaxRange(cr) == s.length, s.length > 0,
              (s.string as NSString).character(at: s.length - 1) != 0x0A else { return false }
        var footer = NSRange()
        guard s.attribute(.nibbleTruncFooter, at: cr.location, effectiveRange: &footer) != nil else { return false }
        if NSMaxRange(footer) < NSMaxRange(cr) {
            guard isCollapsedText(at: NSMaxRange(footer)),
                  NSMaxRange(collapsedRun(at: NSMaxRange(footer), in: cr)) >= NSMaxRange(cr) else { return false }
        }
        let spacing = (s.attribute(.paragraphStyle, at: cr.location, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        rect.pointee.size.height += spacing
        return true
    }

    /// Inside a collapsed heading / list section. A fold always hides whole blocks (a code block or
    /// quote lies entirely inside a section), so a block whose start is folded draws no panel, bar,
    /// footer, fade or copy chip.
    func isFolded(_ i: Int) -> Bool {
        guard let s = textStorage, i >= 0, i < s.length else { return false }
        return s.attribute(.nibbleFolded, at: i, effectiveRange: nil) != nil
    }

    /// Folded (`.nibbleFolded`) or truncated (`.nibbleTruncated`) text: null glyphs, zero-height lines, no decorations.
    func isCollapsedText(at i: Int) -> Bool {
        guard let s = textStorage, i >= 0, i < s.length else { return false }
        return s.attribute(.nibbleFolded, at: i, effectiveRange: nil) != nil || s.attribute(.nibbleTruncated, at: i, effectiveRange: nil) != nil
    }

    /// Longest run of collapsed text starting at `i`, limited to `limit` (empty if `i` isn't collapsed).
    func collapsedRun(at i: Int, in limit: NSRange) -> NSRange {
        guard let s = textStorage else { return NSRange(location: i, length: 0) }
        var end = i
        while end < NSMaxRange(limit) {
            var r = NSRange()
            if s.attribute(.nibbleFolded, at: end, longestEffectiveRange: &r, in: limit) == nil,
               s.attribute(.nibbleTruncated, at: end, longestEffectiveRange: &r, in: limit) == nil { break }
            end = NSMaxRange(r)
        }
        return NSRange(location: i, length: end - i)
    }

    // MARK: Block backgrounds (code panels, quote bars)

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        if let storage = textStorage, storage.length > 0 {
            let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            let all = NSRange(location: 0, length: storage.length)
            var drawn = Set<Int>()
            for key in [NSAttributedString.Key.nibbleCode, .nibbleQuote] {
                storage.enumerateAttribute(key, in: chars) { v, r, _ in
                    guard v != nil else { return }
                    var full = r
                    _ = storage.attribute(key, at: r.location, longestEffectiveRange: &full, in: all)
                    guard drawn.insert(full.location).inserted, !isFolded(full.location) else { return }
                    if key == .nibbleCode {
                        let panel = codePanelRect(full, origin: origin)
                        colors.codePanel.setFill()
                        NSBezierPath(roundedRect: panel, xRadius: 6, yRadius: 6).fill()
                    } else {
                        let bar = quoteBarRect(full, origin: origin)
                        (increaseContrast ? colors.secondaryInk : colors.quoteBar).setFill()
                        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
                    }
                }
            }
        }
        if let storage = textStorage, storage.length > 0 {
            let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            storage.enumerateAttribute(.nibbleRule, in: chars) { v, r, _ in
                guard v != nil, !self.isCollapsedText(at: r.location) else { return }
                ruleInk().setFill()
                ruleRect(forLineAt: r.location, origin: origin).fill()
            }
        }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    func ruleInk() -> NSColor { increaseContrast ? colors.secondaryInk : colors.ruleInk }

    /// The hairline of the rule line starting at `lineStart` (view coordinates): one device pixel
    /// across the text column, centered on the line (without its paragraph spacing).
    func ruleRect(forLineAt lineStart: Int, origin: NSPoint) -> NSRect {
        guard let storage = textStorage else { return .zero }
        let line = (storage.string as NSString).lineRange(for: NSRange(location: lineStart, length: 0))
        // Hidden rule glyphs are zero-advance control glyphs, so the line keeps its own fragment.
        let g = glyphRange(forCharacterRange: line, actualCharacterRange: nil)
        guard g.length > 0 else { return .zero }
        let frag = lineFragmentRect(forGlyphAt: NSMaxRange(g) - 1, effectiveRange: nil)
        let spacing = (storage.attribute(.paragraphStyle, at: lineStart, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        let scale = textContainers.first?.textView?.window?.backingScaleFactor ?? 2
        let px = 1 / scale
        let midY = origin.y + frag.minY + (frag.height - spacing) / 2
        let y = (midY * scale).rounded(.down) / scale
        let col = columnRect(origin: origin)
        var minX = col.minX
        // Revealed (caret on the line): the characters show, so the hairline starts after them.
        let text = TextLines.lineRange(in: storage.string as NSString, at: lineStart).range
        if text.length > 0, storage.attribute(.nibbleHidden, at: lineStart, effectiveRange: nil) == nil, let c = textContainers.first {
            let tg = glyphRange(forCharacterRange: text, actualCharacterRange: nil)
            minX = min(col.maxX, origin.x + boundingRect(forGlyphRange: tg, in: c).maxX + 8)
        }
        return NSRect(x: minX, y: y, width: col.maxX - minX, height: px)
    }

    /// The text column in view coordinates (x range only meaningful).
    func columnRect(origin: NSPoint) -> (minX: CGFloat, maxX: CGFloat) {
        guard let c = textContainers.first else { return (origin.x, origin.x) }
        return (origin.x + c.lineFragmentPadding, origin.x + c.size.width - c.lineFragmentPadding)
    }

    /// Vertical extent (view coordinates) of the lines in `range`, without the paragraph spacing
    /// before the first line and after the last one.
    /// Last character of `range` that is not truncated (a truncated block's hidden tail is skipped).
    func lastVisibleCharacter(in range: NSRange) -> Int {
        guard let s = textStorage, range.length > 0 else { return range.location }
        var r = NSRange()
        let last = NSMaxRange(range) - 1
        guard s.attribute(.nibbleTruncated, at: last, longestEffectiveRange: &r, in: range) != nil else { return last }
        return max(range.location, r.location - 1)
    }

    /// Block extent in view coordinates. `includeFooter`: a long block's footer room (below its last
    /// visible line) counts as part of the block (code panels); otherwise it ends at the text (quote bars).
    func blockVerticalExtent(_ range: NSRange, origin: NSPoint, includeFooter: Bool = true) -> (minY: CGFloat, maxY: CGFloat) {
        guard let storage = textStorage, range.length > 0 else { return (origin.y, origin.y) }
        let g = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard g.length > 0 else { return (origin.y, origin.y) }
        let lastChar = lastVisibleCharacter(in: range)
        let truncated = lastChar != NSMaxRange(range) - 1
        let lastG = glyphRange(forCharacterRange: NSRange(location: lastChar, length: 1), actualCharacterRange: nil)
        let first = lineFragmentRect(forGlyphAt: firstVisibleGlyph(in: g), effectiveRange: nil)
        let last = lineFragmentRect(forGlyphAt: max(g.location, lastG.location), effectiveRange: nil)
        let before = (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacingBefore ?? 0
        var after = (storage.attribute(.paragraphStyle, at: lastChar, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        if includeFooter, storage.attribute(.nibbleTruncFooter, at: lastChar, effectiveRange: nil) != nil {
            after = max(0, after - EditorTheme.truncFooterHeight)
        }
        var maxY = last.maxY - after
        // An unclosed code block ending in a newline also covers the empty last line (it is
        // still code). A closed block or a quote doesn't: that line is outside it.
        if !truncated, NSMaxRange(range) == storage.length, storage.string.hasSuffix("\n"), extraLineFragmentRect.height > 0,
           isUnclosedCodeBlock(range) {
            maxY = max(maxY, extraLineFragmentRect.maxY)
        }
        return (origin.y + first.minY + before, origin.y + maxY)
    }

    /// Whether `range` is a fenced code block without a closing fence (it runs to the end).
    func isUnclosedCodeBlock(_ range: NSRange) -> Bool {
        guard let storage = textStorage, range.length > 0, storage.attribute(.nibbleCode, at: range.location, effectiveRange: nil) != nil else { return false }
        let ns = storage.string as NSString
        return CodeBlocks.find(in: ns).first { $0.range.location == range.location }.map { $0.close == nil } ?? false
    }

    func codePanelRect(_ range: NSRange, origin: NSPoint) -> NSRect {
        let col = columnRect(origin: origin)
        let v = blockVerticalExtent(range, origin: origin)
        let o = EditorTheme.codePanelOutset
        let bottom = v.maxY + EditorTheme.codePanelBottomPadding
        return NSRect(x: col.minX - o, y: v.minY, width: col.maxX - col.minX + 2 * o, height: bottom - v.minY)
    }

    func quoteBarRect(_ range: NSRange, origin: NSPoint) -> NSRect {
        let col = columnRect(origin: origin)
        let v = blockVerticalExtent(range, origin: origin, includeFooter: false)
        return NSRect(x: col.minX + 1, y: v.minY + 2, width: 3, height: max(0, v.maxY - v.minY - 4))
    }

    /// First non-null glyph of a range. A hidden marker at a line start (null glyphs) reports the
    /// previous line's fragment, so line geometry is taken from the first visible glyph instead
    /// (the line's terminator at worst).
    func firstVisibleGlyph(in g: NSRange) -> Int {
        var i = g.location
        let end = min(NSMaxRange(g), numberOfGlyphs)
        while i < end - 1, propertyForGlyph(at: i) == .null { i += 1 }
        return i
    }

    static let copyButtonSide: CGFloat = 22

    /// Copy button hit/draw rect (view coordinates) for the block starting at `range.location`:
    /// top-right inside the code panel, or top-right of the text column on a quote's first line.
    func copyButtonRect(_ range: NSRange, code: Bool, origin: NSPoint) -> NSRect {
        let side = Self.copyButtonSide
        if code {
            let panel = codePanelRect(range, origin: origin)
            return NSRect(x: panel.maxX - side - 4, y: panel.minY + 3, width: side, height: side)
        }
        let col = columnRect(origin: origin)
        let g = firstVisibleGlyph(in: glyphRange(forCharacterRange: range, actualCharacterRange: nil))
        let font = (textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 14)
        let midY = origin.y + baselineY(forGlyphAt: g) - font.xHeight / 2
        return NSRect(x: col.maxX - side, y: (midY - side / 2).rounded(), width: side, height: side)
    }

    /// What the copy chip shows: symbol, weight and ink for the normal / copied state.
    struct CopyChipStyle: Equatable {
        var symbol: String
        var weight: NSFont.Weight
        var ink: NSColor
        var fill: NSColor
        var border: NSColor
    }

    func copyChipStyle(copied: Bool) -> CopyChipStyle {
        CopyChipStyle(symbol: copied ? "checkmark" : "doc.on.doc",
                      weight: copied ? .semibold : .medium,
                      ink: copied ? colors.accent : colors.ink,
                      fill: colors.paper,
                      border: increaseContrast ? colors.secondaryInk : colors.ruleInk)
    }

    /// Opaque rounded chip with a 1 device-pixel hairline, icon centered. `scale` pops the icon.
    func drawCopyButton(in rect: NSRect, copied: Bool, iconScale: CGFloat = 1) {
        let style = copyChipStyle(copied: copied)
        let px = 1 / (textContainers.first?.textView?.window?.backingScaleFactor ?? 2)
        let chip = NSBezierPath(roundedRect: rect.insetBy(dx: px / 2, dy: px / 2), xRadius: 6, yRadius: 6)
        style.fill.setFill(); chip.fill()
        style.border.setStroke(); chip.lineWidth = px; chip.stroke()
        let config = NSImage.SymbolConfiguration(pointSize: 11 * iconScale, weight: style.weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [style.ink]))
        guard let img = NSImage(systemSymbolName: style.symbol, accessibilityDescription: copied ? "Copied" : "Copy")?.withSymbolConfiguration(config) else { return }
        let s = img.size
        let r = NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height)
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Icon scale for the copied pop: ease-out 0.8 → 1 over `copiedPopDuration`; 1 when idle.
    func copiedIconScale(now: CFTimeInterval = CACurrentMediaTime()) -> CGFloat {
        guard let start = copiedAt else { return 1 }
        let t = CGFloat(min(1, max(0, (now - start) / Self.copiedPopDuration)))
        let eased = 1 - (1 - t) * (1 - t) * (1 - t)
        return 0.8 + 0.2 * eased
    }

    private func startCopiedPop() {
        copiedPopTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let start = self.copiedAt else { timer.invalidate(); return }
                if CACurrentMediaTime() - start >= Self.copiedPopDuration { self.copiedAt = nil; timer.invalidate() }
                self.invalidateCopiedChip()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        copiedPopTimer = t
    }

    private func invalidateCopiedChip() {
        guard let loc = copiedBlock, let storage = textStorage, loc < storage.length,
              let view = textContainers.first?.textView else { return }
        for (key, code) in [(NSAttributedString.Key.nibbleCode, true), (.nibbleQuote, false)] {
            var full = NSRange()
            guard storage.attribute(key, at: loc, longestEffectiveRange: &full, in: NSRange(location: 0, length: storage.length)) != nil,
                  full.location == loc else { continue }
            view.setNeedsDisplay(copyButtonRect(full, code: code, origin: view.textContainerOrigin).insetBy(dx: -2, dy: -2))
            return
        }
    }

    // MARK: Truncation footer ("Show N more lines" / "Show less")

    /// Block start offset whose footer the pointer is over (the controller sets it and redraws the footer rect).
    var hoveredFooter: Int?

    static func truncationFooterLabel(hidden: Int) -> String {
        hidden <= 0 ? "Show less" : "Show \(hidden) more \(hidden == 1 ? "line" : "lines")"
    }

    static let footerFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let footerHeight: CGFloat = 20
    static let footerPadX: CGFloat = 7

    /// Footer hit/draw rect (view coordinates) for the long block whose last visible line starts at
    /// `lineStart`: in the extra spacing below that line, at the text column's start. `.zero` if none.
    func truncationFooterRect(forLineAt lineStart: Int, origin: NSPoint) -> NSRect {
        guard let storage = textStorage, lineStart < storage.length, !isFolded(lineStart),
              let n = storage.attribute(.nibbleTruncFooter, at: lineStart, effectiveRange: nil) as? NSNumber else { return .zero }
        var line = NSRange()
        _ = storage.attribute(.nibbleTruncFooter, at: lineStart, longestEffectiveRange: &line, in: NSRange(location: 0, length: storage.length))
        let g = glyphRange(forCharacterRange: line, actualCharacterRange: nil)
        guard g.length > 0 else { return .zero }
        let frag = lineFragmentRect(forGlyphAt: NSMaxRange(g) - 1, effectiveRange: nil)
        let spacing = (storage.attribute(.paragraphStyle, at: NSMaxRange(line) - 1, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        let textBottom = origin.y + frag.maxY - spacing
        let label = Self.truncationFooterLabel(hidden: n.intValue) as NSString
        let w = label.size(withAttributes: [.font: Self.footerFont]).width.rounded(.up) + 12 + 2 * Self.footerPadX
        let col = columnRect(origin: origin)
        // Pull left by the pad so the label's text lines up with the column.
        return NSRect(x: col.minX - Self.footerPadX, y: textBottom + (EditorTheme.truncFooterHeight - Self.footerHeight) / 2,
                      width: w, height: Self.footerHeight)
    }

    /// Fade over the truncated block's last visible line, then the footer label. Drawn after glyphs.
    func drawTruncationFooters(forCharacterRange chars: NSRange, origin: NSPoint) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let search = widenedByOneLine(chars)
        storage.enumerateAttribute(.nibbleTruncFooter, in: search) { v, r, _ in
            guard let n = v as? NSNumber else { return }
            var line = r
            _ = storage.attribute(.nibbleTruncFooter, at: r.location, longestEffectiveRange: &line, in: NSRange(location: 0, length: storage.length))
            guard line.location == r.location || r.location == search.location else { return }
            let rect = truncationFooterRect(forLineAt: line.location, origin: origin)
            guard rect.width > 0 else { return }
            var blockStart = line.location
            var code = false
            for key in [NSAttributedString.Key.nibbleCode, .nibbleQuote] {
                var full = NSRange()
                if storage.attribute(key, at: line.location, longestEffectiveRange: &full, in: NSRange(location: 0, length: storage.length)) != nil {
                    blockStart = full.location; code = key == .nibbleCode; break
                }
            }
            if n.intValue > 0 { drawFade(overLine: line, code: code, origin: origin, footerTop: rect.minY) }
            drawFooter(in: rect, hidden: n.intValue, hovered: hoveredFooter == blockStart)
        }
    }

    private func drawFade(overLine line: NSRange, code: Bool, origin: NSPoint, footerTop: CGFloat) {
        let g = glyphRange(forCharacterRange: line, actualCharacterRange: nil)
        guard g.length > 0 else { return }
        // Wrapped lines: fade only the last visual fragment.
        let frag = lineFragmentRect(forGlyphAt: NSMaxRange(g) - 1, effectiveRange: nil)
        let used = lineFragmentUsedRect(forGlyphAt: NSMaxRange(g) - 1, effectiveRange: nil)
        let top = origin.y + used.minY + used.height * 0.4
        let col = columnRect(origin: origin)
        let o = code ? EditorTheme.codePanelOutset : 0
        let fade = NSRect(x: col.minX - o + (code ? 0 : 6), y: top, width: col.maxX - col.minX + 2 * o - (code ? 0 : 6),
                          height: max(0, origin.y + used.maxY - top))
        _ = frag
        // Paper, then (on code) the panel wash over it: both ramp clear → opaque, ending at panel-over-paper.
        var colorsToFade = [colors.paper]
        if code { colorsToFade.append(colors.codePanel) }
        for c in colorsToFade {
            NSGradient(colors: [c.withAlphaComponent(0), c], atLocations: [0, 1], colorSpace: .sRGB)?.draw(in: fade, angle: 90)
        }
    }

    func footerInk(hovered: Bool) -> NSColor { (hovered || increaseContrast) ? colors.ink : colors.secondaryInk }

    func drawFooter(in rect: NSRect, hidden: Int, hovered: Bool) {
        if hovered {
            // Same family as the copy chip: paper fill, hairline, radius 6.
            let px = 1 / (textContainers.first?.textView?.window?.backingScaleFactor ?? 2)
            let chip = NSBezierPath(roundedRect: rect.insetBy(dx: px / 2, dy: px / 2), xRadius: 6, yRadius: 6)
            colors.paper.setFill(); chip.fill()
            (increaseContrast ? colors.secondaryInk : colors.ruleInk).setStroke(); chip.lineWidth = px; chip.stroke()
        }
        let ink = footerInk(hovered: hovered)
        let label = Self.truncationFooterLabel(hidden: hidden) as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.footerFont, .foregroundColor: ink]
        let size = label.size(withAttributes: attrs)
        let x = rect.minX + Self.footerPadX
        label.draw(at: NSPoint(x: x, y: rect.midY - size.height / 2), withAttributes: attrs)
        let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold).applying(NSImage.SymbolConfiguration(paletteColors: [ink]))
        if let img = NSImage(systemSymbolName: hidden > 0 ? "chevron.down" : "chevron.up", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let s = img.size
            img.draw(in: NSRect(x: x + size.width.rounded(.up) + 4, y: rect.midY - s.height / 2, width: s.width, height: s.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    /// `chars` widened to whole lines plus one line on each side.
    func widenedByOneLine(_ chars: NSRange) -> NSRange {
        guard let storage = textStorage, storage.length > 0 else { return chars }
        let ns = storage.string as NSString
        let lo = chars.location > 0 ? ns.lineRange(for: NSRange(location: min(chars.location, storage.length) - 1, length: 0)).location : 0
        let hiStart = min(NSMaxRange(chars), storage.length - 1)
        let hi = NSMaxRange(ns.lineRange(for: NSRange(location: hiStart, length: 0)))
        return NSRange(location: lo, length: max(0, hi - lo))
    }

    /// Draws showing copy chips above the glyphs. Blocks are found from a char range widened by one
    /// line each way: a chip can overhang its block's first line, and NSTextView only asks for the
    /// glyphs whose line fragments meet the dirty rect, so the neighbor line's redraw must repaint it.
    func drawCopyChips(forCharacterRange chars: NSRange, origin: NSPoint) {
        guard let storage = textStorage, storage.length > 0, !copyButtonBlocks.isEmpty else { return }
        let ns = storage.string as NSString
        let lo = chars.location > 0 ? ns.lineRange(for: NSRange(location: chars.location - 1, length: 0)).location : 0
        let hiStart = min(NSMaxRange(chars), storage.length - 1)
        let hi = NSMaxRange(ns.lineRange(for: NSRange(location: hiStart, length: 0)))
        let search = NSRange(location: lo, length: max(0, hi - lo))
        let all = NSRange(location: 0, length: storage.length)
        var drawn = Set<Int>()
        for key in [NSAttributedString.Key.nibbleCode, .nibbleQuote] {
            storage.enumerateAttribute(key, in: search) { v, r, _ in
                guard v != nil else { return }
                var full = r
                _ = storage.attribute(key, at: r.location, longestEffectiveRange: &full, in: all)
                guard copyButtonBlocks.contains(full.location), drawn.insert(full.location).inserted, !isFolded(full.location) else { return }
                let copied = copiedBlock == full.location
                drawCopyButton(in: copyButtonRect(full, code: key == .nibbleCode, origin: origin), copied: copied,
                               iconScale: copied ? copiedIconScale() : 1)
            }
        }
    }

    // MARK: Decorations

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        var glyphsToShow = glyphsToShow
        if hidesFirstLine {
            // Nothing is drawn for the lead-in line, whatever it holds.
            let leadGlyphs = NSMaxRange(glyphRange(forCharacterRange: NSRange(location: 0, length: leadInEnd), actualCharacterRange: nil))
            if glyphsToShow.location < leadGlyphs {
                let end = NSMaxRange(glyphsToShow)
                glyphsToShow = NSRange(location: leadGlyphs, length: max(0, end - leadGlyphs))
            }
            if glyphsToShow.length == 0 { return }
        }
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let ns = storage.string as NSString
        storage.enumerateAttribute(.nibbleMarker, in: charRange) { value, clipped, _ in
            guard let raw = value as? Int, let deco = MarkerDecoration(rawValue: raw) else { return }
            if self.isCollapsedText(at: clipped.location) { return }
            // Whole marker run (the drawn range may start mid-marker).
            var range = clipped
            _ = storage.attribute(.nibbleMarker, at: clipped.location, longestEffectiveRange: &range, in: ns.paragraphRange(for: clipped))
            let g = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = boundingRect(forGlyphRange: g, in: container)
            rect.origin.x += origin.x; rect.origin.y += origin.y
            let font = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 14)
            let baseline = origin.y + baselineY(forGlyphAt: g.location)
            draw(deco, in: rect, font: font, baseline: baseline, progress: checkProgress(at: range.location))
        }
        storage.enumerateAttribute(.nibbleFoldable, in: charRange) { value, range, _ in
            guard let n = value as? NSNumber else { return }
            if self.isCollapsedText(at: range.location) { return }
            let rect = foldControlRect(atCharacter: range.location, origin: origin)
            let empty = storage.attribute(.nibbleFoldEmpty, at: range.location, effectiveRange: nil) != nil
            drawDisclosure(collapsed: n.boolValue, empty: empty, in: rect)
        }
        drawTruncationFooters(forCharacterRange: charRange, origin: origin)
        drawCopyChips(forCharacterRange: charRange, origin: origin)
    }

    /// 0...1 while a check animation runs for the marker at `location`, else 1.
    func checkProgress(at location: Int) -> CGFloat {
        guard let start = checkAnimations[location] else { return 1 }
        return CGFloat(min(1, max(0, (CACurrentMediaTime() - start) / Self.checkAnimationDuration)))
    }

    /// Baseline of the glyph's line in container coordinates.
    func baselineY(forGlyphAt g: Int) -> CGFloat {
        lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY + location(forGlyphAt: g).y
    }

    /// Rect (in view coordinates, given the container origin) of the disclosure control for the marker at `charIndex`.
    func foldControlRect(atCharacter charIndex: Int, origin: NSPoint) -> NSRect {
        let g = glyphIndexForCharacter(at: charIndex)
        let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let x = location(forGlyphAt: g).x + line.minX
        let size: CGFloat = 12
        let font = (textStorage?.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 14)
        let midY = baselineY(forGlyphAt: g) - font.xHeight / 2
        return NSRect(x: origin.x + x - size - 4, y: origin.y + midY - size / 2, width: size, height: size)
    }

    /// Box rect of a checkbox drawn for a marker whose glyphs start at `rect.minX`: a touch taller
    /// than the line's capitals and centered on them, so the box reads at the text's size.
    static func checkboxRect(markerRect rect: NSRect, font: NSFont, baseline: CGFloat) -> NSRect {
        let side = (font.capHeight * 1.12).rounded()
        let midY = baseline - font.capHeight / 2
        return NSRect(x: rect.minX + 1, y: (midY - side / 2).rounded(), width: side, height: side)
    }

    func draw(_ deco: MarkerDecoration, in rect: NSRect, font: NSFont, baseline: CGFloat, progress: CGFloat = 1) {
        switch deco {
        case .bullet:
            let d = max(3.5, (font.pointSize * 0.3).rounded(.toNearestOrEven))
            let midY = baseline - font.xHeight / 2
            let r = NSRect(x: rect.minX + font.pointSize * 0.3, y: midY - d / 2, width: d, height: d)
            (increaseContrast ? colors.ink : colors.bulletInk).setFill()
            NSBezierPath(ovalIn: r).fill()
        case .unchecked:
            let r = Self.checkboxRect(markerRect: rect, font: font, baseline: baseline)
            let lw: CGFloat = increaseContrast ? 1.5 : 1
            let box = r.insetBy(dx: lw / 2, dy: lw / 2)
            let path = NSBezierPath(roundedRect: box, xRadius: r.width * 0.26, yRadius: r.width * 0.26)
            path.lineWidth = lw
            (increaseContrast ? colors.ink : colors.secondaryInk).setStroke(); path.stroke()
        case .checked:
            let full = Self.checkboxRect(markerRect: rect, font: font, baseline: baseline)
            // Animation: the fill grows in (ease-out) and the check draws itself in after it.
            let fillT = Self.easeOut(min(1, progress / 0.6))
            let scale = 0.72 + 0.28 * fillT
            let r = NSRect(x: full.midX - full.width * scale / 2, y: full.midY - full.height * scale / 2,
                           width: full.width * scale, height: full.height * scale)
            let path = NSBezierPath(roundedRect: r, xRadius: r.width * 0.26, yRadius: r.width * 0.26)
            (fillT >= 1 ? colors.accent : EditorColors.alpha(colors.accent, 0.35 + 0.65 * fillT)).setFill(); path.fill()
            if increaseContrast {
                path.lineWidth = 1; EditorColors.alpha(colors.ink, 0.5).setStroke(); path.stroke()
            }
            let checkT = Self.easeOut(max(0, (progress - 0.3) / 0.7))
            guard checkT > 0 else { return }
            let side = full.width
            // Flipped coordinates: y grows downward.
            let pts = [NSPoint(x: full.minX + side * 0.26, y: full.minY + side * 0.52),
                       NSPoint(x: full.minX + side * 0.43, y: full.minY + side * 0.69),
                       NSPoint(x: full.minX + side * 0.75, y: full.minY + side * 0.33)]
            let check = Self.partialPolyline(pts, fraction: checkT)
            check.lineWidth = max(1.5, side * 0.14)
            check.lineCapStyle = .round; check.lineJoinStyle = .round
            colors.onAccent.setStroke(); check.stroke()
        }
    }

    static func easeOut(_ t: CGFloat) -> CGFloat { 1 - pow(1 - t, 3) }

    /// The first `fraction` (by length) of a polyline.
    static func partialPolyline(_ pts: [NSPoint], fraction: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: pts[0])
        let segs = zip(pts, pts.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var left = segs.reduce(0, +) * fraction
        for (i, len) in segs.enumerated() {
            let a = pts[i], b = pts[i + 1]
            if left >= len { p.line(to: b); left -= len; continue }
            let t = len > 0 ? left / len : 0
            p.line(to: NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            break
        }
        return p
    }

    /// Refined chevron: › when collapsed, ⌄ when expanded. `empty` (a heading with nothing under
    /// it): same shape in a quieter ink, still clearly visible under Increase Contrast.
    func drawDisclosure(collapsed: Bool, empty: Bool = false, in rect: NSRect) {
        let p = NSBezierPath()
        let c = NSPoint(x: rect.midX, y: rect.midY)
        let s = rect.width * 0.22
        if collapsed {
            p.move(to: NSPoint(x: c.x - s * 0.5, y: c.y - s)); p.line(to: NSPoint(x: c.x + s * 0.5, y: c.y)); p.line(to: NSPoint(x: c.x - s * 0.5, y: c.y + s))
        } else {
            p.move(to: NSPoint(x: c.x - s, y: c.y - s * 0.5)); p.line(to: NSPoint(x: c.x, y: c.y + s * 0.5)); p.line(to: NSPoint(x: c.x + s, y: c.y - s * 0.5))
        }
        p.lineWidth = increaseContrast ? 2 : 1.5
        p.lineCapStyle = .round; p.lineJoinStyle = .round
        disclosureInk(empty: empty).setStroke(); p.stroke()
    }

    func disclosureInk(empty: Bool) -> NSColor {
        if increaseContrast { return empty ? colors.tertiaryInk : colors.secondaryInk }
        return empty ? colors.emptyChevronInk : colors.tertiaryInk
    }
}
