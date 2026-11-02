import Foundation

// The shared Markdown model. Everything here works in UTF-16 offsets (NSRange)
// so it maps 1:1 onto NSTextStorage. Both the main editor and the popover
// render through this model, so they cannot drift.

public enum LineMarkerKind: Equatable, Sendable {
    case bullet
    case numbered(Int)
    case checkbox(checked: Bool)

    public var isCheckbox: Bool { if case .checkbox = self { return true } else { return false } }
}

public struct LineMarker: Equatable, Sendable {
    public var kind: LineMarkerKind
    /// Range of the marker text including its trailing space, relative to the line start.
    public var range: NSRange
    /// True when the marker is already in the canonical on-disk form.
    public var isCanonical: Bool
    /// For checkboxes: the relative range of the `[ ]` box.
    public var boxRange: NSRange?
    /// For numbered items: the relative range of the digits.
    public var numberRange: NSRange?
}

/// An ATX heading marker (`# ` … `###### `) at the very start of a line: exactly 1–6 `#`s and a
/// space. `####### x`, `#x` and indented `#` stay plain text. A heading line is never a list item,
/// and nothing inside a code block is a heading.
public struct HeadingMarker: Equatable, Sendable {
    public var level: Int
    /// Range of the `#`s plus the trailing space, relative to the line start (always starts at 0).
    public var range: NSRange
}

public enum InlineStyle: Equatable, Sendable { case bold, italic, strikethrough
    /// `` `code` `` (single backticks; the content is not parsed further).
    case code
    public var delimiter: String {
        switch self { case .bold: "**"; case .italic: "*"; case .strikethrough: "~~"; case .code: "`" }
    }
}

public struct InlineSpan: Equatable, Sendable {
    public var style: InlineStyle
    /// Whole span including both delimiters (relative to the line start).
    public var range: NSRange
    public var openRange: NSRange
    public var closeRange: NSRange
    public var contentRange: NSRange { NSRange(location: NSMaxRange(openRange), length: closeRange.location - NSMaxRange(openRange)) }
}

public struct ParsedLine: Equatable, Sendable {
    /// Number of leading indentation characters (spaces; a tab counts as one character).
    public var indentLength: Int
    public var marker: LineMarker?
    /// Set for `# ` / `## ` lines (then `marker` is nil and `indentLength` is 0).
    public var heading: HeadingMarker? = nil
    public var spans: [InlineSpan]
    /// Length of the line excluding its terminator.
    public var length: Int
    /// Offset where the content starts (after indent and list marker, or after the heading / quote marker).
    public var contentStart: Int { indentLength + (marker?.range.length ?? 0) + (heading?.range.length ?? 0) + (quote?.length ?? 0) }
    public var isHeading: Bool { heading != nil }
    public var isListItem: Bool { marker != nil }
    public var isContentEmpty: Bool { contentStart >= length }
    public var isBlank: Bool
    /// Quote marker (`> `, or a bare `>` filling the line) at offset 0, relative to the line start.
    /// A quote line is never a heading or a list item.
    public var quote: NSRange? = nil
    /// Set when the line belongs to a fenced code block (see `CodeBlocks`). Code lines have no
    /// marker, heading, quote or spans: their text is literal.
    public var code: CodeLineRole? = nil
    public var isQuote: Bool { quote != nil }
    public var isCode: Bool { code != nil }
}

public enum MarkdownParser {
    /// Parses one line (without its line terminator).
    public static func parse(_ line: String) -> ParsedLine {
        parse(line as NSString)
    }

    public static func parse(_ ns: NSString) -> ParsedLine {
        let len = ns.length
        var indent = 0
        while indent < len {
            let c = ns.character(at: indent)
            if c == 0x20 || c == 0x09 { indent += 1 } else { break }
        }
        if indent == 0, let h = parseHeading(ns) {
            let spans = parseInline(ns, from: NSMaxRange(h.range), to: len)
            return ParsedLine(indentLength: 0, marker: nil, heading: h, spans: spans, length: len, isBlank: false)
        }
        if indent == 0, let q = parseQuote(ns) {
            let spans = parseInline(ns, from: NSMaxRange(q), to: len)
            return ParsedLine(indentLength: 0, marker: nil, spans: spans, length: len, isBlank: false, quote: q)
        }
        let marker = parseMarker(ns, at: indent)
        let contentStart = indent + (marker?.range.length ?? 0)
        let spans = parseInline(ns, from: contentStart, to: len)
        return ParsedLine(indentLength: indent, marker: marker, spans: spans, length: len, isBlank: indent == len)
    }

