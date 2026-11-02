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
    func font(bold: Bool, italic: Bool) -> NSFont {
        var f = font
        if bold { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
        if italic {
            let it = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask)
            // Fonts without an italic face (e.g. the system font on some versions) get an oblique transform.
            if NSFontManager.shared.traits(of: it).contains(.italicFontMask) { f = it }
            else if let o = NSFont(descriptor: f.fontDescriptor, textTransform: AffineTransform(m11: 1, m12: 0, m21: 0.2, m22: 1, tX: 0, tY: 0)) { f = o }
        }
        return f
    }

    func width(_ s: String, _ f: NSFont? = nil) -> CGFloat { (s as NSString).size(withAttributes: [.font: f ?? font]).width }
    /// Visual width of one indent level (2 spaces).
    var indentStep: CGFloat { (font.pointSize * 1.5).rounded() }
    /// Visual width reserved for a bullet or checkbox marker.
    var markerWidth: CGFloat { (font.pointSize * 1.55).rounded() }
    var lineHeightMultiple: CGFloat { 1.2 }
}
