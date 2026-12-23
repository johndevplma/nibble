import Foundation

/// Global appearance override (Settings → Theme). Not per workspace.
public enum ThemePreference: String, CaseIterable, Sendable {
    case auto, light, dark

    public static let defaultsKey = "nibble.theme"

    public var displayName: String {
        switch self { case .auto: "Auto"; case .light: "Light"; case .dark: "Dark" }
    }

    /// Unknown or missing values read as `.auto`.
    public static func load(from defaults: UserDefaults) -> ThemePreference {
        defaults.string(forKey: defaultsKey).flatMap(ThemePreference.init(rawValue:)) ?? .auto
    }

    public func save(to defaults: UserDefaults) { defaults.set(rawValue, forKey: Self.defaultsKey) }
}

/// Note title size (Settings → Title size): the first line's size relative to body text.
public enum TitleSize: String, CaseIterable, Sendable {
    case small, medium, large

    public static let defaultsKey = "nibble.titleSize"

    public var displayName: String {
        switch self { case .small: "Small"; case .medium: "Medium"; case .large: "Large" }
    }

    public var scale: Double {
        switch self { case .small: 1.3; case .medium: 1.5; case .large: 1.7 }
    }

    /// Unknown or missing values read as `.medium`.
    public static func load(from defaults: UserDefaults) -> TitleSize {
        defaults.string(forKey: defaultsKey).flatMap(TitleSize.init(rawValue:)) ?? .medium
    }

    public func save(to defaults: UserDefaults) { defaults.set(rawValue, forKey: Self.defaultsKey) }
}

/// Readable text width (Settings → Editor width), in points.
public enum EditorWidth {
    public static let defaultsKey = "nibble.editorWidth"
    public static let range: ClosedRange<Double> = 520...960
    public static let standard: Double = 680

    public static func load(from defaults: UserDefaults) -> Double {
        let v = defaults.double(forKey: defaultsKey)
        return v == 0 ? standard : min(max(v, range.lowerBound), range.upperBound)
    }
}

/// Tab / Shift-Tab indent width in spaces: 2 (default) or 4.
public enum TabSize {
    public static let defaultsKey = "tabSize"
    public static let standard = 2
    public static let allowed = [2, 4]
    public static func load(from d: UserDefaults) -> Int {
        let v = d.integer(forKey: defaultsKey)
        return allowed.contains(v) ? v : standard
    }
}
