import Foundation

/// A note split into 1–4 independent panes, saved in the one Markdown file.
///
/// File format:
/// - Line 0 is the note's title and is never a separator. The title is shown once above all panes.
/// - Panes are stored in order and separated by a line whose content is exactly `<!-- column -->`
///   (the line terminator is not part of the content, so CRLF files work). Whitespace around the
///   marker makes it ordinary text.
/// - A separator inside a fenced code block is literal text (see `CodeBlocks`; an unclosed fence runs
///   to the end of the document).
/// - At most `maxPanes` panes: separators after the third recognized one stay literal text in pane 4.
/// - A note without separators is a 1-pane note; its pane is the body (everything after line 0).
///
/// `parse(_:).text` is byte-for-byte the input. The value keeps the line breaks that join the
/// parts (after the title, before and after each separator) so that holds for CRLF files, missing
/// trailing newlines, empty panes and separators at the end of the file. After an edit, joints are
/// repaired to stay valid (a pane that gains text gets a break before the next separator, ...) using
/// the file's dominant break: CRLF when the first line break in the file is CRLF, else LF.
///
/// Known limitation: structural operations and `setPane` never look at what a pane contains.
/// A pane whose own text holds a line that is exactly the separator, or an unclosed fence,
/// re-parses differently (the literal separator splits, the fence swallows later separators).
/// A pane that ends in a lone CR joined with an LF break also fuses into one CRLF. Callers that
/// keep one value across edits (rather than re-parsing) are unaffected.
///
/// All offsets are UTF-16 (NSString) offsets.
public struct NoteColumns: Equatable, Sendable {
    public static let separator = "<!-- column -->"
    public static let maxPanes = 4

    /// Line 0 without its terminator.
    public private(set) var title: String
    /// The pane bodies, never empty. A pane's text has no terminator on its last line when another
    /// pane follows (that break is a joint); the last pane's text runs to the end of the file.
    public private(set) var panes: [String]

    /// Terminator of line 0; empty only when the file is just the title with no terminator.
    private var titleBreak: String
    /// For each pane except the last: the break ending its last line, or nil when the pane has no
    /// lines at all (the separator directly follows the previous joint). Non-nil with an empty text
    /// means one empty line.
    private var preBreaks: [String?]
    /// For each separator: the terminator after it. Empty only for a separator that ends the file
    /// (the last pane then has no lines).
    private var sepTerms: [String]

    public var count: Int { panes.count }

    // MARK: Construction

    /// Always one pane holding everything after line 0; never splits at separators.
    public init(single text: String) {
        let ns = text as NSString
        let l0 = TextLines.lineRange(in: ns, at: 0)
        title = ns.substring(with: l0.range)
        let titleEnd = NSMaxRange(l0.range)
        let after = NSMaxRange(l0.enclosingRange)
        titleBreak = ns.substring(with: NSRange(location: titleEnd, length: after - titleEnd))
        panes = [ns.substring(from: after)]
        preBreaks = []
        sepTerms = []
    }

    public static func parse(_ text: String) -> NoteColumns {
        let ns = text as NSString
        let len = ns.length
        var out = NoteColumns(single: text)
        let after = NSMaxRange(TextLines.lineRange(in: ns, at: 0).enclosingRange)
        guard after < len,
              ns.range(of: separator, options: .literal, range: NSRange(location: after, length: len - after)).location != NSNotFound
        else { return out }

        let blocks = CodeBlocks.find(in: ns)
        let sepLen = (separator as NSString).length
        var seps: [LineInfo] = []
        var loc = after
        while loc < len, seps.count < maxPanes - 1 {
            let li = TextLines.lineRange(in: ns, at: loc)
            if li.range.length == sepLen,
               ns.substring(with: li.range) == separator,
               CodeBlocks.role(ofLineAt: li.range.location, in: blocks) == nil {
                seps.append(li)
            }
            let end = NSMaxRange(li.enclosingRange)
            if end <= loc { break }
            loc = end
        }
        guard !seps.isEmpty else { return out }

        var panes: [String] = []
        var pre: [String?] = []
        var terms: [String] = []
        var start = after
        for s in seps {
            let sepStart = s.enclosingRange.location
            if sepStart == start {
                panes.append(""); pre.append(nil)
            } else {
                // The pane's last line ends with a terminator; it is the joint before the separator.
                let last = TextLines.lineRange(in: ns, at: sepStart - 1)
                panes.append(ns.substring(with: NSRange(location: start, length: NSMaxRange(last.range) - start)))
                pre.append(ns.substring(with: NSRange(location: NSMaxRange(last.range), length: sepStart - NSMaxRange(last.range))))
            }
            let sepEnd = NSMaxRange(s.range)
            terms.append(ns.substring(with: NSRange(location: sepEnd, length: NSMaxRange(s.enclosingRange) - sepEnd)))
            start = NSMaxRange(s.enclosingRange)
        }
        panes.append(ns.substring(from: start))
        out.panes = panes
        out.preBreaks = pre
        out.sepTerms = terms
        return out
    }

