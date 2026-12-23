import Foundation

/// An sRGB color stored as `#RRGGBB` (custom backgrounds and workspace colors in UserDefaults).
public struct HexColor: Equatable, Hashable, Sendable {
    public var red: Double, green: Double, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
        self.red = clamp(red); self.green = clamp(green); self.blue = clamp(blue)
    }

    /// Parses `#RRGGBB` or `RRGGBB` (case-insensitive); nil for anything else.
    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    /// `#RRGGBB`, uppercase.
    public var hex: String {
        func b(_ v: Double) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(red), b(green), b(blue))
    }

    /// Mixes toward `other` by `t` (0 = self, 1 = other).
    public func mixed(with other: HexColor, _ t: Double) -> HexColor {
        HexColor(red: red + (other.red - red) * t, green: green + (other.green - green) * t, blue: blue + (other.blue - blue) * t)
    }

    public static let black = HexColor(red: 0, green: 0, blue: 0)
    public static let white = HexColor(red: 1, green: 1, blue: 1)
}

/// Custom editor backgrounds (Settings → Appearance), one per appearance; nil = the built-in paper.
public enum PaperPreference {
    public static let lightKey = "nibble.paperLight"
    public static let darkKey = "nibble.paperDark"

    /// Presets offered next to the custom picker (the built-in default comes first, as nil).
    public static let lightPresets = ["#FFFFFF", "#F5F2EB", "#EEEEEE"]
    public static let darkPresets = ["#1E1E1E", "#121212", "#000000", "#262626"]

    public static func load(_ key: String, from d: UserDefaults) -> HexColor? { d.string(forKey: key).flatMap(HexColor.init) }

    public static func save(_ c: HexColor?, _ key: String, to d: UserDefaults) {
        if let c { d.set(c.hex, forKey: key) } else { d.removeObject(forKey: key) }
    }

    /// The note-list column under a custom paper: a shade darker in light mode, lighter in dark mode.
    public static func listShade(of paper: HexColor, dark: Bool) -> HexColor {
        dark ? paper.mixed(with: .white, 0.03) : paper.mixed(with: .black, 0.03)
    }
}
