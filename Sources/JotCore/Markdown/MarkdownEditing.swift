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

    /// Return key handling for list items, quotes and code. Returns nil to let the default newline happen.
    public static func returnEdit(in ns: NSString, selection: NSRange, unit: String = indentUnit) -> EditResult? {
        guard selection.length == 0 else { return nil }
        let caret = selection.location
        let info = TextLines.lineRange(in: ns, at: caret)
        let rel = caret - info.range.location
        if CodeBlocks.role(ofLineAt: info.range.location, in: CodeBlocks.find(in: ns)) != nil {
            // Code: a newline keeping the line's leading whitespace (up to the caret); never a list.
            let line = ns.substring(with: info.range) as NSString
            var k = 0
            while k < rel, k < line.length, MarkdownParser.isSpace(line.character(at: k)) { k += 1 }
            let ins = "\n" + line.substring(to: k)
            return EditResult(edits: [TextEdit(range: selection, replacement: ins)], selection: NSRange(location: caret + (ins as NSString).length, length: 0))
        }
        let parsed = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
        if parsed.isQuote {
            guard rel >= parsed.contentStart else { return nil }
            if parsed.isContentEmpty {
                // Empty quote line: remove the marker, ending the quote.
                return EditResult(edits: [TextEdit(range: NSRange(location: info.range.location, length: parsed.contentStart), replacement: "")],
                                  selection: NSRange(location: info.range.location, length: 0))
            }
            let ins = "\n> "
            return EditResult(edits: [TextEdit(range: selection, replacement: ins)], selection: NSRange(location: caret + 3, length: 0))
        }
        guard let marker = parsed.marker else {
            // Keep indentation on plain indented lines.
            guard parsed.indentLength > 0, !parsed.isBlank, rel >= parsed.indentLength else { return nil }
            let ins = "\n" + String(repeating: " ", count: parsed.indentLength)
            return EditResult(edits: [TextEdit(range: selection, replacement: ins)], selection: NSRange(location: caret + (ins as NSString).length, length: 0))
        }
        guard rel >= parsed.contentStart else { return nil }
        if parsed.isContentEmpty {
            // Empty nested item: step out one level, keeping the marker.
            if parsed.indentLength > 0 {
                let r = outdent(in: ns, selection: selection, unit: unit)
                if !r.edits.isEmpty { return r }
            }
            // Empty top-level item: remove the marker, ending the list.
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

    /// Tab. List/plain lines indent by one level (`unit`, the Tab size setting) from the line start.
    /// In code, a caret inserts one unit at the caret and a selection indents its content lines by one unit; fence lines
    /// and quote lines are left alone (an indented fence or `>` would stop being one).
    public static func indent(in ns: NSString, selection: NSRange, unit indentUnit: String = indentUnit) -> EditResult {
        let lines = selectedLines(in: ns, selection: selection)
        let blocks = CodeBlocks.find(in: ns)
        if selection.length == 0, let role = CodeBlocks.role(ofLineAt: lines[0].range.location, in: blocks) {
            guard role == .content else { return EditResult(edits: [], selection: selection) }
            let edits = [TextEdit(range: selection, replacement: indentUnit)]
            return EditResult(edits: edits, selection: mapSelection(selection, through: edits))
        }
        var edits: [TextEdit] = []
        for l in lines {
            let s = ns.substring(with: l.range) as NSString
            if let role = CodeBlocks.role(ofLineAt: l.range.location, in: blocks) {
                if role == .content { edits.append(TextEdit(range: NSRange(location: l.range.location, length: 0), replacement: indentUnit)) }
                continue
            }
            let parsed = MarkdownParser.parse(s)
            if parsed.isQuote { continue }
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

    /// Shift-Tab. Removes up to one indent unit of leading spaces (in code: never tabs, no renumbering).
    public static func outdent(in ns: NSString, selection: NSRange, unit: String = indentUnit) -> EditResult {
        let lines = selectedLines(in: ns, selection: selection)
        let blocks = CodeBlocks.find(in: ns)
        var edits: [TextEdit] = []
        for l in lines {
            let s = ns.substring(with: l.range) as NSString
            var k = 0
            while k < unit.utf16.count, k < s.length, s.character(at: k) == 0x20 { k += 1 }
            if CodeBlocks.role(ofLineAt: l.range.location, in: blocks) != nil {
                if k > 0 { edits.append(TextEdit(range: NSRange(location: l.range.location, length: k), replacement: "")) }
                continue
            }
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

    public static func sanitizePaste(_ s: String, unit: String = indentUnit) -> String {
        normalizeLineEndings(s).replacingOccurrences(of: "\t", with: unit)
    }

    /// Paste into a code block: verbatim except CRLF / CR → LF (tabs stay tabs).
    public static func sanitizePaste(_ s: String, inCode: Bool, unit: String = indentUnit) -> String {
        inCode ? normalizeLineEndings(s) : sanitizePaste(s, unit: unit)
    }

    public static func normalizeLineEndings(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: Slash commands

    public enum SlashCommand: String, CaseIterable, Sendable { case code, quote }

    /// The command a line's text would trigger: exactly `/code` or `/quote` (case-insensitive).
    public static func slashCommand(named text: String) -> SlashCommand? {
        let t = text.lowercased()
        return SlashCommand.allCases.first { "/" + $0.rawValue == t }
    }

    /// After `inserted` ("\n" or " ") was inserted at `location` (post-edit coordinates): when the
    /// text before it on its line is exactly `/code` or `/quote` at column 0 and it ended the line,
    /// replaces the command and the inserted character. `/code` → an empty fenced block with the
    /// caret on its content line; `/quote` → `> `. Never inside a code block, never on line 0.
    public static func slashCommandEdit(in ns: NSString, insertedAt location: Int, inserted: String) -> EditResult? {
        guard inserted == "\n" || inserted == " ", location < ns.length,
              ns.substring(with: NSRange(location: location, length: 1)) == inserted else { return nil }
        let line = TextLines.lineRange(in: ns, at: location)
        let start = line.range.location
        guard start > 0, location > start else { return nil }
        if inserted == " " { guard location + 1 == NSMaxRange(line.range) else { return nil } }
        else { guard location == NSMaxRange(line.range) else { return nil } }
        guard let cmd = slashCommand(named: ns.substring(with: NSRange(location: start, length: location - start))),
              CodeBlocks.role(ofLineAt: start, in: CodeBlocks.find(in: ns)) == nil else { return nil }
        let r = NSRange(location: start, length: location + 1 - start)
        switch cmd {
        case .code: return EditResult(edits: [TextEdit(range: r, replacement: "```\n\n```")], selection: NSRange(location: start + 4, length: 0))
        case .quote: return EditResult(edits: [TextEdit(range: r, replacement: "> ")], selection: NSRange(location: start + 2, length: 0))
        }
    }

    // MARK: Blocks (menu commands)

    /// Format → Code Block. A selection: fences around the selected lines. A caret on an empty
    /// line: an empty block there; a caret on a line with text: an empty block on a new line after
    /// it. The title line is never put in a block. Nil inside an existing code block.
    public static func insertCodeBlock(in ns: NSString, selection: NSRange) -> EditResult? {
        let blocks = CodeBlocks.find(in: ns)
        let lines = selectedLines(in: ns, selection: selection)
        guard !lines.contains(where: { CodeBlocks.role(ofLineAt: $0.range.location, in: blocks) != nil }) else { return nil }
        let body = lines.filter { $0.range.location > 0 }
        if selection.length > 0, let first = body.first, let last = body.last {
            let edits = [TextEdit(range: NSRange(location: first.range.location, length: 0), replacement: "```\n"),
                         TextEdit(range: NSRange(location: NSMaxRange(last.range), length: 0), replacement: "\n```")]
            return EditResult(edits: edits, selection: mapSelection(selection, through: edits))
        }
        let line = lines[lines.count - 1]
        if line.range.location > 0, line.range.length == 0 {
            return EditResult(edits: [TextEdit(range: line.range, replacement: "```\n\n```")],
                              selection: NSRange(location: line.range.location + 4, length: 0))
        }
        let at = NSMaxRange(line.range)
        return EditResult(edits: [TextEdit(range: NSRange(location: at, length: 0), replacement: "\n```\n\n```")],
                          selection: NSRange(location: at + 5, length: 0))
    }

    /// Format → Quote: toggles `> ` on the selected lines (all quoted → unquote, else quote the
    /// rest). Skips the title line and code lines; nil when nothing is left.
    public static func toggleQuote(in ns: NSString, selection: NSRange) -> EditResult? {
        let blocks = CodeBlocks.find(in: ns)
        let lines = selectedLines(in: ns, selection: selection).filter {
            $0.range.location > 0 && CodeBlocks.role(ofLineAt: $0.range.location, in: blocks) == nil
        }
        guard !lines.isEmpty else { return nil }
        let parsed = lines.map { MarkdownParser.parse(ns.substring(with: $0.range) as NSString) }
        var edits: [TextEdit] = []
        if parsed.allSatisfy(\.isQuote) {
            for (l, p) in zip(lines, parsed) { edits.append(TextEdit(range: NSRange(location: l.range.location, length: p.quote!.length), replacement: "")) }
        } else {
            for (l, p) in zip(lines, parsed) where !p.isQuote {
                // A bare ">" line becomes "> " rather than "> >".
                edits.append(TextEdit(range: NSRange(location: l.range.location, length: 0), replacement: "> "))
            }
        }
        return EditResult(edits: edits, selection: mapSelection(selection, through: edits))
    }

    // MARK: Links

    /// ⌘K. A selection on one line → `[selection]()` with the caret between the parens; no
    /// selection → `[]()` with the caret inside the brackets. Nil in code or across lines.
    public static func insertLink(in ns: NSString, selection: NSRange) -> EditResult? {
        let info = TextLines.lineRange(in: ns, at: selection.location)
        var sel = selection
        // A whole-line selection (triple click) includes the line break: link just the content.
        if NSMaxRange(sel) > NSMaxRange(info.range), NSMaxRange(sel) <= NSMaxRange(info.enclosingRange) {
            sel.length = NSMaxRange(info.range) - sel.location
        }
        guard NSMaxRange(sel) <= NSMaxRange(info.range),
              CodeBlocks.role(ofLineAt: info.range.location, in: CodeBlocks.find(in: ns)) == nil,
              !inInlineCode(ns, line: info, range: sel) else { return nil }
        if sel.length == 0 {
            return EditResult(edits: [TextEdit(range: sel, replacement: "[]()")], selection: NSRange(location: sel.location + 1, length: 0))
        }
        let edits = [TextEdit(range: NSRange(location: sel.location, length: 0), replacement: "["),
                     TextEdit(range: NSRange(location: NSMaxRange(sel), length: 0), replacement: "]()")]
        return EditResult(edits: edits, selection: NSRange(location: NSMaxRange(sel) + 3, length: 0))
    }

    /// Whether `range` (absolute) touches an inline code span on `line`.
    static func inInlineCode(_ ns: NSString, line: LineInfo, range: NSRange) -> Bool {
        let p = MarkdownParser.parse(ns.substring(with: line.range) as NSString)
        let rel = NSRange(location: range.location - line.range.location, length: range.length)
        return p.spans.contains { $0.style == .code && $0.range.location < NSMaxRange(rel) + (rel.length == 0 ? 1 : 0) && NSMaxRange($0.range) > rel.location }
    }

    /// The pasted string when it is exactly one http(s) URL (surrounding whitespace trimmed).
    public static func pastedLinkURL(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("http://") || t.hasPrefix("https://"), t.count > 8,
              t.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, URL(string: t)?.host != nil else { return nil }
        return t
    }

    /// Paste-to-link: a non-empty single-line selection (not in code) + a pasted URL → `[selection](url)`.
    /// When the selection is exactly the text of an existing `[text](url)` link, its url is replaced.
    /// Nil → paste normally.
    public static func pasteLink(in ns: NSString, selection: NSRange, pasted: String) -> EditResult? {
        guard selection.length > 0, let url = pastedLinkURL(pasted) else { return nil }
        let info = TextLines.lineRange(in: ns, at: selection.location)
        guard NSMaxRange(selection) <= NSMaxRange(info.range),
              CodeBlocks.role(ofLineAt: info.range.location, in: CodeBlocks.find(in: ns)) == nil,
              !inInlineCode(ns, line: info, range: selection) else { return nil }
        let p = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
        let rel = NSRange(location: selection.location - info.range.location, length: selection.length)
        if let link = p.spans.first(where: { $0.style == .link && NSEqualRanges($0.contentRange, rel) }), let u = link.url {
            let edits = [TextEdit(range: NSRange(location: info.range.location + u.location, length: u.length), replacement: url)]
            return EditResult(edits: edits, selection: selection)
        }
        let close = "](" + url + ")"
        let edits = [TextEdit(range: NSRange(location: selection.location, length: 0), replacement: "["),
                     TextEdit(range: NSRange(location: NSMaxRange(selection), length: 0), replacement: close)]
        return EditResult(edits: edits, selection: NSRange(location: NSMaxRange(selection) + 1 + (close as NSString).length, length: 0))
    }

    // MARK: Checkbox command (⌘L)

    /// ⌘L on the caret line / selected lines (not the title, not code) cycles
    /// plain → bullet → checkbox → checked → bullet. Plain and blank lines get `- ` after their
    /// indent; numbered items, headings, quotes and rules are left alone. A selection in mixed
    /// states moves every line to the step after the least advanced one. `checked` = marker
    /// starts (after the edit) that were just checked, for the check animation. Nil when no line qualifies.
    public static func checkboxCommand(in ns: NSString, selection: NSRange) -> (result: EditResult, checked: [Int])? {
        let blocks = CodeBlocks.find(in: ns)
        let lines = selectedLines(in: ns, selection: selection).filter {
            $0.range.location > 0 && CodeBlocks.role(ofLineAt: $0.range.location, in: blocks) == nil
        }
        // 0 plain, 1 bullet, 2 checkbox, 3 checked.
        let items: [(line: LineInfo, parsed: ParsedLine, state: Int)] = lines.compactMap { l in
            let p = MarkdownParser.parse(ns.substring(with: l.range) as NSString)
            if p.isHeading || p.isQuote || p.isRule { return nil }
            guard let m = p.marker else { return (l, p, 0) }
            switch m.kind {
            case .numbered: return nil
            case .bullet: return (l, p, 1)
            case .checkbox(let c): return (l, p, c ? 3 : 2)
            }
        }
        guard let lowest = items.map(\.state).min() else { return nil }
        let allSame = items.allSatisfy { $0.state == lowest }
        let target = allSame && lowest == 3 ? 1 : lowest + 1
        let marker = ["", "- ", "- [ ] ", "- [x] "][target]
        var edits: [TextEdit] = []
        var checkedStarts: [Int] = []
        for (l, p, state) in items where state != target {
            let r = p.marker.map { NSRange(location: l.range.location + $0.range.location, length: $0.range.length) }
                ?? NSRange(location: l.range.location + p.indentLength, length: 0)
            edits.append(TextEdit(range: r, replacement: marker))
            if target == 3 { checkedStarts.append(r.location) }
        }
        guard !edits.isEmpty else { return nil }
        let checked = checkedStarts.map { mapPosition($0, through: edits) }
        return (EditResult(edits: edits, selection: mapSelection(selection, through: edits)), checked)
    }
}
