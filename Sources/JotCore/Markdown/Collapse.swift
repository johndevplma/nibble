import Foundation

public enum Collapse {
    /// Line indexes of the children of the item at `index`: following non-blank lines indented deeper.
    /// Pass lines parsed with block context (`MarkdownParser.parseDocument`): a list-looking line
    /// inside a code block is not an item, and code lines are never children (a fence sits at
    /// column 0, so a scan from an item above it always stops there).
    /// A heading (not line 0) has as children every following line up to the next heading of the
    /// same or a higher level (or the end): sections nest, so collapsing an H1 hides its H2s too.
    /// Blank lines right before that next heading are not children: they keep the gap between
    /// sections when one is collapsed. Headings inside code blocks are no boundary.
    public static func children(of index: Int, in lines: [ParsedLine]) -> Range<Int>? {
        if isHeading(index, in: lines), let level = lines[index].heading?.level {
            var j = index + 1
            while j < lines.count, !(lines[j].heading.map { $0.level <= level } ?? false) || lines[j].isCode { j += 1 }
            // Blank lines separating the section from the next heading stay visible.
            if j < lines.count {
                while j > index + 1, lines[j - 1].isBlank, !lines[j - 1].isCode { j -= 1 }
            }
            return j > index + 1 ? (index + 1)..<j : nil
        }
        guard index < lines.count, lines[index].isListItem, !lines[index].isCode else { return nil }
        let base = lines[index].indentLength
        var j = index + 1
        while j < lines.count, !lines[j].isBlank, !lines[j].isCode, lines[j].indentLength > base { j += 1 }
        return j > index + 1 ? (index + 1)..<j : nil
    }

    /// A heading that can collapse: not the title (line 0), not inside code.
    static func isHeading(_ index: Int, in lines: [ParsedLine]) -> Bool {
        index > 0 && index < lines.count && !lines[index].isCode && lines[index].heading != nil
    }

    /// Whether item `index` may be (persisted as) collapsed: any heading but the title, even with
    /// an empty section (its chevron toggles and the state is kept), or a list item with children.
    public static func isCollapsible(_ index: Int, in lines: [ParsedLine]) -> Bool {
        isHeading(index, in: lines) || children(of: index, in: lines) != nil
    }

