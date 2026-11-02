import AppKit
import JotCore

/// The one styling engine. Applies display attributes to a text storage for a range of lines.
/// Characters are never changed here; only attributes.
@MainActor
public final class MarkdownStyler {
    public var theme: EditorTheme

    public init(theme: EditorTheme) { self.theme = theme }

    // MARK: Whole document / line ranges

    public func styleAll(_ storage: NSTextStorage, selection: NSRange?) {
        style(storage, lineRange: NSRange(location: 0, length: storage.length), selection: selection)
    }

    /// Restyles every line intersecting `range`. Preserves `.jotCollapsed`; `.jotFolded` is reapplied by the caller.
    /// `keepTokens`: reuse code tokens across calls within one edit pass (the caller clears them
    /// with `endPass()`); otherwise each call tokenizes afresh.
    public func style(_ storage: NSTextStorage, lineRange range: NSRange, selection: NSRange?, keepTokens: Bool = false) {
        let ns = storage.string as NSString
        let full = ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length))))
        let blocks = CodeBlocks.find(in: ns)
        if !keepTokens { tokenCache = [:] }
        defer { if !keepTokens { tokenCache = [:] } }
        storage.beginEditing()
        var loc = full.location
        repeat {
            let info = TextLines.lineRange(in: ns, at: loc)
            styleLine(storage, ns: ns, info: info, selection: selection, blocks: blocks)
            let next = NSMaxRange(info.enclosingRange)
            if next == loc || next >= NSMaxRange(full) { break }
            loc = next
        } while loc < ns.length
        storage.endEditing()
        Self.invalidateGlyphs(storage, full)
    }

    // MARK: Syntax highlighting

    /// Lexers per block start, valid during one style pass (a block is scanned at most once per pass).
    private var tokenCache: [Int: SyntaxLexer] = [:]
    /// Ends an edit pass started with `style(…, keepTokens: true)`.
    public func endPass() { tokenCache = [:] }

    /// Tokens of `block` overlapping `range` (lexed lazily up to the range end).
    func tokens(for block: CodeBlock, ns: NSString, in range: NSRange) -> [CodeToken] {
        var lexer = tokenCache[block.open.location]
        if let l = lexer, let from = l.emittingFrom, from > range.location { lexer = nil }  // asked for an earlier line: restart
        if lexer == nil { lexer = SyntaxLexer(ns, block: block); tokenCache[block.open.location] = lexer }
        guard let lexer else { return [] }
        lexer.advance(to: NSMaxRange(range), emitFrom: range.location)
        return Self.tokens(lexer.tokens, in: range)
    }

    /// Tokens of `tokens` (sorted) clipped to `range`.
    static func tokens(_ tokens: [CodeToken], in range: NSRange) -> [CodeToken] {
        // Binary search for the first token ending after range.location.
        var lo = 0, hi = tokens.count
        while lo < hi { let m = (lo + hi) / 2; if NSMaxRange(tokens[m].range) <= range.location { lo = m + 1 } else { hi = m } }
        var out: [CodeToken] = []
        var i = lo
        while i < tokens.count, tokens[i].range.location < NSMaxRange(range) {
            let r = NSIntersectionRange(tokens[i].range, range)
            if r.length > 0 { out.append(CodeToken(tokens[i].kind, r)) }
            i += 1
        }
        return out
    }

    /// After an edit inside a highlighted code block, later lines of that block may change color
    /// (an opened `/*` or `"""`). Uses that block's tokens and restyles the following lines whose
    /// token runs differ from storage, stopping at the first line that matches including its line
    /// break (a token crossing the break marks "still inside a comment/string", so a matching
    /// line ends in the same state and nothing after it can change).
    public func refreshSyntax(_ storage: NSTextStorage, after range: NSRange) {
        let ns = storage.string as NSString
        let blocks = CodeBlocks.find(in: ns)
        let at = min(max(0, NSMaxRange(range) - 1), ns.length)
        guard let block = blocks.last(where: { $0.open.location <= at && NSMaxRange($0.range) > at }),
              SyntaxHighlight.language(for: block.language(in: ns)) != nil else { return }
        let end = min(block.close?.location ?? ns.length, ns.length)
        var loc = NSMaxRange(range)
        var changed: NSRange?
        storage.beginEditing()
        while loc < end {
            let info = TextLines.lineRange(in: ns, at: loc)
            let want = tokens(for: block, ns: ns, in: info.enclosingRange).map { [$0.kind.rawValue, $0.range.location, $0.range.length] }
            var have: [[Int]] = []
            storage.enumerateAttribute(.jotSyntax, in: info.enclosingRange) { v, r, _ in if let k = v as? Int { have.append([k, r.location, r.length]) } }
            if want == have { break }
            styleCodeLine(storage, ns: ns, info: info, role: .content, blocks: blocks)
            changed = changed.map { NSUnionRange($0, info.enclosingRange) } ?? info.enclosingRange
            let next = NSMaxRange(info.enclosingRange)
            if next == loc { break }
            loc = next
        }
        storage.endEditing()
        if let changed { Self.invalidateGlyphs(storage, changed) }
    }

    /// Attribute-only edits don't reliably regenerate glyphs, and hiding works through glyph
    /// properties, so force glyph + layout invalidation wherever hidden/folded state may change.
    static func invalidateGlyphs(_ storage: NSTextStorage, _ range: NSRange) {
        let r = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        for lm in storage.layoutManagers {
            lm.invalidateGlyphs(forCharacterRange: r, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: r, actualCharacterRange: nil)
            lm.invalidateDisplay(forCharacterRange: r)
        }
    }

    func paragraphStyle(headIndent: CGFloat, role: LineRole = .body) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = theme.lineHeightMultiple(for: role)
        p.headIndent = headIndent
        p.paragraphSpacing = theme.paragraphSpacing(for: role)
        p.paragraphSpacingBefore = theme.paragraphSpacingBefore(for: role)
        return p
    }

    /// Title rule: line 0 is always the title, styled once at title size whatever it is.
    /// - `# T` / `## T` on line 0: the marker hides like any heading marker, but the line gets
    ///   title styling only (no heading size stacked on top).
    /// - A list item on line 0 (`- [ ] milk`): the text gets title styling and the marker keeps
    ///   behaving as a marker (drawn at the title size, clickable, Return continues the list).
    ///   The first line is the note's name on disk either way, so it always reads as the title.
    /// Other lines: `#`…`######` + space → heading 1…6, everything else body.
    static func role(_ parsed: ParsedLine, lineStart: Int) -> LineRole {
        if lineStart == 0 { return .title }
        if let l = parsed.heading?.level { return .heading(l) }
        return .body
    }

    /// Paragraph style of a code line: tight lines, spacing only around the block (outside the
    /// panel, which the layout manager insets by these spacings).
    func codeParagraphStyle(_ role: CodeLineRole, lastLine: Bool) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        // The opening fence's extra line height is the panel's top padding; the panel reaches
        // `codePanelBottomPadding` into the closing fence's spacing for the bottom padding.
        p.lineHeightMultiple = role == .content ? 1.22 : role == .openingFence ? 1.45 : 1.1
        p.paragraphSpacingBefore = role == .openingFence ? EditorTheme.codeSpacingAround : 0
        p.paragraphSpacing = (role == .closingFence || lastLine) ? EditorTheme.codeSpacingAround + EditorTheme.codePanelBottomPadding : 0
        return p
    }

    /// Code lines: mono, literal (no list / heading / inline / checkbox styling, nothing hidden,
    /// never foldable or collapsed). Fences small and dim, kept visible.
    func styleCodeLine(_ storage: NSTextStorage, ns: NSString, info: LineInfo, role: CodeLineRole, blocks: [CodeBlock]) {
        let colors = theme.colors
        let fence = role != .content
        let blockStart = blocks.last(where: { $0.open.location <= info.range.location })?.open.location ?? info.range.location
        let lastLine = NSMaxRange(info.enclosingRange) >= ns.length
        storage.setAttributes([.font: fence ? theme.codeFenceFont : theme.codeFont,
                               .foregroundColor: fence ? colors.secondaryInk : colors.ink,
                               .paragraphStyle: codeParagraphStyle(role, lastLine: lastLine),
                               .jotCode: NSNumber(value: blockStart)], range: info.enclosingRange)
        // Highlighting: attributes only, from the block's tokens (state carried from the block start).
        guard role == .content, info.enclosingRange.length > 0,
              let block = blocks.last(where: { $0.open.location <= info.range.location }),
              SyntaxHighlight.language(for: block.language(in: ns)) != nil else { return }
        // Includes the line break when a token crosses it (see refreshSyntax).
        for t in tokens(for: block, ns: ns, in: info.enclosingRange) {
            storage.addAttributes([.foregroundColor: EditorColors.syntax(t.kind), .jotSyntax: t.kind.rawValue], range: t.range)
        }
    }

    /// Typing attributes for a caret on a code line (so an empty code line has the code line height).
    func codeTypingAttributes() -> [NSAttributedString.Key: Any] {
        [.font: theme.codeFont, .foregroundColor: theme.colors.ink, .paragraphStyle: codeParagraphStyle(.content, lastLine: false)]
    }

    /// Line 0 is the title: a `---` there is title text, not a rule.
    static func parseForDisplay(_ line: NSString, lineStart: Int) -> ParsedLine {
        var p = MarkdownParser.parse(line)
        if lineStart == 0, p.isRule { p = MarkdownParser.plainText(line) }
        return p
    }

    func styleLine(_ storage: NSTextStorage, ns: NSString, info: LineInfo, selection: NSRange?, blocks: [CodeBlock]) {
        let lineStart = info.range.location
        if let codeRole = CodeBlocks.role(ofLineAt: lineStart, in: blocks) {
            styleCodeLine(storage, ns: ns, info: info, role: codeRole, blocks: blocks)
            return
        }
        let lineNS = ns.substring(with: info.range) as NSString
        let parsed = Self.parseForDisplay(lineNS, lineStart: lineStart)
        let role = Self.role(parsed, lineStart: lineStart)
        let colors = theme.colors
        if parsed.isRule {
            // Thematic break: characters in secondary ink (hidden unless revealed), hairline drawn
            // by the layout manager. Value = line start, so consecutive rules stay separate runs.
            storage.setAttributes([.font: theme.font, .foregroundColor: colors.secondaryInk,
                                   .paragraphStyle: paragraphStyle(headIndent: 0, role: .body),
                                   .jotRule: NSNumber(value: lineStart)], range: info.enclosingRange)
            applyHidden(storage, parsed: parsed, lineStart: lineStart, selection: selection)
            return
        }
        let wasCollapsed = info.enclosingRange.length > 0 && storage.attribute(.jotCollapsed, at: info.enclosingRange.location, effectiveRange: nil) != nil

        let baseFont = theme.font(for: role)
        var checked = false
        if let m = parsed.marker, case .checkbox(let c) = m.kind { checked = c }
        // Checked items and h6 read quieter.
        let textColor: NSColor = (checked || role == .heading(6)) ? colors.secondaryInk : colors.ink
        let markerWidth = parsed.marker.map { theme.markerWidth(for: $0.kind, lineFont: baseFont) } ?? 0

        // Indent width: an indent level (2 spaces) is drawn at the natural width of those two
        // spaces in this line's font, so the indent on screen matches the characters on disk.
        let spaceW = theme.width(" ", baseFont)
        let indentStep = theme.indentStep(for: baseFont)
        let spaceKern = indentStep / 2 - spaceW
        var headIndent = CGFloat(parsed.indentLength) * indentStep / 2
        if parsed.marker != nil { headIndent += markerVisualWidth(parsed, lineNS: lineNS, font: baseFont, markerWidth: markerWidth) }
        // Quotes (not the title: a `> ` title just hides its marker like `# `): text indented past the bar.
        let quoteBody = parsed.isQuote && lineStart > 0
        if quoteBody { headIndent = theme.quoteIndent }

        let para = paragraphStyle(headIndent: headIndent, role: role)
        if quoteBody, let m = para.mutableCopy() as? NSMutableParagraphStyle {
            m.firstLineHeadIndent = headIndent
            storage.setAttributes([.font: baseFont, .foregroundColor: textColor, .paragraphStyle: m, .jotQuote: true], range: info.enclosingRange)
        } else {
            storage.setAttributes([.font: baseFont, .foregroundColor: textColor, .paragraphStyle: para], range: info.enclosingRange)
        }
        if wasCollapsed { storage.addAttribute(.jotCollapsed, value: true, range: info.enclosingRange) }
        if let q = parsed.quote {
            storage.addAttribute(.foregroundColor, value: colors.secondaryInk, range: NSRange(location: lineStart + q.location, length: q.length))
        }

        if parsed.indentLength > 0 {
            storage.addAttribute(.kern, value: spaceKern, range: NSRange(location: lineStart, length: parsed.indentLength))
        }
        if let h = parsed.heading {
            // Visible only while revealed (hidden glyphs otherwise, see applyHidden).
            storage.addAttribute(.foregroundColor, value: colors.secondaryInk, range: NSRange(location: lineStart + h.range.location, length: h.range.length))
        }
        if let m = parsed.marker {
            let mr = NSRange(location: lineStart + m.range.location, length: m.range.length)
            switch m.kind {
            case .bullet, .checkbox:
                let deco: MarkerDecoration
                if case .checkbox(let c) = m.kind { deco = c ? .checked : .unchecked } else { deco = .bullet }
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: mr)
                storage.addAttribute(.jotMarker, value: deco.rawValue, range: mr)
                // Squeeze/stretch the marker characters to a fixed visual width.
                let natural = theme.width(lineNS.substring(with: m.range), baseFont)
                let kern = (markerWidth - natural) / CGFloat(m.range.length)
                storage.addAttribute(.kern, value: kern, range: mr)
            case .numbered:
                storage.addAttribute(.foregroundColor, value: colors.secondaryInk, range: mr)
                let natural = theme.width(lineNS.substring(with: m.range), baseFont)
                if natural < markerWidth {
                    storage.addAttribute(.kern, value: markerWidth - natural, range: NSRange(location: NSMaxRange(mr) - 1, length: 1))
                }
            }
        }

        // Foldable heading (not the title): the next line exists and isn't a same-or-higher heading.
        // The chevron sits on the line's first character (the hidden `#`), in the gutter.
        if let h = parsed.heading, lineStart > 0, NSMaxRange(info.enclosingRange) < ns.length,
           info.enclosingRange.length > info.range.length {
            let next = TextLines.lineRange(in: ns, at: NSMaxRange(info.enclosingRange))
            let nh = CodeBlocks.role(ofLineAt: next.range.location, in: blocks) == nil
                ? MarkdownParser.parseHeading(ns.substring(with: next.range) as NSString) : nil
            if !(nh.map { $0.level <= h.level } ?? false) {
                storage.addAttribute(.jotFoldable, value: NSNumber(value: wasCollapsed), range: NSRange(location: lineStart, length: 1))
            }
        }
        // Foldable: next line is non-blank and deeper.
        if let m = parsed.marker, NSMaxRange(info.enclosingRange) < ns.length {
            let next = TextLines.lineRange(in: ns, at: NSMaxRange(info.enclosingRange))
            if next.range.location > lineStart {
                let np = MarkdownParser.parse(ns.substring(with: next.range) as NSString)
                if !np.isBlank, np.indentLength > parsed.indentLength {
                    storage.addAttribute(.jotFoldable, value: NSNumber(value: wasCollapsed), range: NSRange(location: lineStart + m.range.location, length: 1))
                }
            }
        }

        // Inline spans, on top of the line's base font (so bold in a heading is heavier than the heading).
        let baseWeight = EditorTheme.weight(of: baseFont)
        for s in parsed.spans {
            let content = NSRange(location: lineStart + s.contentRange.location, length: s.contentRange.length)
            switch s.style {
            case .bold, .italic:
                storage.enumerateAttributes(in: content) { attrs, r, _ in
                    let f = (attrs[.font] as? NSFont) ?? baseFont
                    let traits = NSFontManager.shared.traits(of: f)
                    let bold = s.style == .bold || EditorTheme.weight(of: f) > baseWeight + 0.05
                    let italic = s.style == .italic || traits.contains(.italicFontMask) || attrs[.obliqueness] != nil
                    let styled = theme.font(base: baseFont, bold: bold, italic: italic)
                    storage.addAttribute(.font, value: styled.font, range: r)
                    if styled.needsOblique { storage.addAttribute(.obliqueness, value: 0.2, range: r) }
                }
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: content)
            case .code:
                storage.addAttribute(.font, value: theme.inlineCodeFont(for: baseFont), range: content)
                storage.removeAttribute(.obliqueness, range: content)
            case .link, .url:
                // Accent text with a subtle underline; the `[`, `](url)` hide like other delimiters.
                storage.addAttributes([.foregroundColor: colors.accent,
                                       .underlineStyle: NSUnderlineStyle.single.rawValue,
                                       .underlineColor: EditorColors.alpha(colors.accent, 0.4)], range: content)
            }
            for d in [s.openRange, s.closeRange] {
                storage.addAttribute(.foregroundColor, value: colors.secondaryInk, range: NSRange(location: lineStart + d.location, length: d.length))
            }
        }
        applyHidden(storage, parsed: parsed, lineStart: lineStart, selection: selection)
    }

    func markerVisualWidth(_ p: ParsedLine, lineNS: NSString, font: NSFont, markerWidth: CGFloat) -> CGFloat {
        guard let m = p.marker else { return 0 }
        if case .numbered = m.kind { return max(markerWidth, theme.width(lineNS.substring(with: m.range), font)) }
        return markerWidth
    }

    // MARK: Inline / heading marker hiding

    func applyHidden(_ storage: NSTextStorage, parsed: ParsedLine, lineStart: Int, selection: NSRange?) {
        storage.removeAttribute(.jotHidden, range: NSRange(location: lineStart, length: parsed.length))
        for r in InlineReveal.hiddenMarkerRanges(parsed, lineStart: lineStart, selection: selection) {
            storage.addAttribute(.jotHidden, value: true, range: r)
        }
    }

    /// Recomputes only the hidden-marker attribute for the lines intersecting `range`.
    /// Only touches storage where the hidden set actually changes, so layout isn't invalidated needlessly.
    public func updateReveal(_ storage: NSTextStorage, lines range: NSRange, selection: NSRange?) {
        let ns = storage.string as NSString
        guard range.location <= ns.length else { return }
        let full = ns.lineRange(for: NSRange(location: range.location, length: min(range.length, ns.length - range.location)))
        var loc = full.location
        var began = false
        let blocks = CodeBlocks.find(in: ns)
        repeat {
            let info = TextLines.lineRange(in: ns, at: loc)
            var parsed = MarkdownParser.parse(ns, line: info, blocks: blocks)
            if info.range.location == 0, parsed.isRule { parsed = MarkdownParser.plainText(ns.substring(with: info.range) as NSString) }
            if !parsed.spans.isEmpty || parsed.heading != nil || parsed.quote != nil || parsed.isRule {
                let want = InlineReveal.hiddenMarkerRanges(parsed, lineStart: info.range.location, selection: selection)
                var have: [NSRange] = []
                storage.enumerateAttribute(.jotHidden, in: info.range) { v, r, _ in if v != nil { have.append(r) } }
                if mergedRanges(want) != have {
                    if !began { storage.beginEditing(); began = true }
                    applyHidden(storage, parsed: parsed, lineStart: info.range.location, selection: selection)
                }
            }
            let next = NSMaxRange(info.enclosingRange)
            if next == loc || next >= NSMaxRange(full) { break }
            loc = next
        } while loc < ns.length
        if began { storage.endEditing(); Self.invalidateGlyphs(storage, full) }
    }

    func mergedRanges(_ rs: [NSRange]) -> [NSRange] {
        var out: [NSRange] = []
        for r in rs.sorted(by: { $0.location < $1.location }) {
            if let last = out.last, NSMaxRange(last) == r.location { out[out.count - 1].length += r.length } else { out.append(r) }
        }
        return out
    }

    // MARK: Folding

    /// Current `.jotFolded` runs.
    func foldedRuns(_ storage: NSTextStorage) -> [NSRange] {
        var out: [NSRange] = []
        storage.enumerateAttribute(.jotFolded, in: NSRange(location: 0, length: storage.length)) { v, r, _ in if v != nil { out.append(r) } }
        return out
    }

    /// Ranges that should be folded given the `.jotCollapsed` lines in storage.
    func desiredFolds(_ storage: NSTextStorage) -> [NSRange] {
        let ns = storage.string as NSString
        var out: [NSRange] = []
        storage.enumerateAttribute(.jotCollapsed, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            guard v != nil else { return }
            var loc = r.location
            while loc < NSMaxRange(r) {
                let info = TextLines.lineRange(in: ns, at: loc)
                if let h = Self.childrenRange(ns, parent: info) { out.append(h) }
                let next = NSMaxRange(info.enclosingRange)
                if next == loc { break }
                loc = next
            }
        }
        return mergedRanges(out.sorted { $0.location < $1.location }.reduce(into: [NSRange]()) { acc, r in
            if let last = acc.last, NSMaxRange(last) >= NSMaxRange(r) { return }  // nested inside an outer fold
            if let last = acc.last, NSMaxRange(last) > r.location { acc[acc.count - 1] = NSUnionRange(last, r) } else { acc.append(r) }
        })
    }

    /// Range of the children lines of `parent` (from first child start to the start of the next sibling).
    /// Code lines never get `.jotCollapsed` (styleCodeLine drops it), so a parent here is never a
    /// code line; and a fence sits at column 0, so the scan stops before any code block.
    static func childrenRange(_ ns: NSString, parent: LineInfo) -> NSRange? {
        let p = MarkdownParser.parse(ns.substring(with: parent.range) as NSString)
        if p.isHeading { return Collapse.headingChildren(ns, parent: parent, blocks: CodeBlocks.find(in: ns)) }
        guard p.isListItem else { return nil }
        var end = NSMaxRange(parent.enclosingRange)
        let start = end
        while end < ns.length {
            let info = TextLines.lineRange(in: ns, at: end)
            let c = MarkdownParser.parse(ns.substring(with: info.range) as NSString)
            guard !c.isBlank, c.indentLength > p.indentLength else { break }
            end = NSMaxRange(info.enclosingRange)
            if info.enclosingRange.length == 0 { break }
        }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// Reapplies `.jotFolded` only when the desired set differs from what's in storage.
    @discardableResult
    public func refreshFolds(_ storage: NSTextStorage) -> Bool {
        let want = desiredFolds(storage)
        let have = foldedRuns(storage)
        guard want != have else { return false }
        storage.beginEditing()
        for r in have { storage.removeAttribute(.jotFolded, range: r) }
        for r in want { storage.addAttribute(.jotFolded, value: true, range: r) }
        storage.endEditing()
        for r in have + want { Self.invalidateGlyphs(storage, NSRange(location: max(0, r.location - 1), length: r.length + 2)) }
        return true
    }
}
