import AppKit
import NibbleCore

extension NSAttributedString.Key {
    /// Inline delimiter or heading marker that is currently hidden (null glyphs).
    static let nibbleHidden = NSAttributedString.Key("nibbleHidden")
    /// Character is inside a collapsed sublist (null glyphs, zero-height line).
    static let nibbleFolded = NSAttributedString.Key("nibbleFolded")
    /// Set on a whole line whose sublist is collapsed. Moves with the text.
    static let nibbleCollapsed = NSAttributedString.Key("nibbleCollapsed")
    /// Line marker kind (`MarkerDecoration`) on the marker characters; drawn by the layout manager.
    static let nibbleMarker = NSAttributedString.Key("nibbleMarker")
    /// On the first character of a line that has children: NSNumber(bool: collapsed).
    static let nibbleFoldable = NSAttributedString.Key("nibbleFoldable")
    /// On a heading's chevron character when its section is empty (chevron drawn dimmed).
    static let nibbleFoldEmpty = NSAttributedString.Key("nibbleFoldEmpty")
    /// Hidden tail of a long code block / quote that opens truncated (view state, never persisted,
    /// independent of folds). Hidden like `.nibbleFolded`.
    static let nibbleTruncated = NSAttributedString.Key("nibbleTruncated")
    /// Whole last visible line of a long block: NSNumber(hidden line count), 0 = expanded ("Show less").
    static let nibbleTruncFooter = NSAttributedString.Key("nibbleTruncFooter")
    /// On every line of a fenced code block (fences included): NSNumber(block start offset), so
    /// adjacent blocks stay separate runs. The layout manager draws the panel behind the run.
    static let nibbleCode = NSAttributedString.Key("nibbleCode")
    /// On every quote line (not the title). Consecutive lines form one run = one bar.
    static let nibbleQuote = NSAttributedString.Key("nibbleQuote")
    /// On a highlighted code token: CodeTokenKind raw value (also lets restyles compare token runs).
    static let nibbleSyntax = NSAttributedString.Key("nibbleSyntax")
    /// On a horizontal-rule line: NSNumber(line start). The layout manager draws the hairline.
    static let nibbleRule = NSAttributedString.Key("nibbleRule")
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
    /// Chevron of a heading with an empty section: quieter than `tertiaryInk`, still visible.
    var emptyChevronInk: NSColor { Self.alpha(secondaryInk, 0.3) }
    /// Bullet dots: ink, softened.
    var bulletInk: NSColor { Self.alpha(ink, 0.5) }
    /// Code block panel: a faint wash of ink (a touch stronger in dark, where light-on-dark washes read weaker).
    var codePanel: NSColor {
        let ink = ink
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let c = Self.resolve(ink, in: appearance)
            return c.withAlphaComponent(c.alphaComponent * (dark ? 0.075 : 0.05))
        }
    }
    /// Code highlighting palette: muted, calm, ≥ 4.5:1 against the code panel on Paper in both
    /// appearances (checked in SyntaxContrastTests). Fixed hues, independent of the accent.
    static let syntaxPalette: [CodeTokenKind: (light: UInt32, dark: UInt32)] = [
        .keyword: (0x8A3A87, 0xD9A5D6),   // plum
        .string:  (0x3D6B2A, 0xA6CB8B),   // sage green
        .comment: (0x6B675F, 0x9D988F),   // warm grey (not italic)
        .number:  (0x8A5300, 0xE2B266),   // ochre
        .type:    (0x2D5E8C, 0x8DB7DE),   // slate blue
    ]

    static func hex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    static let syntaxColors: [CodeTokenKind: NSColor] = syntaxPalette.mapValues { pair in
        NSColor(name: nil) { a in a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(pair.dark) : hex(pair.light) }
    }

    static func syntax(_ kind: CodeTokenKind) -> NSColor { syntaxColors[kind]! }

    /// Horizontal rule hairline.
    var ruleInk: NSColor { Self.alpha(secondaryInk, 0.4) }
    /// Line between columns: fainter than a `---` rule so the panes read as one page.
    var columnRule: NSColor { Self.alpha(secondaryInk, 0.22) }
    /// Quote bar: secondary ink, softened (calm in both appearances; no accent).
    var quoteBar: NSColor { Self.alpha(secondaryInk, 0.5) }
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
enum LineRole: Equatable {
    case title, body
    /// ATX heading, level 1…6.
    case heading(Int)
    static let heading1 = LineRole.heading(1), heading2 = LineRole.heading(2)
}

