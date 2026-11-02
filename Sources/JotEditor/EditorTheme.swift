import AppKit
import JotCore

extension NSAttributedString.Key {
    /// Inline delimiter that is currently hidden (null glyphs).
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

/// Font and derived metrics. Settings has exactly one thing: the font.
public struct EditorTheme: Equatable {
    public var font: NSFont

    public init(font: NSFont) { self.font = font }

    public static var `default`: EditorTheme { EditorTheme(font: .systemFont(ofSize: 14)) }

    var boldFont: NSFont { NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
    /// Font for a style. When the family has no italic face, `needsOblique` is true and the
    /// caller adds `.obliqueness` (a transformed font draws nothing in this layout path).
    func font(bold: Bool, italic: Bool) -> (font: NSFont, needsOblique: Bool) {
        var f = font
        if bold { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
        guard italic else { return (f, false) }
        let it = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask)
        if NSFontManager.shared.traits(of: it).contains(.italicFontMask) { return (it, false) }
        return (f, true)
    }

    func width(_ s: String, _ f: NSFont? = nil) -> CGFloat { (s as NSString).size(withAttributes: [.font: f ?? font]).width }
    /// Visual width of one indent level (2 spaces).
    var indentStep: CGFloat { (font.pointSize * 1.5).rounded() }
    /// Visual width reserved for a bullet or checkbox marker.
    var markerWidth: CGFloat { (font.pointSize * 1.55).rounded() }
    var lineHeightMultiple: CGFloat { 1.2 }
}
