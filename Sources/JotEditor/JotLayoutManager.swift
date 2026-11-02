import AppKit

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
