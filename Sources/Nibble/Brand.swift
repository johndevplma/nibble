import AppKit
import NibbleCore
import NibbleEditor
import SwiftUI

/// Brand colors from the asset catalog (light, dark and Increase Contrast variants).
/// Fallbacks only matter when running without the compiled catalog (e.g. `swift run`).
@MainActor enum Brand {
    nonisolated static func named(_ name: String, _ fallback: NSColor) -> NSColor { NSColor(named: name) ?? fallback }

    /// Custom backgrounds (Settings → Appearance). Observable: views reading `paper` redraw on change.
    static let palette = PaperPalette(defaults: .standard)

    /// Editor paper (the custom background when one is set).
    static var paper: NSColor { palette.paper }
    /// Note-list column: a shade under the paper.
    static var paperList: NSColor { palette.paperList }
    nonisolated static var ink: NSColor { named("Ink", .labelColor) }
    nonisolated static var inkSecondary: NSColor { named("InkSecondary", .secondaryLabelColor) }
    /// Marks drawn on an accent fill (check marks, prominent button labels).
    nonisolated static var onAccent: NSColor { named("OnAccent", .white) }

    /// The built-in paper for one appearance, as a concrete color (for swatches).
    static func defaultPaper(dark: Bool) -> NSColor {
        let base = named("Paper", .textBackgroundColor)
        var out = base
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { out = base.usingColorSpace(.sRGB) ?? base }
        return out
    }

    static func editorColors(accent: NSColor) -> EditorColors {
        EditorColors(paper: paper, ink: ink, secondaryInk: inkSecondary, accent: accent, onAccent: onAccent)
    }
}

extension NSColor {
    convenience init(_ hex: HexColor) {
        self.init(srgbRed: CGFloat(hex.red), green: CGFloat(hex.green), blue: CGFloat(hex.blue), alpha: 1)
    }

    /// This color as sRGB hex (alpha dropped); nil when it has no RGB form.
    var hexColor: HexColor? {
        guard let c = usingColorSpace(.sRGB) else { return nil }
        return HexColor(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent))
    }
}

/// The editor/list background colors, built once per change so they compare equal between
/// SwiftUI updates (the editor only restyles when its theme changes).
@MainActor @Observable
final class PaperPalette {
    @ObservationIgnored private let defaults: UserDefaults
    var light: HexColor? { didSet { PaperPreference.save(light, PaperPreference.lightKey, to: defaults); rebuild() } }
    var dark: HexColor? { didSet { PaperPreference.save(dark, PaperPreference.darkKey, to: defaults); rebuild() } }
    private(set) var paper: NSColor = .textBackgroundColor
    private(set) var paperList: NSColor = .controlBackgroundColor

    init(defaults: UserDefaults) {
        self.defaults = defaults
        light = PaperPreference.load(PaperPreference.lightKey, from: defaults)
        dark = PaperPreference.load(PaperPreference.darkKey, from: defaults)
        rebuild()
    }

    private func rebuild() {
        let basePaper = Brand.named("Paper", .textBackgroundColor)
        let baseList = Brand.named("PaperList", .controlBackgroundColor)
        guard light != nil || dark != nil else { paper = basePaper; paperList = baseList; return }
        let light = light, dark = dark
        paper = NSColor(name: nil) { a in
            let isDark = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return (isDark ? dark : light).map(NSColor.init) ?? Self.resolve(basePaper, in: a)
        }
        paperList = NSColor(name: nil) { a in
            let isDark = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            guard let c = isDark ? dark : light else { return Self.resolve(baseList, in: a) }
            return NSColor(PaperPreference.listShade(of: c, dark: isDark))
        }
    }

    nonisolated private static func resolve(_ color: NSColor, in appearance: NSAppearance) -> NSColor {
        var out = color
        appearance.performAsCurrentDrawingAppearance { out = color.usingColorSpace(.sRGB) ?? color }
        return out
    }
}

extension Workspace {
    /// The color this workspace draws with: its custom color, else its palette accent.
    var accentNSColor: NSColor { resolvedCustomColor.map(NSColor.init) ?? resolvedAccent.nsColor }
    var accentColor: Color { Color(nsColor: accentNSColor) }
    var accentName: String { customColor != nil ? "Custom" : resolvedAccent.displayName }

    func swatchImage(diameter: CGFloat = 12) -> NSImage {
        NSImage.swatch(accentNSColor, name: accentName, diameter: diameter)
    }
}

extension NSImage {
    /// A colored dot for menus: SwiftUI menu images are templated, so this is a non-template NSImage.
    /// The drawing handler resolves the dynamic color at draw time, so it follows light/dark.
    static func swatch(_ color: NSColor, name: String, diameter: CGFloat = 12) -> NSImage {
        let img = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { r in
            color.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = name
        return img
    }
}

extension WorkspaceAccent {
    var nsColor: NSColor { Brand.named(assetName, .controlAccentColor) }
    var color: Color { Color(nsColor: nsColor) }

    func swatchImage(diameter: CGFloat = 12) -> NSImage { NSImage.swatch(nsColor, name: displayName, diameter: diameter) }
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
