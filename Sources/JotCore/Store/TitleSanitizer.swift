import Foundation

/// Turns a note's first line into a file base name (without ".md").
public enum TitleSanitizer {
    public static let maxLength = 100
    public static let untitled = "Untitled"

    public static func firstLine(of text: String) -> String {
        if let i = text.firstIndex(where: { $0.isNewline }) { return String(text[..<i]) }
        return text
    }

    public static func baseName(forText text: String) -> String { baseName(forTitle: firstLine(of: text)) }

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
