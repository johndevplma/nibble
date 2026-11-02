import AppKit
import JotCore
import JotEditor
import SwiftUI

/// Brand colors from the asset catalog (light, dark and Increase Contrast variants).
/// Fallbacks only matter when running without the compiled catalog (e.g. `swift run`).
enum Brand {
    static func named(_ name: String, _ fallback: NSColor) -> NSColor { NSColor(named: name) ?? fallback }

    /// Editor paper.
    static var paper: NSColor { named("Paper", .textBackgroundColor) }
    /// Note-list column: a shade under the paper.
    static var paperList: NSColor { named("PaperList", .controlBackgroundColor) }
    static var ink: NSColor { named("Ink", .labelColor) }
    static var inkSecondary: NSColor { named("InkSecondary", .secondaryLabelColor) }
    /// Marks drawn on an accent fill (check marks, prominent button labels).
    static var onAccent: NSColor { named("OnAccent", .white) }

    static func editorColors(accent: WorkspaceAccent) -> EditorColors {
        EditorColors(paper: paper, ink: ink, secondaryInk: inkSecondary, accent: accent.nsColor, onAccent: onAccent)
    }
}

extension WorkspaceAccent {
    var nsColor: NSColor { Brand.named(assetName, .controlAccentColor) }
    var color: Color { Color(nsColor: nsColor) }

    /// A colored dot for menus: SwiftUI menu images are templated, so this is a non-template NSImage.
    /// The drawing handler resolves the dynamic color at draw time, so it follows light/dark.
    func swatchImage(diameter: CGFloat = 12) -> NSImage {
        let color = nsColor
        let img = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { r in
            color.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = displayName
        return img
    }
}

extension ThemePreference {
    var appearance: NSAppearance? {
        switch self {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
