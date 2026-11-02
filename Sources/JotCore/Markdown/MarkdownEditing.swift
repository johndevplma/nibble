import Foundation

/// A replacement in the coordinates of the text *before* any edit of the batch.
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String
    public init(range: NSRange, replacement: String) { self.range = range; self.replacement = replacement }
}

/// Non-overlapping edits sorted by location plus the selection to set afterwards.
public struct EditResult: Equatable, Sendable {
    public var edits: [TextEdit]
    public var selection: NSRange
    public init(edits: [TextEdit], selection: NSRange) { self.edits = edits; self.selection = selection }

    /// Applies the edits to a string (used by tests and non-view callers).
    public func apply(to text: String) -> String {
        let m = NSMutableString(string: text)
        for e in edits.sorted(by: { $0.range.location > $1.range.location }) { m.replaceCharacters(in: e.range, with: e.replacement) }
        return m as String
    }
}

public enum MarkdownEditing {
    public static let indentUnit = "  "

    // MARK: Return

    /// Return key handling for list items. Returns nil to let the default newline happen.
    public static func returnEdit(in ns: NSString, selection: NSRange) -> EditResult? {
        guard selection.length == 0 else { return nil }
        let caret = selection.location
        let info = TextLines.lineRange(in: ns, at: caret)
        let parsed = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
        let rel = caret - info.range.location
        guard let marker = parsed.marker else {
            // Keep indentation on plain indented lines.
            guard parsed.indentLength > 0, !parsed.isBlank, rel >= parsed.indentLength else { return nil }
            let ins = "\n" + String(repeating: " ", count: parsed.indentLength)
            return EditResult(edits: [TextEdit(range: selection, replacement: ins)], selection: NSRange(location: caret + (ins as NSString).length, length: 0))
        }
        guard rel >= parsed.contentStart else { return nil }
        if parsed.isContentEmpty {
            // Empty item: remove indent and marker, ending the list.
            let r = NSRange(location: info.range.location, length: parsed.contentStart)
            return EditResult(edits: [TextEdit(range: r, replacement: "")], selection: NSRange(location: info.range.location, length: 0))
        }
        let next: String
        switch marker.kind {
        case .bullet: next = "- "
        case .numbered(let n): next = "\(n + 1). "
        case .checkbox: next = "- [ ] "
        }
        let ins = "\n" + String(repeating: " ", count: parsed.indentLength) + next
        return EditResult(edits: [TextEdit(range: selection, replacement: ins)], selection: NSRange(location: caret + (ins as NSString).length, length: 0))
    }

    // MARK: Indent / outdent

    /// Line infos touched by a selection (a non-empty selection ending at a line start excludes that line).
    static func selectedLines(in ns: NSString, selection: NSRange) -> [LineInfo] {
        var end = NSMaxRange(selection)
        if selection.length > 0, TextLines.lineRange(in: ns, at: end).range.location == end { end -= 1 }
        var out: [LineInfo] = []
        var loc = selection.location
        while true {
            let info = TextLines.lineRange(in: ns, at: loc)
            out.append(info)
            let next = NSMaxRange(info.enclosingRange)
            // Stop past the selection, or on the last line (no terminator).
            if next > end || next == loc || info.enclosingRange.length == info.range.length { break }
            loc = next
        }
        return out
    }

    public static func indent(in ns: NSString, selection: NSRange) -> EditResult {
        let lines = selectedLines(in: ns, selection: selection)
        var edits: [TextEdit] = []
        for l in lines {
            let s = ns.substring(with: l.range) as NSString
            let parsed = MarkdownParser.parse(s)
            if let m = parsed.marker, case .numbered(let n) = m.kind, n != 1, let r = m.numberRange {
                // One edit covering indent + number so the two changes can't be ordered ambiguously.
                edits.append(TextEdit(range: NSRange(location: l.range.location, length: NSMaxRange(r)),
                                      replacement: indentUnit + s.substring(to: r.location) + "1"))
            } else {
                edits.append(TextEdit(range: NSRange(location: l.range.location, length: 0), replacement: indentUnit))
            }
        }
        return EditResult(edits: edits, selection: mapSelection(selection, through: edits))
    }

