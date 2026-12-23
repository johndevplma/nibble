import Foundation

/// Turns a note's first line into the title part of its file name (see `NoteFileName`), and into
/// the title the app shows.
public enum TitleSanitizer {
    public static let maxLength = 100
    public static let untitled = "Untitled"

    public static func firstLine(of text: String) -> String {
        // By scalar, not Character: much cheaper on long single-line text. (CR also covers CRLF.)
        let s = text.unicodeScalars
        guard let i = s.firstIndex(where: { (0x0A...0x0D).contains($0.value) || $0.value == 0x85 || $0.value == 0x2028 || $0.value == 0x2029 }) else { return text }
        return String(text[..<i])
    }

    public static func baseName(forText text: String) -> String { baseName(forTitle: firstLine(of: text)) }

    /// The title the app shows for a note (lists, search, window titles, sort by title): its first
    /// line by the same rules as the file name (heading markers dropped, control characters as
    /// spaces, trimmed, "Untitled" when empty), but keeping what only file names can't hold
    /// (`/`, `:`, leading dots) and without the length cap.
    public static func displayTitle(forText text: String) -> String {
        var s = String(firstLine(of: text).unicodeScalars.map { u -> Character in
            CharacterSet.controlCharacters.contains(u) || CharacterSet.newlines.contains(u) ? " " : Character(u)
        })
        if let r = s.range(of: #"^\s*#{1,6}\s+"#, options: .regularExpression) { s.removeSubrange(r) }
        s = s.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? untitled : s
    }

    public static func baseName(forTitle title: String) -> String {
        let scalars = title.unicodeScalars.map { s -> Character in
            if s == "/" || s == ":" { return "-" }
            if CharacterSet.controlCharacters.contains(s) || CharacterSet.newlines.contains(s) { return " " }
            return Character(s)
        }
        var s = String(scalars)
        // Markdown heading markers are not part of the title.
        if let r = s.range(of: #"^\s*#{1,6}\s+"#, options: .regularExpression) { s.removeSubrange(r) }
        s = s.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst(); s = s.trimmingCharacters(in: .whitespaces) }
        if s.count > maxLength { s = String(s.prefix(maxLength)).trimmingCharacters(in: .whitespaces) }
        return s.isEmpty ? untitled : s
    }
}
