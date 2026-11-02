import AppKit
import JotCore

/// TextKit 1 layout manager. Hidden inline delimiters and folded lines become null glyphs;
/// fully folded lines get zero-height fragments. Bullets, checkboxes and disclosure
/// triangles are drawn over the (transparent) marker characters.
final class JotLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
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
    /// Block whose copy button shows the "copied" check right now.
    var copiedBlock: Int?

    override init() {
        super.init()
        delegate = self
        allowsNonContiguousLayout = true
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Glyph hiding

    /// Hidden markers (`.jotHidden`: inline delimiters, heading / quote markers, rules) become
    /// zero-advance control glyphs, not null glyphs: TextKit 1 attaches null glyphs that follow a
    /// line break to the *previous* line fragment, so a hidden `### ` at a paragraph start moved the
    /// paragraph start out of the heading's fragment and its paragraphSpacingBefore was dropped
    /// (the gap then changed when the marker was revealed and laid out again). Control glyphs are
    /// typeset as real glyphs (correct line breaks and paragraph spacing) but neither drawn nor
    /// advanced. Folded text (`.jotFolded`) stays null glyphs + zero-height fragments.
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
                var r1 = NSRange(), r2 = NSRange()
                runHidden = storage.attribute(.jotHidden, at: ci, effectiveRange: &r1) != nil
                runFolded = storage.attribute(.jotFolded, at: ci, effectiveRange: &r2) != nil
                runEnd = min(NSMaxRange(r1), NSMaxRange(r2))
            }
            if runFolded || runHidden {
                if newProps == nil { newProps = Array(UnsafeBufferPointer(start: props, count: glyphRange.length)) }
                newProps![i] = runFolded ? .null : .controlCharacter
            }
        }
        guard let p = newProps else { return 0 }
        p.withUnsafeBufferPointer { setGlyphs(glyphs, properties: $0.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange) }
        return glyphRange.length
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let s = textStorage, charIndex < s.length, s.attribute(.jotHidden, at: charIndex, effectiveRange: nil) != nil,
              s.attribute(.jotFolded, at: charIndex, effectiveRange: nil) == nil else { return action }
        let c = (s.string as NSString).character(at: charIndex)
        guard c != 0x0A, c != 0x0D, c != 0x09 else { return action }  // real control characters keep their action
        return .zeroAdvancement
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        guard let s = textStorage else { return false }
        let cr = characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard cr.length > 0 else { return false }
        var eff = NSRange()
        guard s.attribute(.jotFolded, at: cr.location, longestEffectiveRange: &eff, in: cr) != nil, NSMaxRange(eff) >= NSMaxRange(cr) else { return false }
        lineFragmentRect.pointee.size.height = 0
        lineFragmentUsedRect.pointee.size.height = 0
        baselineOffset.pointee = 0
        return true
    }

    // MARK: Block backgrounds (code panels, quote bars, copy buttons)

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        if let storage = textStorage, storage.length > 0 {
            let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            let all = NSRange(location: 0, length: storage.length)
            var drawn = Set<Int>()
            for key in [NSAttributedString.Key.jotCode, .jotQuote] {
                storage.enumerateAttribute(key, in: chars) { v, r, _ in
                    guard v != nil else { return }
                    var full = r
                    _ = storage.attribute(key, at: r.location, longestEffectiveRange: &full, in: all)
                    guard drawn.insert(full.location).inserted else { return }
                    if key == .jotCode {
                        let panel = codePanelRect(full, origin: origin)
                        colors.codePanel.setFill()
                        NSBezierPath(roundedRect: panel, xRadius: 6, yRadius: 6).fill()
                    } else {
                        let bar = quoteBarRect(full, origin: origin)
                        (increaseContrast ? colors.secondaryInk : colors.quoteBar).setFill()
                        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
                    }
                    if copyButtonBlocks.contains(full.location) {
                        drawCopyButton(in: copyButtonRect(full, code: key == .jotCode, origin: origin), copied: copiedBlock == full.location)
                    }
                }
            }
        }
        if let storage = textStorage, storage.length > 0 {
            let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            storage.enumerateAttribute(.jotRule, in: chars) { v, r, _ in
                guard v != nil, storage.attribute(.jotFolded, at: r.location, effectiveRange: nil) == nil else { return }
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
        if text.length > 0, storage.attribute(.jotHidden, at: lineStart, effectiveRange: nil) == nil, let c = textContainers.first {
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
    func blockVerticalExtent(_ range: NSRange, origin: NSPoint) -> (minY: CGFloat, maxY: CGFloat) {
        guard let storage = textStorage, range.length > 0 else { return (origin.y, origin.y) }
        let g = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard g.length > 0 else { return (origin.y, origin.y) }
        let first = lineFragmentRect(forGlyphAt: firstVisibleGlyph(in: g), effectiveRange: nil)
        let last = lineFragmentRect(forGlyphAt: NSMaxRange(g) - 1, effectiveRange: nil)
        let before = (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacingBefore ?? 0
        let after = (storage.attribute(.paragraphStyle, at: NSMaxRange(range) - 1, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        var maxY = last.maxY - after
        // An unclosed block ending in a newline also covers the empty last line.
        if NSMaxRange(range) == storage.length, storage.string.hasSuffix("\n"), extraLineFragmentRect.height > 0 {
            maxY = max(maxY, extraLineFragmentRect.maxY)
        }
        return (origin.y + first.minY + before, origin.y + maxY)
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
        let v = blockVerticalExtent(range, origin: origin)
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

    static let copyButtonSide: CGFloat = 18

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

    func drawCopyButton(in rect: NSRect, copied: Bool) {
        let name = copied ? "checkmark" : "doc.on.doc"
        let color = copied ? colors.accent : colors.secondaryInk
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: copied ? .semibold : .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: copied ? "Copied" : "Copy")?.withSymbolConfiguration(config) else { return }
        let s = img.size
        let r = NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height)
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Decorations

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let ns = storage.string as NSString
        storage.enumerateAttribute(.jotMarker, in: charRange) { value, clipped, _ in
            guard let raw = value as? Int, let deco = MarkerDecoration(rawValue: raw) else { return }
            if storage.attribute(.jotFolded, at: clipped.location, effectiveRange: nil) != nil { return }
            // Whole marker run (the drawn range may start mid-marker).
            var range = clipped
            _ = storage.attribute(.jotMarker, at: clipped.location, longestEffectiveRange: &range, in: ns.paragraphRange(for: clipped))
            let g = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = boundingRect(forGlyphRange: g, in: container)
            rect.origin.x += origin.x; rect.origin.y += origin.y
            let font = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 14)
            let baseline = origin.y + baselineY(forGlyphAt: g.location)
            draw(deco, in: rect, font: font, baseline: baseline, progress: checkProgress(at: range.location))
        }
        storage.enumerateAttribute(.jotFoldable, in: charRange) { value, range, _ in
            guard let n = value as? NSNumber else { return }
            if storage.attribute(.jotFolded, at: range.location, effectiveRange: nil) != nil { return }
            let rect = foldControlRect(atCharacter: range.location, origin: origin)
            drawDisclosure(collapsed: n.boolValue, in: rect)
        }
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

    /// Box rect of a checkbox drawn for a marker whose glyphs start at `rect.minX`.
    static func checkboxRect(markerRect rect: NSRect, font: NSFont, baseline: CGFloat) -> NSRect {
        let side = (font.capHeight * 1.38).rounded()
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

    /// Refined chevron: › when collapsed, ⌄ when expanded.
    func drawDisclosure(collapsed: Bool, in rect: NSRect) {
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
        (increaseContrast ? colors.secondaryInk : colors.tertiaryInk).setStroke(); p.stroke()
    }
}