    public static func outdent(in ns: NSString, selection: NSRange) -> EditResult {
        let lines = selectedLines(in: ns, selection: selection)
        var edits: [TextEdit] = []
        for l in lines {
            let s = ns.substring(with: l.range) as NSString
            var k = 0
            while k < 2, k < s.length, s.character(at: k) == 0x20 { k += 1 }
            if k == 0, s.length > 0, s.character(at: 0) == 0x09 { k = 1 }
            guard k > 0 else { continue }
            edits.append(TextEdit(range: NSRange(location: l.range.location, length: k), replacement: ""))
            edits += resetNumber(MarkdownParser.parse(s), lineStart: l.range.location)
        }
        return EditResult(edits: edits, selection: mapSelection(selection, through: edits))
    }

    /// A numbered item that moves level restarts at 1; renumbering then continues any sibling sequence.
    static func resetNumber(_ p: ParsedLine, lineStart: Int) -> [TextEdit] {
        guard let m = p.marker, case .numbered(let n) = m.kind, n != 1, let r = m.numberRange else { return [] }
        return [TextEdit(range: NSRange(location: lineStart + r.location, length: r.length), replacement: "1")]
    }

    /// Maps a position through edits expressed in original coordinates.
    public static func mapPosition(_ p: Int, through edits: [TextEdit]) -> Int {
        var delta = 0
        for e in edits {
            let len = (e.replacement as NSString).length
            if NSMaxRange(e.range) <= p {
                if e.range.length == 0 && e.range.location == p { delta += len }
                else { delta += len - e.range.length }
            } else if e.range.location < p {
                // Position inside a replaced range: clamp to the end of the replacement.
                delta += (e.range.location + len) - p
            }
        }
        return p + delta
    }

    public static func mapSelection(_ sel: NSRange, through edits: [TextEdit]) -> NSRange {
        let a = mapPosition(sel.location, through: edits)
        let b = mapPosition(NSMaxRange(sel), through: edits)
        return NSRange(location: a, length: max(0, b - a))
    }

    // MARK: Renumbering

    /// Renumbers numbered lists in the list block(s) touching `range`.
    public static func renumberEdits(in ns: NSString, touching range: NSRange) -> [TextEdit] {
        func inBlock(_ p: ParsedLine) -> Bool { !p.isBlank && (p.isListItem || p.indentLength > 0) }
        var first = TextLines.lineRange(in: ns, at: range.location)
        var last = TextLines.lineRange(in: ns, at: NSMaxRange(range))
        // A top-level non-numbered item fully resets numbering state, so the scan can stop there
        // in both directions; this keeps long bullet lists cheap to edit.
        func resets(_ p: ParsedLine) -> Bool {
            guard p.indentLength == 0, let m = p.marker else { return false }
            if case .numbered = m.kind { return false }
            return true
        }
        while first.range.location > 0 {
            let prev = TextLines.lineRange(in: ns, at: first.range.location - 1)
            let p = MarkdownParser.parse(ns.substring(with: prev.range) as NSString)
            guard inBlock(p) else { break }
            first = prev
            if resets(p) { break }
        }
        while NSMaxRange(last.enclosingRange) < ns.length {
            let next = TextLines.lineRange(in: ns, at: NSMaxRange(last.enclosingRange))
            let p = MarkdownParser.parse(ns.substring(with: next.range) as NSString)
            guard inBlock(p), !resets(p) else { break }
            last = next
        }
        // Stack of (indent, next expected number or nil when the level is not a numbered sequence).
        var stack: [(indent: Int, next: Int?)] = []
        var edits: [TextEdit] = []
        var loc = first.range.location
        while loc <= NSMaxRange(last.range) {
            let info = TextLines.lineRange(in: ns, at: loc)
            let p = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
            if p.isBlank { stack.removeAll() }
            else if let m = p.marker {
                while let top = stack.last, top.indent > p.indentLength { stack.removeLast() }
                if case .numbered(let n) = m.kind {
                    if let top = stack.last, top.indent == p.indentLength, let expected = top.next {
                        if expected != n, let r = m.numberRange {
                            edits.append(TextEdit(range: NSRange(location: info.range.location + r.location, length: r.length), replacement: String(expected)))
                        }
                        stack[stack.count - 1].next = expected + 1
                    } else {
                        if let top = stack.last, top.indent == p.indentLength { stack.removeLast() }
                        stack.append((p.indentLength, n + 1))
                    }
                } else {
                    if let top = stack.last, top.indent == p.indentLength { stack.removeLast() }
                    stack.append((p.indentLength, nil))
                }
            }
            let next = NSMaxRange(info.enclosingRange)
            if next == loc || next > ns.length || info.enclosingRange.length == info.range.length { break }
            loc = next
        }
        return edits
    }

