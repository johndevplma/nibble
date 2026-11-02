import AppKit
import JotCore

extension NSAttributedString.Key {
    /// Inline delimiter or heading marker that is currently hidden (null glyphs).
    static let jotHidden = NSAttributedString.Key("jotHidden")
    /// Character is inside a collapsed sublist (null glyphs, zero-height line).
    static let jotFolded = NSAttributedString.Key("jotFolded")
    /// Set on a whole line whose sublist is collapsed. Moves with the text.
    static let jotCollapsed = NSAttributedString.Key("jotCollapsed")
    /// Line marker kind (`MarkerDecoration`) on the marker characters; drawn by the layout manager.
    static let jotMarker = NSAttributedString.Key("jotMarker")
    /// On the first character of a line that has children: NSNumber(bool: collapsed).
    static let jotFoldable = NSAttributedString.Key("jotFoldable")
}

enum MarkerDecoration: Int {
    case bullet, unchecked, checked
}

/// Editor colors. Pass dynamic (appearance-resolving) colors, e.g. from an asset catalog;
/// they are only ever resolved at draw time, so light/dark switches need no restyle.
public struct EditorColors: Equatable {
    /// Editor background.
    public var paper: NSColor
    /// Body text.
    public var ink: NSColor
    /// Numbers, checked-item text, revealed markers, unchecked checkbox stroke.
    public var secondaryInk: NSColor
    /// Caret, text selection, checked checkbox fill.
    public var accent: NSColor
    /// Marks drawn on an accent fill (the check inside a checked checkbox).
    public var onAccent: NSColor

    public init(paper: NSColor, ink: NSColor, secondaryInk: NSColor, accent: NSColor, onAccent: NSColor) {
        self.paper = paper; self.ink = ink; self.secondaryInk = secondaryInk; self.accent = accent; self.onAccent = onAccent
    }

    public static var system: EditorColors {
        EditorColors(paper: .textBackgroundColor, ink: .labelColor, secondaryInk: .secondaryLabelColor,
                     accent: .controlAccentColor, onAccent: .white)
    }

    /// Fold chevrons: a quieter secondary ink.
    var tertiaryInk: NSColor { Self.alpha(secondaryInk, 0.55) }
    /// Bullet dots: ink, softened.
    var bulletInk: NSColor { Self.alpha(ink, 0.5) }
    /// Selection background: accent at an alpha that reads on paper in both appearances.
    var selection: NSColor {
        let accent = accent
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return Self.resolve(accent, in: appearance).withAlphaComponent(dark ? 0.36 : 0.24)
        }
    }

    /// A dynamic color that is `color` (resolved per appearance) at a fixed alpha.
    static func alpha(_ color: NSColor, _ a: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let c = resolve(color, in: appearance)
            return c.withAlphaComponent(c.alphaComponent * a)
        }
    }

    /// Resolves a (possibly dynamic) color to concrete components for an appearance.
    static func resolve(_ color: NSColor, in appearance: NSAppearance) -> NSColor {
        var out = color
        appearance.performAsCurrentDrawingAppearance {
            out = color.usingColorSpace(.sRGB) ?? color
        }
        return out
    }
}

/// What a line is styled as. Line 0 is always the title (see `MarkdownStyler.role`).
enum LineRole: Equatable { case title, heading1, heading2, body }

/// Font, colors and measure for the editor.
public struct EditorTheme: Equatable {
    public var font: NSFont
    public var colors: EditorColors
    /// Readable measure in points: the text column is centered and never wider than this. 0 = unlimited.
    public var maxTextWidth: CGFloat
    /// Title (line 0) size as a multiple of the body size.
    public var titleScale: CGFloat

    public init(font: NSFont, colors: EditorColors = .system, maxTextWidth: CGFloat = 0,
                titleScale: CGFloat = EditorTheme.defaultTitleScale) {
        self.font = font; self.colors = colors; self.maxTextWidth = maxTextWidth; self.titleScale = titleScale
    }

    public static var `default`: EditorTheme { EditorTheme(font: .systemFont(ofSize: 14)) }