/// Font, colors and measure for the editor.
public struct EditorTheme: Equatable {
    public var font: NSFont
    public var colors: EditorColors
    /// Readable measure in points: the text column is centered and never wider than this. 0 = unlimited.
    public var maxTextWidth: CGFloat
    /// Title (line 0) size as a multiple of the body size.
    public var titleScale: CGFloat
    /// Spaces per Tab / Shift-Tab level (2 or 4).
    public var indentSpaces: Int

    public init(font: NSFont, colors: EditorColors = .system, maxTextWidth: CGFloat = 0,
                titleScale: CGFloat = EditorTheme.defaultTitleScale, indentSpaces: Int = 2) {
        self.font = font; self.colors = colors; self.maxTextWidth = maxTextWidth; self.titleScale = titleScale
        self.indentSpaces = indentSpaces
    }

    /// The indent string Tab inserts and paste converts tabs to.
    public var indentUnit: String { String(repeating: " ", count: max(indentSpaces, 1)) }

    public static var `default`: EditorTheme { EditorTheme(font: .systemFont(ofSize: 14)) }

    // MARK: Type scale

    public static let defaultTitleScale: CGFloat = 1.5
    static let heading1Scale: CGFloat = 1.45
    static let heading2Scale: CGFloat = 1.2
    static let heading3Scale: CGFloat = 1.1

    /// h1 1.45×, h2 1.2×, h3 1.1×, h4–h6 body size.
    static func headingScale(_ level: Int) -> CGFloat {
        switch level { case 1: heading1Scale; case 2: heading2Scale; case 3: heading3Scale; default: 1 }
    }

    /// Base font of a line before inline styles.
    func font(for role: LineRole) -> NSFont {
        switch role {
        case .body: font
        case .title: Self.weighted(font, size: (font.pointSize * titleScale).rounded(), weight: .bold)
        case .heading(let l): Self.weighted(font, size: (font.pointSize * Self.headingScale(l)).rounded(), weight: .semibold)
        }
    }

    func lineHeightMultiple(for role: LineRole) -> CGFloat {
        switch role {
        case .body: 1.32
        case .title: 1.1
        case .heading: 1.15
        }
    }

    func paragraphSpacingBefore(for role: LineRole) -> CGFloat {
        switch role {
        case .body, .title: 0
        case .heading(let l):
            (font.pointSize * (l == 1 ? 1.1 : l == 2 ? 0.8 : l == 3 ? 0.6 : 0.5)).rounded()
        }
    }

    func paragraphSpacing(for role: LineRole) -> CGFloat {
        switch role {
        case .body: 3
        case .title: (font.pointSize * 0.7).rounded()
        case .heading: (font.pointSize * 0.25).rounded()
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
        case .checkbox: scale = 1.3   // the box is cap-height sized; keeps the gap to the text
        case .numbered: scale = 1.45
        }
        return (lineFont.pointSize * scale).rounded()
    }
    var lineHeightMultiple: CGFloat { lineHeightMultiple(for: .body) }

    // MARK: Code and quotes

    /// Code block content: the system monospaced face at ~0.9× the body size.
    var codeFont: NSFont { .monospacedSystemFont(ofSize: ((font.pointSize * 0.9) * 2).rounded() / 2, weight: .regular) }
    /// Fence lines (```` ```swift ````): smaller, still mono.
    var codeFenceFont: NSFont { .monospacedSystemFont(ofSize: ((font.pointSize * 0.78) * 2).rounded() / 2, weight: .regular) }
    /// Inline `code`: mono at ~0.9× the line's font.
    func inlineCodeFont(for base: NSFont) -> NSFont { .monospacedSystemFont(ofSize: ((base.pointSize * 0.9) * 2).rounded() / 2, weight: .regular) }
    /// Left indent of quote text (the bar sits in it).
    var quoteIndent: CGFloat { (font.pointSize * 1.1).rounded() }
    /// Room between quote text and the copy chip at the column's right edge.
    static let copyChipGap: CGFloat = 8
    /// Panel padding: how far the code panel reaches into the gutter / past the column on each side.
    static let codePanelOutset: CGFloat = 10
    /// Extra spacing below a long block's last visible line, where its "Show more / less" footer draws.
    static let truncFooterHeight: CGFloat = 26
    static let codeSpacingAround: CGFloat = 6
    static let codePanelBottomPadding: CGFloat = 5
}