    /// `#{1,6} ` at offset 0 (the space is required).
    static func parseHeading(_ ns: NSString) -> HeadingMarker? {
        var n = 0
        while n < ns.length, n < 7, ns.character(at: n) == 0x23 /* # */ { n += 1 }
        guard (1...6).contains(n), n < ns.length, ns.character(at: n) == 0x20 else { return nil }
        return HeadingMarker(level: n, range: NSRange(location: 0, length: n + 1))
    }

    /// `> ` at offset 0, or a line that is exactly `>`. No nesting: `> > x` is a quote whose text is `> x`.
    static func parseQuote(_ ns: NSString) -> NSRange? {
        guard ns.length > 0, ns.character(at: 0) == 0x3E /* > */ else { return nil }
        if ns.length == 1 { return NSRange(location: 0, length: 1) }
        return ns.character(at: 1) == 0x20 ? NSRange(location: 0, length: 2) : nil
    }

    static func hasPrefix(_ ns: NSString, _ p: String, at i: Int) -> Bool {
        let pl = (p as NSString).length
        guard i + pl <= ns.length else { return false }
        return ns.substring(with: NSRange(location: i, length: pl)) == p
    }

    static func parseMarker(_ ns: NSString, at i: Int) -> LineMarker? {
        // Checkboxes first: "- [ ] ", "- [x] ", "[ ] ", "[] ", "[x] ".
        for (p, checked, canonical, box) in [
            ("- [ ] ", false, true, NSRange(location: 2, length: 3)),
            ("- [x] ", true, true, NSRange(location: 2, length: 3)),
            ("- [X] ", true, false, NSRange(location: 2, length: 3)),
            ("[ ] ", false, false, NSRange(location: 0, length: 3)),
            ("[] ", false, false, NSRange(location: 0, length: 2)),
            ("[x] ", true, false, NSRange(location: 0, length: 3)),
            ("[X] ", true, false, NSRange(location: 0, length: 3)),
        ] where hasPrefix(ns, p, at: i) {
            let len = (p as NSString).length
            return LineMarker(kind: .checkbox(checked: checked), range: NSRange(location: i, length: len), isCanonical: canonical,
                              boxRange: NSRange(location: i + box.location, length: box.length))
        }
        if hasPrefix(ns, "- ", at: i) {
            return LineMarker(kind: .bullet, range: NSRange(location: i, length: 2), isCanonical: true)
        }
        var j = i
        while j < ns.length, j - i < 9, let d = Unicode.Scalar(ns.character(at: j)), CharacterSet.decimalDigits.contains(d), ns.character(at: j) < 128 { j += 1 }
        if j > i, j + 1 < ns.length, ns.character(at: j) == 0x2E /* . */, ns.character(at: j + 1) == 0x20 {
            let n = Int(ns.substring(with: NSRange(location: i, length: j - i))) ?? 1
            return LineMarker(kind: .numbered(n), range: NSRange(location: i, length: j - i + 2), isCanonical: true,
                              numberRange: NSRange(location: i, length: j - i))
        }
        return nil
    }

    // MARK: Inline

