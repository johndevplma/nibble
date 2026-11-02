import Foundation

/// Global appearance override (Settings → Theme). Not per workspace.
public enum ThemePreference: String, CaseIterable, Sendable {
    case auto, light, dark

    public static let defaultsKey = "jot.theme"

    public var displayName: String {
        switch self { case .auto: "Auto"; case .light: "Light"; case .dark: "Dark" }
    }

    /// Unknown or missing values read as `.auto`.
    public static func load(from defaults: UserDefaults) -> ThemePreference {
        defaults.string(forKey: defaultsKey).flatMap(ThemePreference.init(rawValue:)) ?? .auto
    }

    public func save(to defaults: UserDefaults) { defaults.set(rawValue, forKey: Self.defaultsKey) }
}

/// Readable text width (Settings → Editor width), in points.
public enum EditorWidth {
    public static let defaultsKey = "jot.editorWidth"
    public static let range: ClosedRange<Double> = 520...960
    public static let standard: Double = 680

    public static func load(from defaults: UserDefaults) -> Double {
        let v = defaults.double(forKey: defaultsKey)
        return v == 0 ? standard : min(max(v, range.lowerBound), range.upperBound)
    }
}