    // MARK: Inline toggles

    public static func toggleInline(_ style: InlineStyle, in ns: NSString, selection: NSRange) -> EditResult? {
        let info = TextLines.lineRange(in: ns, at: selection.location)
        var selection = selection
        // A whole-line selection (triple click) includes the line break: style just the content.
        if NSMaxRange(selection) > NSMaxRange(info.range), NSMaxRange(selection) <= NSMaxRange(info.enclosingRange) {
            selection.length = NSMaxRange(info.range) - selection.location
        }
        guard NSMaxRange(selection) <= NSMaxRange(info.range) else { return nil }  // single line only
        let lineStart = info.range.location
        let parsed = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
        let rel = NSRange(location: selection.location - lineStart, length: selection.length)
        let d = style.delimiter
        let dl = (d as NSString).length
        // Remove an existing span that contains the selection.
        if let span = parsed.spans.last(where: { s in
            s.style == style && (
                (rel.location >= s.contentRange.location && NSMaxRange(rel) <= NSMaxRange(s.contentRange)) ||
                NSEqualRanges(rel, s.range))
        }) {
            let edits = [
                TextEdit(range: NSRange(location: lineStart + span.openRange.location, length: span.openRange.length), replacement: ""),
                TextEdit(range: NSRange(location: lineStart + span.closeRange.location, length: span.closeRange.length), replacement: ""),
            ]
            var sel = mapSelection(selection, through: edits)
            if NSEqualRanges(rel, span.range) { sel = NSRange(location: lineStart + span.range.location, length: span.contentRange.length) }
            return EditResult(edits: edits, selection: sel)
        }
        if selection.length == 0 {
            return EditResult(edits: [TextEdit(range: selection, replacement: d + d)], selection: NSRange(location: selection.location + dl, length: 0))
        }
        let edits = [
            TextEdit(range: NSRange(location: selection.location, length: 0), replacement: d),
            TextEdit(range: NSRange(location: NSMaxRange(selection), length: 0), replacement: d),
        ]
        return EditResult(edits: edits, selection: NSRange(location: selection.location + dl, length: selection.length))
    }

    // MARK: Checkboxes

    /// When the caret line starts with a non-canonical checkbox marker, rewrite it to `- [ ] ` / `- [x] `.
    public static func checkboxNormalization(in ns: NSString, selection: NSRange) -> EditResult? {
        let info = TextLines.lineRange(in: ns, at: selection.location)
        let p = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
        guard let m = p.marker, case .checkbox(let checked) = m.kind, !m.isCanonical else { return nil }
        let r = NSRange(location: info.range.location + m.range.location, length: m.range.length)
        let edits = [TextEdit(range: r, replacement: checked ? "- [x] " : "- [ ] ")]
        return EditResult(edits: edits, selection: mapSelection(selection, through: edits))
    }

    /// Toggles the checkbox on the line at `location`; writes the canonical form.
    public static func toggleCheckbox(in ns: NSString, lineAt location: Int) -> TextEdit? {
        let info = TextLines.lineRange(in: ns, at: location)
        let p = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
        guard let m = p.marker, case .checkbox(let checked) = m.kind else { return nil }
        return TextEdit(range: NSRange(location: info.range.location + m.range.location, length: m.range.length),
                        replacement: checked ? "- [ ] " : "- [x] ")
    }

    // MARK: Paste

    public static func sanitizePaste(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n")
         .replacingOccurrences(of: "\r", with: "\n")
         .replacingOccurrences(of: "\t", with: indentUnit)
    }
}