    // MARK: Type scale

    public static let defaultTitleScale: CGFloat = 1.5
    static let heading1Scale: CGFloat = 1.45
    static let heading2Scale: CGFloat = 1.2

    /// Base font of a line before inline styles.
    func font(for role: LineRole) -> NSFont {
        switch role {
        case .body: font
        case .title: Self.weighted(font, size: (font.pointSize * titleScale).rounded(), weight: .bold)
        case .heading1: Self.weighted(font, size: (font.pointSize * Self.heading1Scale).rounded(), weight: .semibold)
        case .heading2: Self.weighted(font, size: (font.pointSize * Self.heading2Scale).rounded(), weight: .semibold)
        }
    }

    func lineHeightMultiple(for role: LineRole) -> CGFloat {
        switch role {
        case .body: 1.32
        case .title: 1.1
        case .heading1, .heading2: 1.15
        }
    }

    func paragraphSpacingBefore(for role: LineRole) -> CGFloat {
        switch role {
        case .body, .title: 0
        case .heading1: (font.pointSize * 1.1).rounded()
        case .heading2: (font.pointSize * 0.8).rounded()
        }
    }

    func paragraphSpacing(for role: LineRole) -> CGFloat {
        switch role {
        case .body: 3
        case .title: (font.pointSize * 0.7).rounded()
        case .heading1, .heading2: (font.pointSize * 0.25).rounded()
        }
    }

    static func weight(of f: NSFont) -> CGFloat {
        ((f.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat) ?? 0
    }

    /// `base` at `size` and at least `weight`. Families without that weight (most non-system
    /// fonts only have regular/bold) fall back to the bold face.
    static func weighted(_ base: NSFont, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let sized = NSFontManager.shared.convert(base, toSize: size)
        let d = sized.fontDescriptor.addingAttributes([.traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue]])
        if let f = NSFont(descriptor: d, size: size), f.familyName == sized.familyName, Self.weight(of: f) >= weight.rawValue - 0.05 { return f }
        return NSFontManager.shared.convert(sized, toHaveTrait: .boldFontMask)
    }

    /// Font for inline styles on top of a line's base font. Bold is one step heavier than the base.
    /// When the family has no italic face, `needsOblique` is true and the caller adds `.obliqueness`
    /// (a transformed font draws nothing in this layout path).
    func font(base: NSFont, bold: Bool, italic: Bool) -> (font: NSFont, needsOblique: Bool) {
        var f = base
        if bold {
            let w = Self.weight(of: base)
            // From the regular theme font: a descriptor of an already-weighted face keeps its name
            // and ignores a new weight trait.
            f = Self.weighted(font, size: base.pointSize, weight: w < 0.35 ? .bold : .heavy)
        }
        guard italic else { return (f, false) }
        let it = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask)
        if NSFontManager.shared.traits(of: it).contains(.italicFontMask) { return (it, false) }
        return (f, true)
    }

    func font(bold: Bool, italic: Bool) -> (font: NSFont, needsOblique: Bool) { font(base: font, bold: bold, italic: italic) }

    func width(_ s: String, _ f: NSFont? = nil) -> CGFloat { (s as NSString).size(withAttributes: [.font: f ?? font]).width }
    /// Visual width of one indent level: the natural width of 2 spaces in the line's font.
    func indentStep(for lineFont: NSFont) -> CGFloat { 2 * width(" ", lineFont) }
    var indentStep: CGFloat { indentStep(for: font) }
    /// Visual width reserved for a line's marker, for a line whose font is `lineFont`. Bullets are
    /// narrower than checkboxes and numbers so the gap before the text is about the same for all.
    func markerWidth(for kind: LineMarkerKind, lineFont: NSFont) -> CGFloat {
        let scale: CGFloat
        switch kind {
        case .bullet: scale = 1.0
        case .checkbox, .numbered: scale = 1.45
        }
        return (lineFont.pointSize * scale).rounded()
    }
    var lineHeightMultiple: CGFloat { lineHeightMultiple(for: .body) }
}
