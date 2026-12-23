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

/// `**bold**` / `__bold__`, `*italic*` / `_italic_` and `~~strike~~` share a style per kind; the
/// span's open/close ranges carry the actual delimiter.
public enum InlineStyle: Equatable, Sendable { case bold, italic, strikethrough
    /// `` `code` `` (single backticks; the content is not parsed further).
    case code
    /// `[text](url)`: openRange = `[`, closeRange = `](url)`, `InlineSpan.url` = the url.
    case link
    /// A bare `http://` / `https://` URL: empty open/close ranges, content = the URL.
    case url
    /// What ⌘B / ⌘I / ⌘⇧X insert.
    public var delimiter: String {
        switch self { case .bold: "**"; case .italic: "*"; case .strikethrough: "~~"; case .code: "`"; case .link, .url: "" }
    }
}

public struct InlineSpan: Equatable, Sendable {
    public var style: InlineStyle
    /// Whole span including both delimiters (relative to the line start).
    public var range: NSRange
    public var openRange: NSRange
    public var closeRange: NSRange
    /// `.link` / `.url`: the URL text (relative to the line start).
    public var url: NSRange? = nil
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
    /// A thematic break (`---`, `***`, `___`, spaces allowed between, column 0). No marker, no spans.
    /// Setext headings aren't supported: `---` under a text line is always a rule.
    public var isRule: Bool = false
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
        if indent == 0, isRule(ns) {
            return ParsedLine(indentLength: 0, marker: nil, spans: [], length: len, isBlank: false, isRule: true)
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

    /// A line taken as plain text: no markers, no spans (e.g. a `---` title line).
    public static func plainText(_ ns: NSString) -> ParsedLine {
        ParsedLine(indentLength: 0, marker: nil, spans: [], length: ns.length, isBlank: ns.length == 0)
    }

    /// 3+ of the same `-`, `*` or `_` from offset 0, with only spaces/tabs between and after.
    static func isRule(_ ns: NSString) -> Bool {
        guard ns.length >= 3 else { return false }
        let ch = ns.character(at: 0)
        guard ch == 0x2D || ch == 0x2A || ch == 0x5F else { return false }
        var n = 0
        for k in 0..<ns.length {
            let c = ns.character(at: k)
            if c == ch { n += 1 } else if !isSpace(c) { return false }
        }
        return n >= 3
    }

    /// `#{1,6} ` at offset 0 (the space is required).
    public static func parseHeading(_ ns: NSString) -> HeadingMarker? {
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
        guard i + p.utf16.count <= ns.length else { return false }
        var k = i
        for c in p.utf16 { if ns.character(at: k) != c { return false }; k += 1 }
        return true
    }

    static func parseMarker(_ ns: NSString, at i: Int) -> LineMarker? {
        // Most lines: no marker at all.
        guard i < ns.length else { return nil }
        let first = ns.character(at: i)
        guard first == 0x2D || first == 0x5B || (0x30...0x39).contains(first) else { return nil }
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

    static func isAlnum(_ c: unichar) -> Bool {
        if c < 128 { return (0x30...0x39).contains(c) || (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) }
        guard let u = Unicode.Scalar(c) else { return true }  // surrogate halves: part of a letter-like character
        return CharacterSet.alphanumerics.contains(u)
    }

    /// What one left-to-right pass over a line has already searched for in vain, so a long line full
    /// of unmatched markers isn't searched to its end again for each of them.
    struct InlineScan {
        /// Per delimiter: no closer for an opener at this offset or after it.
        private var noCloser = [Int](repeating: .max, count: 5)
        /// Bold pairs the failed italic searches stepped over (`*`, `_`), in order. An opener inside
        /// one sees the delimiters in there, so it has to look for itself.
        private var steppedOver: [[NSRange]] = [[], []]
        /// Offsets from which a link's `(url` runs into a space or the end instead of a `)`.
        var noParen: Range<Int> = 0..<0

        private static func key(_ style: InlineStyle, _ ch: unichar) -> Int {
            style == .strikethrough ? 4 : (style == .bold ? 0 : 1) + (ch == 0x5F ? 2 : 0)
        }
        func isHopeless(_ style: InlineStyle, _ ch: unichar, at i: Int) -> Bool {
            guard i >= noCloser[Self.key(style, ch)] else { return false }
            guard style == .italic else { return true }
            let over = steppedOver[ch == 0x5F ? 1 : 0]
            var lo = 0, hi = over.count
            while lo < hi { let m = (lo + hi) / 2; if NSMaxRange(over[m]) <= i { lo = m + 1 } else { hi = m } }
            return lo == over.count || i + 1 < over[lo].location
        }
        /// A search that began before a URL reads a backtick or bracket in it as the start of code or
        /// a link; one that begins after it doesn't. So search again after such a URL (a limited
        /// number of times, to keep a line full of them fast).
        mutating func passed(url: NSRange, in ns: NSString) {
            guard urlResets < 32, (url.location..<NSMaxRange(url)).contains(where: { [0x60, 0x5B].contains(ns.character(at: $0)) }) else { return }
            urlResets += 1
            noCloser = [Int](repeating: .max, count: 5)
        }
        private var urlResets = 0
        /// (Openers are tried left to right, so the latest search is the one that matters.)
        mutating func failed(_ style: InlineStyle, _ ch: unichar, at i: Int, steppedOver over: [NSRange]) {
            noCloser[Self.key(style, ch)] = i
            if style == .italic { steppedOver[ch == 0x5F ? 1 : 0] = over }
        }
    }

    static let maxNesting = 16

    /// Line-local inline parser: `**bold**` / `__bold__`, `*italic*` / `_italic_`, `~~strike~~`
    /// (nestable), `[text](url)` (text parsed further), bare http(s) URLs and `` `code` `` (nothing
    /// inside parsed). Underscores only open when not preceded by a letter/digit and only close when
    /// not followed by one, so `snake_case_name` stays plain.
    /// Styles nest at most `maxNesting` deep; anything further in is plain text, so a line made of
    /// thousands of nested markers can't exhaust the stack.
    public static func parseInline(_ ns: NSString, from start: Int, to end: Int, depth: Int = 0) -> [InlineSpan] {
        var spans: [InlineSpan] = []
        var scan = InlineScan()
        var i = start
        func take(_ s: InlineSpan, nested: Bool = true) {
            spans.append(s)
            if nested, depth < maxNesting { spans += parseInline(ns, from: s.contentRange.location, to: NSMaxRange(s.contentRange), depth: depth + 1) }
            i = NSMaxRange(s.range)
        }
        while i < end {
            let c = ns.character(at: i)
            if c == 0x60 /* ` */ {
                if let s = codeSpan(ns, at: i, end: end) { take(s, nested: false); continue }
                i = backtickRunEnd(ns, at: i, end: end); continue
            }
            if c == 0x5B /* [ */, let s = linkSpan(ns, at: i, end: end, scan: &scan) { take(s); continue }
            if c == 0x68 /* h */, let s = bareURL(ns, at: i, end: end) {
                scan.passed(url: s.range, in: ns)
                take(s, nested: false); continue
            }
            if c == 0x7E, hasPrefix(ns, "~~", at: i), let s = closeSpan(ns, .strikethrough, 0x7E, at: i, end: end, scan: &scan) { take(s); continue }
            if c == 0x2A || c == 0x5F {
                // Intraword underscore: not an opener.
                if c == 0x5F, i > 0, isAlnum(ns.character(at: i - 1)) {
                    while i < end, ns.character(at: i) == c { i += 1 }
                    continue
                }
                if i + 1 < end, ns.character(at: i + 1) == c {
                    if let s = closeSpan(ns, .bold, c, at: i, end: end, scan: &scan) { take(s); continue }
                    // Unmatched double: try a single-delimiter italic.
                    if let s = closeSpan(ns, .italic, c, at: i, end: end, scan: &scan) { take(s); continue }
                    i += 2; continue
                }
                if let s = closeSpan(ns, .italic, c, at: i, end: end, scan: &scan) { take(s); continue }
            }
            i += 1
        }
        return spans.sorted { $0.range.location < $1.range.location }
    }

    /// The span opened by `style`'s delimiter (made of `ch`) at `i`, if it closes on this line.
    static func closeSpan(_ ns: NSString, _ style: InlineStyle, _ ch: unichar, at i: Int, end: Int, scan: inout InlineScan) -> InlineSpan? {
        let dl = style == .italic ? 1 : 2
        let cs = i + dl
        guard cs < end, !isSpace(ns.character(at: cs)), !scan.isHopeless(style, ch, at: i) else { return nil }
        // Content must contain something other than the delimiter character ("****" is not a span).
        var firstReal = cs
        while firstReal < end, ns.character(at: firstReal) == ch { firstReal += 1 }
        func closes(at j: Int, length: Int) -> Bool {
            guard !isSpace(ns.character(at: j - 1)), firstReal < j else { return false }
            if ch == 0x5F, j + length < ns.length, isAlnum(ns.character(at: j + length)) { return false }  // intraword
            return true
        }
        // From the content's first character, so code or a link right after the opener is skipped whole.
        guard firstReal < end else { return nil }
        var steppedOver: [NSRange] = []
        var j = style == .italic && ns.character(at: cs) == ch ? cs + 1 : style == .italic ? cs : firstReal
        while j + dl <= end {
            let c = ns.character(at: j)
            // Delimiters inside a code span or a link don't count.
            if c == 0x60 { j = codeSpan(ns, at: j, end: end).map { NSMaxRange($0.range) } ?? backtickRunEnd(ns, at: j, end: end); continue }
            if c == 0x5B, let link = linkSpan(ns, at: j, end: end, scan: &scan) { j = NSMaxRange(link.range); continue }
            if style == .italic, c == ch {
                if j + 1 < end, ns.character(at: j + 1) == ch {
                    // Nested bold inside italic: skip over a matched bold pair.
                    if let inner = closeSpan(ns, .bold, ch, at: j, end: end, scan: &scan) { steppedOver.append(inner.range); j = NSMaxRange(inner.range); continue }
                    // A double closing italic + something else: the first delimiter is the closer.
                }
                if closes(at: j, length: 1) {
                    return InlineSpan(style: .italic, range: NSRange(location: i, length: j + 1 - i),
                                      openRange: NSRange(location: i, length: 1), closeRange: NSRange(location: j, length: 1))
                }
            } else if style != .italic, c == ch, ns.character(at: j + 1) == ch {
                // For bold, prefer the last delimiter of a "***" run so "**a *b***" closes correctly.
                var close = j
                if style == .bold { while close + dl < end, ns.character(at: close + dl) == ch { close += 1 } }
                if closes(at: close, length: dl) {
                    return InlineSpan(style: style, range: NSRange(location: i, length: close + dl - i),
                                      openRange: NSRange(location: i, length: dl), closeRange: NSRange(location: close, length: dl))
                }
                j = close   // the rest of this run would try the same closer again
            }
            j += 1
        }
        scan.failed(style, ch, at: i, steppedOver: steppedOver)
        return nil
    }

    /// `[text](url)` starting at `i`: non-empty text without `[`/`]`, url without spaces (may be empty).
    static func linkSpan(_ ns: NSString, at i: Int, end: Int, scan: inout InlineScan) -> InlineSpan? {
        guard i < end, ns.character(at: i) == 0x5B else { return nil }
        var j = i + 1
        while j < end, ns.character(at: j) != 0x5D {
            if ns.character(at: j) == 0x5B { return nil }
            j += 1
        }
        guard j < end, j > i + 1, j + 1 < end, ns.character(at: j + 1) == 0x28 /* ( */ else { return nil }
        var k = j + 2
        guard !scan.noParen.contains(k) else { return nil }
        while k < end, ns.character(at: k) != 0x29 /* ) */, !isSpace(ns.character(at: k)) { k += 1 }
        guard k < end, ns.character(at: k) == 0x29 else { scan.noParen = (j + 2)..<max(k, j + 2); return nil }
        return InlineSpan(style: .link, range: NSRange(location: i, length: k + 1 - i),
                          openRange: NSRange(location: i, length: 1), closeRange: NSRange(location: j, length: k + 1 - j),
                          url: NSRange(location: j + 2, length: k - j - 2))
    }

    static let urlTrailingPunctuation: Set<unichar> = Set(".,;:!?)'\"".utf16)

    /// A bare `http://` / `https://` URL at `i` (not preceded by a letter/digit): runs to the next
    /// space, minus trailing punctuation.
    static func bareURL(_ ns: NSString, at i: Int, end: Int) -> InlineSpan? {
        let scheme: Int
        if hasPrefix(ns, "https://", at: i) { scheme = 8 } else if hasPrefix(ns, "http://", at: i) { scheme = 7 } else { return nil }
        if i > 0, isAlnum(ns.character(at: i - 1)) { return nil }
        var j = i + scheme
        while j < end, !isSpace(ns.character(at: j)) { j += 1 }
        while j > i + scheme, urlTrailingPunctuation.contains(ns.character(at: j - 1)) { j -= 1 }
        guard j > i + scheme else { return nil }
        let r = NSRange(location: i, length: j - i)
        return InlineSpan(style: .url, range: r, openRange: NSRange(location: i, length: 0),
                          closeRange: NSRange(location: j, length: 0), url: r)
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
