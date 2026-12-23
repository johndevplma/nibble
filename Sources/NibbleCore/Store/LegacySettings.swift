import Foundation

/// The app was called Jot (bundle id `local.jot.notes`, `jot.*` keys). On the first launch under
/// the new bundle id its settings are copied over; the old ones are left as they were.
public enum LegacySettings {
    public static let currentDomain = "local.nibble.notes"
    public static let legacyDomain = "local.jot.notes"
    static let importedKey = "nibble.importedLegacySettings"

    public static func importIfNeeded(into defaults: UserDefaults, from domain: String = legacyDomain) {
        guard !defaults.bool(forKey: importedKey) else { return }
        for (key, value) in defaults.persistentDomain(forName: domain) ?? [:] {
            let new = currentKey(for: key)
            // Anything already set under the new name wins.
            if defaults.object(forKey: new) == nil { defaults.set(value, forKey: new) }
        }
        defaults.set(true, forKey: importedKey)
    }

    static func currentKey(for key: String) -> String {
        if key == "NSWindow Frame JotMainWindow" { return "NSWindow Frame NibbleMainWindow" }
        return key.hasPrefix("jot.") ? "nibble." + key.dropFirst("jot.".count) : key
    }
}