    static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 }

    /// Line-local inline parser for `**bold**`, `*italic*`, `~~strike~~` (nestable) and `` `code` ``
    /// (not nestable: nothing inside a code span is parsed).
    public static func parseInline(_ ns: NSString, from start: Int, to end: Int) -> [InlineSpan] {
        var spans: [InlineSpan] = []
        var i = start
        while i < end {
            let c = ns.character(at: i)
            if c == 0x60 /* ` */ {
                if let s = codeSpan(ns, at: i, end: end) { spans.append(s); i = NSMaxRange(s.range); continue }
                i = backtickRunEnd(ns, at: i, end: end); continue
            }
            if c == 0x7E, hasPrefix(ns, "~~", at: i), let s = closeSpan(ns, .strikethrough, at: i, end: end) {
                spans.append(s); spans += parseInline(ns, from: s.contentRange.location, to: NSMaxRange(s.contentRange)); i = NSMaxRange(s.range); continue
            }
            if c == 0x2A {
                if hasPrefix(ns, "**", at: i) {
                    if let s = closeSpan(ns, .bold, at: i, end: end) {
                        spans.append(s); spans += parseInline(ns, from: s.contentRange.location, to: NSMaxRange(s.contentRange)); i = NSMaxRange(s.range); continue
                    }
                    // Unmatched "**": try "*" + italic starting at the second star.
                    if let s = closeSpan(ns, .italic, at: i, end: end) {
                        spans.append(s); spans += parseInline(ns, from: s.contentRange.location, to: NSMaxRange(s.contentRange)); i = NSMaxRange(s.range); continue
                    }
                    i += 2; continue
                }
                if let s = closeSpan(ns, .italic, at: i, end: end) {
                    spans.append(s); spans += parseInline(ns, from: s.contentRange.location, to: NSMaxRange(s.contentRange)); i = NSMaxRange(s.range); continue
                }
            }
            i += 1
        }
        return spans.sorted { $0.range.location < $1.range.location }
    }

    /// Content must contain something other than delimiter stars ("****" is not a span).
    static func hasRealContent(_ ns: NSString, _ from: Int, _ to: Int) -> Bool {
        for k in from..<max(from, to) where ns.character(at: k) != 0x2A { return true }
        return false
    }

    static func closeSpan(_ ns: NSString, _ style: InlineStyle, at i: Int, end: Int) -> InlineSpan? {
        let d = style.delimiter
        let dl = (d as NSString).length
        let cs = i + dl
        guard cs < end, !isSpace(ns.character(at: cs)) else { return nil }
        var j = cs + 1
        while j + dl <= end {
            let c = ns.character(at: j)
            // Delimiters inside a code span don't count.
            if c == 0x60, let code = codeSpan(ns, at: j, end: end) { j = NSMaxRange(code.range); continue }
            if style == .italic, c == 0x2A {
                if hasPrefix(ns, "**", at: j) {
                    // Nested bold inside italic: skip over a matched bold pair.
                    if let inner = closeSpan(ns, .bold, at: j, end: end) { j = NSMaxRange(inner.range); continue }
                    // "**" closing italic + something else: treat first star as the closer.
                }
                if !isSpace(ns.character(at: j - 1)), hasRealContent(ns, cs, j) {
                    return InlineSpan(style: .italic, range: NSRange(location: i, length: j + 1 - i),
                                      openRange: NSRange(location: i, length: 1), closeRange: NSRange(location: j, length: 1))
                }
            } else if style != .italic, hasPrefix(ns, d, at: j), !isSpace(ns.character(at: j - 1)), hasRealContent(ns, cs, j) {
                // For bold, prefer the last star of a "***" run so "**a *b***" closes correctly.
                var close = j
                if style == .bold { while close + dl < end, ns.character(at: close + dl) == 0x2A { close += 1 } }
                return InlineSpan(style: style, range: NSRange(location: i, length: close + dl - i),
                                  openRange: NSRange(location: i, length: dl), closeRange: NSRange(location: close, length: dl))
            }
            j += 1
        }
        return nil
    }
}

extension MarkdownParser {
    static func backtickRunEnd(_ ns: NSString, at i: Int, end: Int) -> Int {
        var j = i
        while j < end, ns.character(at: j) == 0x60 { j += 1 }
        return j
    }

    /// A single-backtick code span starting at `i`: `` `x` `` with non-empty content. Runs of two or
    /// more backticks are not spans (so ``` never starts one).
    static func codeSpan(_ ns: NSString, at i: Int, end: Int) -> InlineSpan? {
        guard i < end, ns.character(at: i) == 0x60, backtickRunEnd(ns, at: i, end: end) == i + 1 else { return nil }
        var j = i + 1
        while j < end {
            if ns.character(at: j) == 0x60 {
                let runEnd = backtickRunEnd(ns, at: j, end: end)
                guard runEnd == j + 1, j > i + 1 else { return nil }
                return InlineSpan(style: .code, range: NSRange(location: i, length: j + 1 - i),
                                  openRange: NSRange(location: i, length: 1), closeRange: NSRange(location: j, length: 1))
            }
            j += 1
        }
        return nil
    }
}

// MARK: - Document line helpers

public struct LineInfo: Equatable, Sendable {
    /// Range of the line content (no terminator) in the document.
    public var range: NSRange
    /// Range including the terminator.
    public var enclosingRange: NSRange
}

public enum TextLines {
    public static func lines(in ns: NSString) -> [LineInfo] {
        var out: [LineInfo] = []
        var i = 0
        let len = ns.length
        repeat {
            var start = 0, end = 0, contentsEnd = 0
            ns.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: i, length: 0))
            out.append(LineInfo(range: NSRange(location: start, length: contentsEnd - start), enclosingRange: NSRange(location: start, length: end - start)))
            if end == i { break }
            i = end
        } while i < len
        // A trailing newline yields a final empty line.
        if len > 0, let last = out.last, NSMaxRange(last.enclosingRange) == len, last.enclosingRange.length != last.range.length {
            out.append(LineInfo(range: NSRange(location: len, length: 0), enclosingRange: NSRange(location: len, length: 0)))
        }
        return out
    }

    public static func lineRange(in ns: NSString, at location: Int) -> LineInfo {
        var start = 0, end = 0, contentsEnd = 0
        ns.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: min(location, ns.length), length: 0))
        return LineInfo(range: NSRange(location: start, length: contentsEnd - start), enclosingRange: NSRange(location: start, length: end - start))
    }
}
