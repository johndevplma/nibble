import AppKit

/// TextKit 1 layout manager. Hidden inline delimiters and folded lines become null glyphs;
/// fully folded lines get zero-height fragments. Bullets, checkboxes and disclosure
/// triangles are drawn over the (transparent) marker characters.
final class JotLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    override init() {
        super.init()
        delegate = self
        allowsNonContiguousLayout = true
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Glyph hiding

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: NSFont, forGlyphRange glyphRange: NSRange) -> Int {
        guard let storage = textStorage, glyphRange.length > 0 else { return 0 }
        var newProps: [NSLayoutManager.GlyphProperty]? = nil
        var runEnd = -1
        var runHidden = false
        for i in 0..<glyphRange.length {
            let ci = charIndexes[i]
            if ci >= runEnd {
                var r1 = NSRange(), r2 = NSRange()
                let h = storage.attribute(.jotHidden, at: ci, effectiveRange: &r1) != nil
                let f = storage.attribute(.jotFolded, at: ci, effectiveRange: &r2) != nil
                runHidden = h || f
                runEnd = min(NSMaxRange(r1), NSMaxRange(r2))
            }
            if runHidden {
                if newProps == nil { newProps = Array(UnsafeBufferPointer(start: props, count: glyphRange.length)) }
                newProps![i] = .null
            }
        }
        guard let p = newProps else { return 0 }
        p.withUnsafeBufferPointer { setGlyphs(glyphs, properties: $0.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange) }
        return glyphRange.length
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

    // MARK: Decorations

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.jotMarker, in: charRange) { value, range, _ in
            guard let raw = value as? Int, let deco = MarkerDecoration(rawValue: raw) else { return }
            if storage.attribute(.jotFolded, at: range.location, effectiveRange: nil) != nil { return }
            let g = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = boundingRect(forGlyphRange: g, in: container)
            rect.origin.x += origin.x; rect.origin.y += origin.y
            let font = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 14)
            let baseline = origin.y + baselineY(forGlyphAt: g.location)
            draw(deco, in: rect, font: font, baseline: baseline)
        }
        storage.enumerateAttribute(.jotFoldable, in: charRange) { value, range, _ in
            guard let n = value as? NSNumber else { return }
            if storage.attribute(.jotFolded, at: range.location, effectiveRange: nil) != nil { return }
            let rect = foldControlRect(atCharacter: range.location, origin: origin)
            drawDisclosure(collapsed: n.boolValue, in: rect)
        }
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

    func draw(_ deco: MarkerDecoration, in rect: NSRect, font: NSFont, baseline: CGFloat) {
        let midY = baseline - font.xHeight / 2
        switch deco {
        case .bullet:
            let d = max(4, font.pointSize * 0.36)
            let r = NSRect(x: rect.minX + font.pointSize * 0.25, y: midY - d / 2, width: d, height: d)
            NSColor.labelColor.withAlphaComponent(0.75).setFill()
            NSBezierPath(ovalIn: r).fill()
        case .unchecked, .checked:
            let side = (font.capHeight * 1.35).rounded()
            let r = NSRect(x: rect.minX + 1, y: (midY - side / 2).rounded(), width: side, height: side)
            let path = NSBezierPath(roundedRect: r, xRadius: side * 0.25, yRadius: side * 0.25)
            if deco == .checked {
                NSColor.controlAccentColor.setFill(); path.fill()
                let check = NSBezierPath()
                check.lineWidth = max(1.5, side * 0.13)
                check.lineCapStyle = .round; check.lineJoinStyle = .round
                // Flipped coordinates: y grows downward.
                check.move(to: NSPoint(x: r.minX + side * 0.25, y: r.minY + side * 0.52))
                check.line(to: NSPoint(x: r.minX + side * 0.43, y: r.minY + side * 0.70))
                check.line(to: NSPoint(x: r.minX + side * 0.76, y: r.minY + side * 0.32))
                NSColor.white.setStroke(); check.stroke()
            } else {
                path.lineWidth = 1.2
                NSColor.secondaryLabelColor.setStroke(); path.stroke()
            }
        }
    }

    func drawDisclosure(collapsed: Bool, in rect: NSRect) {
        let p = NSBezierPath()
        let c = NSPoint(x: rect.midX, y: rect.midY)
        let s = rect.width * 0.28
        if collapsed {  // ▶
            p.move(to: NSPoint(x: c.x - s * 0.6, y: c.y - s)); p.line(to: NSPoint(x: c.x + s * 0.8, y: c.y)); p.line(to: NSPoint(x: c.x - s * 0.6, y: c.y + s))
        } else {        // ▼
            p.move(to: NSPoint(x: c.x - s, y: c.y - s * 0.6)); p.line(to: NSPoint(x: c.x + s, y: c.y - s * 0.6)); p.line(to: NSPoint(x: c.x, y: c.y + s * 0.8))
        }
        p.close()
        NSColor.tertiaryLabelColor.setFill(); p.fill()
    }
}
