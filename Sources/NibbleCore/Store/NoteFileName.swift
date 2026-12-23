import Foundation

/// Note file names: `yyyyMMdd-HHmmss-<hex id> <title>` (without ".md"), e.g.
/// `20261219-143205-7f3a Groceries`. The prefix (local creation time plus a short random ID)
/// is fixed when the note gets it and keeps names unique; only the title part follows the
/// note's first line. The app never shows the prefix. Folders and notes saved by older
/// versions or added from outside Nibble have no prefix.
public enum NoteFileName {
    /// Hex digits in a new ID. 65,536 values per second of creation time, so two notes only
    /// clash if made in the same second by luck; the store's unique-name fallback covers that.
    public static let idLength = 4

    /// The parts of a file base name.
    public struct Parts: Equatable, Sendable {
        /// `yyyyMMdd-HHmmss-<id>`, or nil for an old-format or external name.
        public var prefix: String?
        /// What follows the prefix and its space; the whole base name when there is no prefix.
        public var title: String
        public init(prefix: String?, title: String) { self.prefix = prefix; self.title = title }
    }

    /// `yyyyMMdd-HHmmss-<id>` for `date` in local (Gregorian) time.
    public static func prefix(date: Date, id: String, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(format: "%04d%02d%02d-%02d%02d%02d",
                           c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        return "\(stamp)-\(id)"
    }

    /// The base name (without ".md") for a note made at `date` with `id` whose title part is
    /// `title` (already sanitized, see `TitleSanitizer.baseName`).
    public static func baseName(date: Date, id: String, title: String, timeZone: TimeZone = .current) -> String {
        baseName(prefix: prefix(date: date, id: id, timeZone: timeZone), title: title)
    }

    public static func baseName(prefix: String, title: String) -> String { "\(prefix) \(title)" }

    /// Splits a base name. Strict: eight digits, `-`, six digits, `-`, at least four lowercase hex
    /// digits, a space, then a non-empty title; anything else (e.g. "2024 plans") is unprefixed.
    public static func parse(_ baseName: String) -> Parts {
        guard let r = baseName.range(of: #"^[0-9]{8}-[0-9]{6}-[0-9a-f]{4,} (?=.)"#, options: .regularExpression) else {
            return Parts(prefix: nil, title: baseName)
        }
        return Parts(prefix: String(baseName[..<baseName.index(before: r.upperBound)]),
                     title: String(baseName[r.upperBound...]))
    }

    public static func isPrefixed(_ baseName: String) -> Bool { parse(baseName).prefix != nil }

    /// A random lowercase hex ID.
    public static func randomID(length: Int = idLength) -> String {
        var g = SystemRandomNumberGenerator()
        return randomID(length: length, using: &g)
    }

    public static func randomID<G: RandomNumberGenerator>(length: Int = idLength, using g: inout G) -> String {
        let digits = Array("0123456789abcdef")
        return String((0..<length).map { _ in digits[Int.random(in: 0..<16, using: &g)] })
    }
}