    /// Character range of a heading's children (see `children(of:in:)`), from the line after
    /// `parent` to the start of the next same-or-higher heading (less the blank lines before it) or
    /// the end of the document. Fast:
    /// only lines starting with `#` are looked at. Nil for line 0, code lines and empty sections.
    public static func headingChildren(_ ns: NSString, parent: LineInfo, blocks: [CodeBlock]) -> NSRange? {
        guard parent.range.location > 0, CodeBlocks.role(ofLineAt: parent.range.location, in: blocks) == nil,
              let level = MarkdownParser.parse(ns.substring(with: parent.range) as NSString).heading?.level else { return nil }
        let start = NSMaxRange(parent.enclosingRange)
        guard start < ns.length, parent.enclosingRange.length > parent.range.length else { return nil }
        var end = ns.length
        var from = start - 1   // the parent's own line break, so a heading right below is found
        while from < ns.length {
            let r = ns.range(of: "\n#", options: .literal, range: NSRange(location: from, length: ns.length - from))
            guard r.location != NSNotFound else { break }
            let ls = r.location + 1
            let line = TextLines.lineRange(in: ns, at: ls)
            if let h = MarkdownParser.parseHeading(ns.substring(with: line.range) as NSString), h.level <= level,
               CodeBlocks.role(ofLineAt: ls, in: blocks) == nil {
                end = ls
                // Leave the blank lines before the next heading visible (see `children(of:in:)`).
                while end > start {
                    let prev = TextLines.lineRange(in: ns, at: end - 1)
                    guard prev.range.location >= start,
                          ns.substring(with: prev.range).trimmingCharacters(in: .whitespaces).isEmpty else { break }
                    end = prev.range.location
                }
                break
            }
            from = ls
        }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// Character range hidden when item `index` is collapsed: from the first child's start to the start
    /// of the line after the last child (or the end of the document).
    public static func hiddenRange(of index: Int, lines: [ParsedLine], infos: [LineInfo]) -> NSRange? {
        guard let kids = children(of: index, in: lines) else { return nil }
        let start = infos[kids.lowerBound].range.location
        let end = NSMaxRange(infos[kids.upperBound - 1].enclosingRange)
        return NSRange(location: start, length: end - start)
    }

    /// Resolves persisted entries to current line indexes (exact index+text first, then the nearest
    /// line with the same text). Entries that no longer match a collapsible item (`isCollapsible`:
    /// a heading, even with an empty section, or a list item with children) are dropped.
    public static func resolve(_ entries: [CollapsedLine], lineTexts: [String], parsed: [ParsedLine]) -> Set<Int> {
        var out = Set<Int>()
        for e in entries {
            if e.line < lineTexts.count, lineTexts[e.line] == e.text, isCollapsible(e.line, in: parsed) {
                out.insert(e.line); continue
            }
            let candidates = lineTexts.indices.filter { lineTexts[$0] == e.text && isCollapsible($0, in: parsed) && !out.contains($0) }
            if let best = candidates.min(by: { abs($0 - e.line) < abs($1 - e.line) }) { out.insert(best) }
        }
        return out
    }

    /// Nested collapsed items inside a collapsed parent are fine; this returns the union of hidden ranges.
    public static func hiddenRanges(collapsed: Set<Int>, lines: [ParsedLine], infos: [LineInfo]) -> [NSRange] {
        collapsed.sorted().compactMap { hiddenRange(of: $0, lines: lines, infos: infos) }
    }
}

public enum InlineReveal {
    /// Whether a span's markers should be shown for the given selection (caret touching or selection overlapping).
    public static func isRevealed(_ spanRange: NSRange, selection: NSRange) -> Bool {
        if selection.length == 0 {
            return selection.location >= spanRange.location && selection.location <= NSMaxRange(spanRange)
        }
        return NSIntersectionRange(spanRange, selection).length > 0
    }

    /// Absolute delimiter ranges to hide for one line: inline delimiters plus a heading's `#…`
    /// or a quote's `> `. A heading / quote marker stays revealed while the selection touches its
    /// line, so it doesn't vanish as you type the heading; it hides once you leave the line. The
    /// title (line 0) keeps the tighter rule — revealed only when the selection touches the marker —
    /// so a note's title stays clean while you edit it. Code lines hide nothing.
    public static func hiddenMarkerRanges(_ line: ParsedLine, lineStart: Int, selection: NSRange?) -> [NSRange] {
        var out: [NSRange] = []
        guard !line.isCode else { return out }
        if line.isRule {
            // The whole `---` hides (a hairline is drawn) unless the selection touches the line.
            let abs = NSRange(location: lineStart, length: line.length)
            if selection.map({ !isRevealed(abs, selection: $0) }) ?? true { out.append(abs) }
            return out
        }
        for m in [line.heading?.range, line.quote].compactMap({ $0 }) {
            let abs = NSRange(location: lineStart + m.location, length: m.length)
            let revealArea = lineStart == 0 ? abs : NSRange(location: lineStart, length: line.length)
            if selection.map({ !isRevealed(revealArea, selection: $0) }) ?? true { out.append(abs) }
        }
        for s in line.spans {
            let abs = NSRange(location: lineStart + s.range.location, length: s.range.length)
            if let sel = selection, isRevealed(abs, selection: sel) { continue }
            for d in [s.openRange, s.closeRange] where d.length > 0 {   // bare URLs hide nothing
                out.append(NSRange(location: lineStart + d.location, length: d.length))
            }
        }
        return out
    }
}
