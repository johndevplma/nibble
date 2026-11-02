import Foundation

public enum Collapse {
    /// Line indexes of the children of the item at `index`: following non-blank lines indented deeper.
    /// Pass lines parsed with block context (`MarkdownParser.parseDocument`): a list-looking line
    /// inside a code block is not an item, and code lines are never children (a fence sits at
    /// column 0, so a scan from an item above it always stops there).
    public static func children(of index: Int, in lines: [ParsedLine]) -> Range<Int>? {
        guard index < lines.count, lines[index].isListItem, !lines[index].isCode else { return nil }
        let base = lines[index].indentLength
        var j = index + 1
        while j < lines.count, !lines[j].isBlank, !lines[j].isCode, lines[j].indentLength > base { j += 1 }
        return j > index + 1 ? (index + 1)..<j : nil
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
    /// line with the same text). Entries that no longer match an item with children are dropped.
    public static func resolve(_ entries: [CollapsedLine], lineTexts: [String], parsed: [ParsedLine]) -> Set<Int> {
        var out = Set<Int>()
        for e in entries {
            if e.line < lineTexts.count, lineTexts[e.line] == e.text, children(of: e.line, in: parsed) != nil {
                out.insert(e.line); continue
            }
            let candidates = lineTexts.indices.filter { lineTexts[$0] == e.text && children(of: $0, in: parsed) != nil && !out.contains($0) }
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

    /// Absolute delimiter ranges to hide for one line: inline delimiters plus a heading's `# `/`## `
    /// or a quote's `> `. A heading / quote marker is revealed when the selection touches
    /// [lineStart, lineStart + markerLength] (caret at either edge or inside it, or a selection
    /// overlapping it), so Backspace at the content start always deletes a visible character.
    /// Code lines hide nothing.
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
            if selection.map({ !isRevealed(abs, selection: $0) }) ?? true { out.append(abs) }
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