    // MARK: Serialization

    public var text: String {
        var s = title + titleBreak
        for i in panes.indices {
            s += panes[i]
            if i < panes.count - 1 {
                s += (preBreaks[i] ?? "") + Self.separator + sepTerms[i]
            }
        }
        return s
    }

    /// The break used for new joints.
    private var lineBreak: String { titleBreak == "\r\n" ? "\r\n" : "\n" }

    /// Restores the joint invariants after an edit.
    private mutating func normalize() {
        let n = panes.count
        let lb = lineBreak
        if titleBreak.isEmpty, n > 1 || !panes[0].isEmpty { titleBreak = lb }
        for i in 0..<(n - 1) {
            if preBreaks[i] == nil, !panes[i].isEmpty { preBreaks[i] = lb }
            if sepTerms[i].isEmpty, i < n - 2 || !panes[n - 1].isEmpty { sepTerms[i] = lb }
        }
    }

    // MARK: Editing

    /// `t` is one line; anything from its first line break on is dropped.
    public mutating func setTitle(_ t: String) {
        let ns = t as NSString
        var end = 0
        while end < ns.length, !CodeBlocks.isLineBreak(ns.character(at: end)) { end += 1 }
        title = end == ns.length ? t : ns.substring(to: end)
        normalize()
    }

    public mutating func setPane(_ i: Int, _ t: String) {
        guard panes.indices.contains(i) else { return }
        panes[i] = t
        normalize()
    }

    // MARK: Positions

    private func layout() -> (titleLen: Int, starts: [Int], lens: [Int]) {
        let titleLen = title.utf16.count
        var starts: [Int] = [], lens: [Int] = []
        var at = titleLen + titleBreak.utf16.count
        for i in panes.indices {
            let l = panes[i].utf16.count
            starts.append(at); lens.append(l)
            if i < panes.count - 1 {
                at += l + (preBreaks[i]?.utf16.count ?? 0) + (Self.separator as NSString).length + sepTerms[i].utf16.count
            }
        }
        return (titleLen, starts, lens)
    }

    /// Where an offset in `text` falls. Offsets inside a joint (a line break, a separator line)
    /// map to the nearest pane position: the end of the pane before, or the start of the pane after.
    /// `pane == nil` is the title line.
    public func location(ofTextOffset o: Int) -> (pane: Int?, offset: Int) {
        let (titleLen, starts, lens) = layout()
        let o = max(0, o)
        if o <= titleLen { return (nil, o) }
        if o < starts[0] { return (nil, titleLen) }
        for i in panes.indices {
            if o <= starts[i] + lens[i] { return (i, o - starts[i]) }
            if i < panes.count - 1 {
                let afterPre = starts[i] + lens[i] + (preBreaks[i]?.utf16.count ?? 0)
                if o <= afterPre { return (i, lens[i]) }
                if o < starts[i + 1] { return (i + 1, 0) }
            }
        }
        return (panes.count - 1, lens[panes.count - 1])
    }

    public func textOffset(pane: Int?, offset: Int) -> Int {
        let (titleLen, starts, lens) = layout()
        guard let pane, panes.indices.contains(pane) else { return min(max(0, offset), titleLen) }
        return starts[pane] + min(max(0, offset), lens[pane])
    }

    // MARK: Structure

    /// A new empty pane at the far right. nil at `maxPanes`.
    public func addingEmptyPane() -> NoteColumns? {
        guard count < Self.maxPanes else { return nil }
        var c = self
        let last = c.panes.count - 1
        c.preBreaks.append(c.panes[last].isEmpty ? nil : lineBreak)
        c.sepTerms.append(lineBreak)
        c.panes.append("")
        c.normalize()
        return c
    }

