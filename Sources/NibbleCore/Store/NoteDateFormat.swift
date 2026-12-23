import Foundation

/// Relative modification dates for the note list, in the style of Mail/Notes:
/// today → time ("9:41 AM"), yesterday → "Yesterday", the last 6 days → weekday,
/// this year → "Mar 4", older → "Mar 4, 2024".
public enum NoteDateFormat {
    public static func string(for date: Date, now: Date = Date(),
                              calendar: Calendar = .current, locale: Locale = .current) -> String {
        var cal = calendar
        cal.locale = locale
        let f = DateFormatter()
        f.locale = locale
        f.calendar = cal
        f.timeZone = cal.timeZone
        if cal.isDate(date, inSameDayAs: now) || date > now {
            f.dateStyle = .none
            f.timeStyle = .short
            return f.string(from: date)
        }
        let startToday = cal.startOfDay(for: now)
        let startDate = cal.startOfDay(for: date)
        let days = cal.dateComponents([.day], from: startDate, to: startToday).day ?? Int.max
        if days == 1 {
            // Not DateFormatter's relative dates: those go by the real clock, not `now`.
            let r = RelativeDateTimeFormatter()
            r.locale = locale
            r.calendar = cal
            r.dateTimeStyle = .named
            r.formattingContext = .beginningOfSentence
            return r.localizedString(from: DateComponents(day: -1))
        }
        if days < 7 {
            f.setLocalizedDateFormatFromTemplate("EEEE")
            return f.string(from: date)
        }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            f.setLocalizedDateFormatFromTemplate("MMMd")
        } else {
            f.setLocalizedDateFormatFromTemplate("yMMMd")
        }
        return f.string(from: date)
    }
}

/// Renaming a note = rewriting its first line (the file name follows the first line).
public enum NoteTitleEdit {
    /// Replaces the first line with `title`, keeping a Markdown heading prefix (`# `, `## `…)
    /// if the first line had one. Newlines in `title` become spaces.
    public static func replacingTitle(in text: String, with title: String) -> String {
        let clean = title.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
        var lines = text.components(separatedBy: "\n")
        let first = lines.first ?? ""
        var prefix = ""
        if let r = first.range(of: #"^\s*#{1,6}\s+"#, options: .regularExpression) {
            prefix = String(first[r])
            // A typed title that already starts with "#" replaces the heading level.
            if clean.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil { prefix = "" }
        }
        if lines.isEmpty { lines = [""] }
        lines[0] = prefix + clean
        return lines.joined(separator: "\n")
    }
}