    /// The text after `offset` moves into a new pane inserted right after `pane` (for a 1-pane
    /// value, `pane` 0 is the body). When the offset is at the end of a line that one break is
    /// dropped, else when it is at the start of a non-first line the break before it is dropped (the
    /// separator replaces it); mid-line the line is split. The caret goes to the start of the new
    /// pane. nil at `maxPanes`.
    public func splitting(pane p: Int, at offset: Int) -> (columns: NoteColumns, caret: (pane: Int, offset: Int))? {
        guard count < Self.maxPanes, panes.indices.contains(p) else { return nil }
        let n = count
        let lb = lineBreak
        // The pane as complete lines: its text plus the break that ends its last line.
        let raw = panes[p] + (p < n - 1 ? (preBreaks[p] ?? "") : "")
        let ns = raw as NSString
        var o = min(max(0, offset), panes[p].utf16.count)
        if o > 0, o < ns.length, ns.character(at: o - 1) == 0x0D, ns.character(at: o) == 0x0A { o -= 1 }

        let left: String, right: String
        let line = TextLines.lineRange(in: ns, at: o)
        if o < ns.length, NSMaxRange(line.range) == o, line.enclosingRange.length > line.range.length {
            let end = NSMaxRange(line.enclosingRange)
            left = ns.substring(to: end); right = ns.substring(from: end)
        } else if o > 0, line.range.location == o {
            left = ns.substring(to: o); right = ns.substring(from: o)
        } else if o == 0 {
            left = ""; right = raw
        } else {
            left = ns.substring(to: o) + lb; right = ns.substring(from: o)
        }

        var c = self
        let (lt, lpre) = Self.unterminated(left)
        c.panes[p] = lt
        c.panes.insert("", at: p + 1)
        c.preBreaks.insert(lpre, at: p)
        c.sepTerms.insert(lb, at: p)
        if p < n - 1 {
            let (rt, rpre) = Self.unterminated(right)
            c.panes[p + 1] = rt
            c.preBreaks[p + 1] = rpre
        } else {
            c.panes[p + 1] = right
        }
        c.normalize()
        return (c, (p + 1, 0))
    }

    /// Complete lines → (text without the last terminator, that terminator); "" → ("", nil).
    private static func unterminated(_ lines: String) -> (String, String?) {
        let ns = lines as NSString
        let len = ns.length
        guard len > 0 else { return ("", nil) }
        var bl = 0
        if CodeBlocks.isLineBreak(ns.character(at: len - 1)) {
            bl = (len >= 2 && ns.character(at: len - 1) == 0x0A && ns.character(at: len - 2) == 0x0D) ? 2 : 1
        }
        return (ns.substring(to: len - bl), bl == 0 ? nil : ns.substring(from: len - bl))
    }

    /// Merges pane `i` into its neighbour: into pane i−1 (appended; caret at the start of the
    /// moved text), or for i == 0 into pane 1 (prepended; caret at the end of the moved text). The
    /// two texts are joined with one line break unless either is empty. nil when only one pane is left.
    public func removingPane(_ i: Int) -> (columns: NoteColumns, caret: (pane: Int, offset: Int))? {
        guard count > 1, panes.indices.contains(i) else { return nil }
        var c = self
        let a = i > 0 ? i - 1 : 0          // left pane of the merge
        let left = panes[a], right = panes[a + 1]
        let joiner = (left.isEmpty || right.isEmpty) ? "" : (preBreaks[a] ?? lineBreak)
        c.panes[a] = left + joiner + right
        c.panes.remove(at: a + 1)
        // The separator between the two goes; the right pane's own trailing joints stay with the merge.
        c.preBreaks.remove(at: a)
        c.sepTerms.remove(at: a)
        c.normalize()
        let caret = i > 0 ? (i - 1, left.utf16.count + joiner.utf16.count) : (0, left.utf16.count)
        return (c, caret)
    }

    // MARK: Collapse state

    /// File line index of each pane's first line (line 0 is the title). A pane with no lines
    /// reports the index of the line that follows it.
    public var paneStartLines: [Int] {
        var out: [Int] = []
        var at = 1
        for i in panes.indices {
            out.append(at)
            at += paneLineCount(i) + 1
        }
        return out
    }

    /// Lines the pane occupies in the file; 0 when it has none.
    public func paneLineCount(_ i: Int) -> Int {
        guard panes.indices.contains(i) else { return 0 }
        if i < panes.count - 1 {
            return preBreaks[i] == nil ? 0 : TextLines.lines(in: panes[i] as NSString).count
        }
        let joint = panes.count == 1 ? titleBreak : sepTerms[i - 1]
        return joint.isEmpty ? 0 : TextLines.lines(in: panes[i] as NSString).count
    }

    /// Whole-file entries → the pane's own line indices (0 is its first line); entries outside the
    /// pane are dropped.
    public func collapsed(_ fileEntries: [CollapsedLine], inPane i: Int) -> [CollapsedLine] {
        guard panes.indices.contains(i) else { return [] }
        let start = paneStartLines[i], n = paneLineCount(i)
        return fileEntries.compactMap { e in
            (start..<(start + n)).contains(e.line) ? CollapsedLine(line: e.line - start, text: e.text) : nil
        }
    }

    /// Pane-local entries (one array per pane) → whole-file entries, in pane order.
    public func fileCollapsed(_ perPane: [[CollapsedLine]]) -> [CollapsedLine] {
        let starts = paneStartLines
        var out: [CollapsedLine] = []
        for (i, entries) in perPane.enumerated() where starts.indices.contains(i) {
            out += entries.map { CollapsedLine(line: $0.line + starts[i], text: $0.text) }
        }
        return out
    }}
