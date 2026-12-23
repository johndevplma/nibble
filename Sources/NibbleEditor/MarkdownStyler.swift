import AppKit
import NibbleCore

/// The one styling engine. Applies display attributes to a text storage for a range of lines.
/// Characters are never changed here; only attributes.
@MainActor
public final class MarkdownStyler {
    public var theme: EditorTheme { didSet { if theme != oldValue { fonts = [:]; widths = [:] } } }

    // MARK: Caches
    //
    // Each keystroke asks for these several times; without the caches every one of them reads the
    // whole note.

    /// Set by an editor that reports every text change (`textChanged`). A styler used on its own
    /// looks everything up afresh.
    var tracksChanges = false
    private var cachedFences: (length: Int, fences: [Int])?
    private var cachedBlocks: (length: Int, blocks: [CodeBlock])?
    /// Whether the text may contain collapsed or folded lines / quotes / truncated blocks or their
    /// footers. True once any was added since the text was loaded, so false means there are none.
    private(set) var mayHaveFolds = true
    private var mayHaveQuotes = true
    private var mayHaveTruncation = true

    /// New, unstyled text: nothing in it is folded, quoted or truncated yet.
    func textLoaded() {
        textChanged()
        guard tracksChanges else { return }
        mayHaveFolds = false; mayHaveQuotes = false; mayHaveTruncation = false
    }

    func textChanged() { cachedFences = nil; cachedBlocks = nil }
    func willAddFolds() { mayHaveFolds = true }

    func fences(_ storage: NSTextStorage) -> [Int] {
        if tracksChanges, let c = cachedFences, c.length == storage.length { return c.fences }
        let f = CodeBlocks.fenceCandidates(in: storage.string as NSString)
        cachedFences = (storage.length, f)
        return f
    }

    func codeBlocks(_ storage: NSTextStorage) -> [CodeBlock] {
        if tracksChanges, let c = cachedBlocks, c.length == storage.length { return c.blocks }
        let b = fences(storage).isEmpty ? [] : CodeBlocks.find(in: storage.string as NSString)
        cachedBlocks = (storage.length, b)
        return b
    }

    private struct FontKey: Hashable { var base: NSFont; var bold: Bool; var italic: Bool }
    private var fonts: [FontKey: (font: NSFont, needsOblique: Bool)] = [:]
    private func inlineFont(base: NSFont, bold: Bool, italic: Bool) -> (font: NSFont, needsOblique: Bool) {
        let k = FontKey(base: base, bold: bold, italic: italic)
        if let f = fonts[k] { return f }
        let f = theme.font(base: base, bold: bold, italic: italic); fonts[k] = f; return f
    }

    private struct WidthKey: Hashable { var text: String; var font: NSFont }
    private var widths: [WidthKey: CGFloat] = [:]
    private func width(_ s: String, _ f: NSFont) -> CGFloat {
        let k = WidthKey(text: s, font: f)
        if let w = widths[k] { return w }
        if widths.count > 2000 { widths = [:] }
        let w = theme.width(s, f); widths[k] = w; return w
    }

    public init(theme: EditorTheme) { self.theme = theme }

    // MARK: Whole document / line ranges

    public func styleAll(_ storage: NSTextStorage, selection: NSRange?) {
        style(storage, lineRange: NSRange(location: 0, length: storage.length), selection: selection)
    }

    /// Restyles every line intersecting `range`. Preserves `.nibbleCollapsed` and `.nibbleFolded` (live
    /// folds are a snapshot that moves with the text; see `normalizeFolds`).
    /// `keepTokens`: reuse code tokens across calls within one edit pass (the caller clears them
    /// with `endPass()`); otherwise each call tokenizes afresh.
    public func style(_ storage: NSTextStorage, lineRange range: NSRange, selection: NSRange?, keepTokens: Bool = false) {
        let ns = storage.string as NSString
        let full = ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length))))
        let blocks = codeBlocks(storage)
        if !keepTokens { tokenCache = [:] }
        defer { if !keepTokens { tokenCache = [:] } }
        storage.beginEditing()
        let folded = collapsedRuns(storage, in: full)
        var footers: [(NSRange, Any)] = []
        if mayHaveTruncation { storage.enumerateAttribute(.nibbleTruncFooter, in: full) { v, r, _ in if let v { footers.append((r, v)) } } }
        if full.length > 5000 {
            // Replacing attributes line by line in text that already has thousands of attribute
            // runs moves all the runs after it each time. Start from one run instead, keeping only
            // the attribute that styling reads back.
            let collapsed = mayHaveFolds ? runs(of: .nibbleCollapsed, storage, in: full) : []
            storage.setAttributes([:], range: full)
            for r in collapsed { storage.addAttribute(.nibbleCollapsed, value: true, range: r) }
        }
        var loc = full.location
        repeat {
            let info = TextLines.lineRange(in: ns, at: loc)
            styleLine(storage, ns: ns, info: info, selection: selection, blocks: blocks)
            let next = NSMaxRange(info.enclosingRange)
            if next == loc || next >= NSMaxRange(full) { break }
            loc = next
        } while loc < ns.length
        restoreFolded(storage, folded)
        for (r, v) in footers where NSMaxRange(r) <= storage.length { addFooter(storage, r, value: v) }
        storage.endEditing()
        Self.invalidateGlyphs(storage, full)
    }

    /// Marks a freshly styled line as a long block's footer line: the attribute plus room below it.
    /// On a code block's content line (the last visible line of a truncated block) the line also
    /// takes the closing fence's spacing, so the panel keeps its bottom padding and gap below.
    func addFooter(_ storage: NSTextStorage, _ range: NSRange, value: Any) {
        mayHaveTruncation = true
        storage.addAttribute(.nibbleTruncFooter, value: value, range: range)
        let code = range.length > 0 && storage.attribute(.nibbleCode, at: range.location, effectiveRange: nil) != nil
        let blockEnd = EditorTheme.codeSpacingAround + EditorTheme.codePanelBottomPadding
        storage.enumerateAttribute(.paragraphStyle, in: range) { v, r, _ in
            let p = ((v as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
            if code { p.paragraphSpacing = max(p.paragraphSpacing, blockEnd) }
            p.paragraphSpacing += EditorTheme.truncFooterHeight
            storage.addAttribute(.paragraphStyle, value: p, range: r)
        }
    }

    /// Line styling sets whole attribute dictionaries; hidden ranges (folds, truncated block
    /// tails) are put back afterwards.
    func restoreFolded(_ storage: NSTextStorage, _ runs: [(NSAttributedString.Key, NSRange)]) {
        for (k, r) in runs where NSMaxRange(r) <= storage.length { storage.addAttribute(k, value: true, range: r) }
    }

    func collapsedRuns(_ storage: NSTextStorage, in range: NSRange) -> [(NSAttributedString.Key, NSRange)] {
        foldedRuns(storage, in: range).map { (.nibbleFolded, $0) }
            + (mayHaveTruncation ? runs(of: .nibbleTruncated, storage, in: range).map { (.nibbleTruncated, $0) } : [])
    }

    func runs(of key: NSAttributedString.Key, _ storage: NSTextStorage, in range: NSRange? = nil) -> [NSRange] {
        var out: [NSRange] = []
        let r = range.map { NSIntersectionRange($0, NSRange(location: 0, length: storage.length)) } ?? NSRange(location: 0, length: storage.length)
        guard r.length > 0 else { return out }
        storage.enumerateAttribute(key, in: r) { v, r, _ in if v != nil { out.append(r) } }
        return out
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
        let blocks = codeBlocks(storage)
        let at = min(max(0, NSMaxRange(range) - 1), ns.length)
        guard let block = blocks.last(where: { $0.open.location <= at && NSMaxRange($0.range) > at }),
              SyntaxHighlight.language(for: block, in: ns) != nil else { return }
        let end = min(block.close?.location ?? ns.length, ns.length)
        var loc = NSMaxRange(range)
        var changed: NSRange?
        storage.beginEditing()
        let folded = collapsedRuns(storage, in: NSRange(location: loc, length: max(0, end - loc)))
        while loc < end {
            let info = TextLines.lineRange(in: ns, at: loc)
            let want = tokens(for: block, ns: ns, in: info.enclosingRange).map { [$0.kind.rawValue, $0.range.location, $0.range.length] }
            var have: [[Int]] = []
            storage.enumerateAttribute(.nibbleSyntax, in: info.enclosingRange) { v, r, _ in if let k = v as? Int { have.append([k, r.location, r.length]) } }
            if want == have { break }
            styleCodeLine(storage, ns: ns, info: info, role: .content, blocks: blocks)
            changed = changed.map { NSUnionRange($0, info.enclosingRange) } ?? info.enclosingRange
            let next = NSMaxRange(info.enclosingRange)
            if next == loc { break }
            loc = next
        }
        restoreFolded(storage, folded)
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

    /// Code lines: mono, literal (no list / heading / inline / checkbox styling, never foldable or
    /// collapsed, nothing hidden in content lines). Fences small and dim; a whole fence line
    /// (with its language label) hides like a heading marker unless the selection touches it.
    func styleCodeLine(_ storage: NSTextStorage, ns: NSString, info: LineInfo, role: CodeLineRole, blocks: [CodeBlock], selection: NSRange? = nil) {
        let colors = theme.colors
        let fence = role != .content
        let blockStart = blocks.last(where: { $0.open.location <= info.range.location })?.open.location ?? info.range.location
        let lastLine = NSMaxRange(info.enclosingRange) >= ns.length
        storage.setAttributes([.font: fence ? theme.codeFenceFont : theme.codeFont,
                               .foregroundColor: fence ? colors.secondaryInk : colors.ink,
                               .paragraphStyle: codeParagraphStyle(role, lastLine: lastLine),
                               .nibbleCode: NSNumber(value: blockStart)], range: info.enclosingRange)
        if let r = Self.hiddenFenceRange(info, role: role, selection: selection) { storage.addAttribute(.nibbleHidden, value: true, range: r) }
        // Highlighting: attributes only, from the block's tokens (state carried from the block start).
        guard role == .content, info.enclosingRange.length > 0,
              let block = blocks.last(where: { $0.open.location <= info.range.location }),
              SyntaxHighlight.language(for: block, in: ns) != nil else { return }
        // Includes the line break when a token crosses it (see refreshSyntax).
        for t in tokens(for: block, ns: ns, in: info.enclosingRange) {
            storage.addAttributes([.foregroundColor: EditorColors.syntax(t.kind), .nibbleSyntax: t.kind.rawValue], range: t.range)
        }
    }

    /// The characters of a fence line to hide: the whole line (marker + label) unless the
    /// selection touches it. Hidden glyphs keep the line's height, so the panel padding stays.
    static func hiddenFenceRange(_ info: LineInfo, role: CodeLineRole, selection: NSRange?) -> NSRange? {
        guard role != .content, info.range.length > 0 else { return nil }
        if let sel = selection, InlineReveal.isRevealed(info.range, selection: sel) { return nil }
        return info.range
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
            styleCodeLine(storage, ns: ns, info: info, role: codeRole, blocks: blocks, selection: selection)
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
                                   .nibbleRule: NSNumber(value: lineStart)], range: info.enclosingRange)
            applyHidden(storage, parsed: parsed, lineStart: lineStart, selection: selection)
            return
        }
        let wasCollapsed = info.enclosingRange.length > 0 && storage.attribute(.nibbleCollapsed, at: info.enclosingRange.location, effectiveRange: nil) != nil

        let baseFont = theme.font(for: role)
        var checked = false
        if let m = parsed.marker, case .checkbox(let c) = m.kind { checked = c }
        // Checked items and h6 read quieter.
        let textColor: NSColor = (checked || role == .heading(6)) ? colors.secondaryInk : colors.ink
        let markerWidth = parsed.marker.map { theme.markerWidth(for: $0.kind, lineFont: baseFont) } ?? 0

        // Indent width: an indent level (2 spaces) is drawn at the natural width of those two
        // spaces in this line's font, so the indent on screen matches the characters on disk.
        let spaceW = width(" ", baseFont)
        let indentStep = 2 * spaceW
        let spaceKern = indentStep / 2 - spaceW
        var headIndent = CGFloat(parsed.indentLength) * indentStep / 2
        if parsed.marker != nil { headIndent += markerVisualWidth(parsed, lineNS: lineNS, font: baseFont, markerWidth: markerWidth) }
        // Quotes (not the title: a `> ` title just hides its marker like `# `): text indented past the bar.
        let quoteBody = parsed.isQuote && lineStart > 0
        if quoteBody { headIndent = theme.quoteIndent }

        let para = paragraphStyle(headIndent: headIndent, role: role)
        if quoteBody, let m = para.mutableCopy() as? NSMutableParagraphStyle {
            m.firstLineHeadIndent = headIndent
            // Wrap short of the copy chip at the column's right edge (always, so text doesn't reflow on hover).
            m.tailIndent = -(NibbleLayoutManager.copyButtonSide + EditorTheme.copyChipGap)
            mayHaveQuotes = true
            storage.setAttributes([.font: baseFont, .foregroundColor: textColor, .paragraphStyle: m, .nibbleQuote: true], range: info.enclosingRange)
        } else {
            storage.setAttributes([.font: baseFont, .foregroundColor: textColor, .paragraphStyle: para], range: info.enclosingRange)
        }
        if wasCollapsed { storage.addAttribute(.nibbleCollapsed, value: true, range: info.enclosingRange) }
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
                storage.addAttribute(.nibbleMarker, value: deco.rawValue, range: mr)
                // Squeeze/stretch the marker characters to a fixed visual width.
                let natural = width(lineNS.substring(with: m.range), baseFont)
                let kern = (markerWidth - natural) / CGFloat(m.range.length)
                storage.addAttribute(.kern, value: kern, range: mr)
            case .numbered:
                storage.addAttribute(.foregroundColor, value: colors.secondaryInk, range: mr)
                let natural = width(lineNS.substring(with: m.range), baseFont)
                if natural < markerWidth {
                    storage.addAttribute(.kern, value: markerWidth - natural, range: NSRange(location: NSMaxRange(mr) - 1, length: 1))
                }
            }
        }

        // Every heading but the title folds (nested sections: up to the next heading of the same
        // or a higher level). The chevron sits on the line's first character (the hidden `#`), in
        // the gutter; it is dimmed when the section is empty (the next line is a same-or-higher
        // heading, or there is none).
        if let h = parsed.heading, lineStart > 0 {
            let chevron = NSRange(location: lineStart, length: 1)
            storage.addAttribute(.nibbleFoldable, value: NSNumber(value: wasCollapsed), range: chevron)
            var empty = true
            if NSMaxRange(info.enclosingRange) < ns.length, info.enclosingRange.length > info.range.length {
                let next = TextLines.lineRange(in: ns, at: NSMaxRange(info.enclosingRange))
                empty = CodeBlocks.role(ofLineAt: next.range.location, in: blocks) == nil
                    && (MarkdownParser.parseHeading(ns.substring(with: next.range) as NSString).map { $0.level <= h.level } ?? false)
            }
            if empty { storage.addAttribute(.nibbleFoldEmpty, value: true, range: chevron) }
        }
        // Foldable: next line is non-blank and deeper.
        if let m = parsed.marker, NSMaxRange(info.enclosingRange) < ns.length {
            let next = TextLines.lineRange(in: ns, at: NSMaxRange(info.enclosingRange))
            if next.range.location > lineStart {
                let np = MarkdownParser.parse(ns.substring(with: next.range) as NSString)
                if !np.isBlank, np.indentLength > parsed.indentLength {
                    storage.addAttribute(.nibbleFoldable, value: NSNumber(value: wasCollapsed), range: NSRange(location: lineStart + m.range.location, length: 1))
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
                    let styled = inlineFont(base: baseFont, bold: bold, italic: italic)
                    storage.addAttribute(.font, value: styled.font, range: r)
                    if styled.needsOblique { storage.addAttribute(.obliqueness, value: 0.2, range: r) }
                }
            case .strikethrough:
                // Struck text reads as done, so it takes the same muted ink as a checked item.
                storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                       .foregroundColor: colors.secondaryInk], range: content)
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
        if case .numbered = m.kind { return max(markerWidth, width(lineNS.substring(with: m.range), font)) }
        return markerWidth
    }

    // MARK: Inline / heading marker hiding

    func applyHidden(_ storage: NSTextStorage, parsed: ParsedLine, lineStart: Int, selection: NSRange?) {
        storage.removeAttribute(.nibbleHidden, range: NSRange(location: lineStart, length: parsed.length))
        for r in InlineReveal.hiddenMarkerRanges(parsed, lineStart: lineStart, selection: selection) {
            storage.addAttribute(.nibbleHidden, value: true, range: r)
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
        let blocks = codeBlocks(storage)
        repeat {
            let info = TextLines.lineRange(in: ns, at: loc)
            if let role = CodeBlocks.role(ofLineAt: info.range.location, in: blocks) {
                let want = Self.hiddenFenceRange(info, role: role, selection: selection).map { [$0] } ?? []
                var have: [NSRange] = []
                storage.enumerateAttribute(.nibbleHidden, in: info.range) { v, r, _ in if v != nil { have.append(r) } }
                if want != have {
                    if !began { storage.beginEditing(); began = true }
                    storage.removeAttribute(.nibbleHidden, range: info.range)
                    for r in want { storage.addAttribute(.nibbleHidden, value: true, range: r) }
                }
                let next = NSMaxRange(info.enclosingRange)
                if next == loc || next >= NSMaxRange(full) { break }
                loc = next
                continue
            }
            var parsed = MarkdownParser.parse(ns, line: info, blocks: blocks)
            if info.range.location == 0, parsed.isRule { parsed = MarkdownParser.plainText(ns.substring(with: info.range) as NSString) }
            if !parsed.spans.isEmpty || parsed.heading != nil || parsed.quote != nil || parsed.isRule {
                let want = InlineReveal.hiddenMarkerRanges(parsed, lineStart: info.range.location, selection: selection)
                var have: [NSRange] = []
                storage.enumerateAttribute(.nibbleHidden, in: info.range) { v, r, _ in if v != nil { have.append(r) } }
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
    //
    // `.nibbleCollapsed` (whole parent line) = the user collapsed this item; persisted.
    // `.nibbleFolded` (hidden characters) = what is hidden right now. It is a snapshot: set from the
    // structure when an item is collapsed or a note is loaded, then it moves with the text and
    // only ever shrinks during editing (text typed after a hidden range stays visible even when it
    // structurally belongs to the collapsed item). The controller strips it from inserted text.

    /// Current `.nibbleFolded` runs (in `range`, default everything).
    func foldedRuns(_ storage: NSTextStorage, in range: NSRange? = nil) -> [NSRange] {
        guard mayHaveFolds else { return [] }
        var out: [NSRange] = []
        let r = range.map { NSIntersectionRange($0, NSRange(location: 0, length: storage.length)) } ?? NSRange(location: 0, length: storage.length)
        guard r.length > 0 else { return out }
        storage.enumerateAttribute(.nibbleFolded, in: r) { v, r, _ in if v != nil { out.append(r) } }
        return out
    }

    /// Range of the children lines of `parent` from the structure (nested heading sections, list
    /// sublists), from the first child's start to the start of the next sibling or the end.
    /// Code lines never get `.nibbleCollapsed` (styleCodeLine drops it), so a parent here is never a
    /// code line; and a fence sits at column 0, so a list scan stops before any code block.
    static func childrenRange(_ ns: NSString, parent: LineInfo, blocks: [CodeBlock]? = nil) -> NSRange? {
        let p = MarkdownParser.parse(ns.substring(with: parent.range) as NSString)
        if p.isHeading { return Collapse.headingChildren(ns, parent: parent, blocks: blocks ?? CodeBlocks.find(in: ns)) }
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

    /// Whether the line may carry `.nibbleCollapsed`: a heading (not the title, not code; even with
    /// an empty section) or a list item with children.
    static func isCollapsible(_ ns: NSString, line: LineInfo, blocks: [CodeBlock]) -> Bool {
        guard CodeBlocks.role(ofLineAt: line.range.location, in: blocks) == nil else { return false }
        let p = MarkdownParser.parse(ns.substring(with: line.range) as NSString)
        if p.isHeading { return line.range.location > 0 }
        return p.isListItem && childrenRange(ns, parent: line, blocks: blocks) != nil
    }

    /// What `parent` hides right now: its structural children, cut at the end of the hidden run
    /// that starts at its first child. Nil when nothing of it is hidden.
    func liveFold(_ storage: NSTextStorage, parent: LineInfo, blocks: [CodeBlock]? = nil) -> NSRange? {
        let ns = storage.string as NSString
        guard let kids = Self.childrenRange(ns, parent: parent, blocks: blocks), kids.location < storage.length else { return nil }
        var run = NSRange()
        guard storage.attribute(.nibbleFolded, at: kids.location, longestEffectiveRange: &run, in: NSRange(location: 0, length: storage.length)) != nil else { return nil }
        let r = NSIntersectionRange(kids, run)
        return r.length > 0 ? r : nil
    }

    /// Lines carrying `.nibbleCollapsed`, in document order.
    func collapsedLines(_ storage: NSTextStorage) -> [LineInfo] {
        guard mayHaveFolds else { return [] }
        let ns = storage.string as NSString
        var out: [LineInfo] = []
        storage.enumerateAttribute(.nibbleCollapsed, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            guard v != nil else { return }
            var loc = r.location
            while loc < NSMaxRange(r) {
                let info = TextLines.lineRange(in: ns, at: loc)
                if out.last?.range.location != info.range.location { out.append(info) }
                let next = NSMaxRange(info.enclosingRange)
                if next == loc { break }
                loc = next
            }
        }
        return out
    }

    /// Replaces the `.nibbleFolded` set with `want` (merged, sorted) when it differs.
    @discardableResult
    func setFolds(_ storage: NSTextStorage, _ want: [NSRange]) -> Bool {
        let want = Self.union(want)
        let have = foldedRuns(storage)
        guard want != have else { return false }
        mayHaveFolds = true
        storage.beginEditing()
        for r in have { storage.removeAttribute(.nibbleFolded, range: r) }
        for r in want { storage.addAttribute(.nibbleFolded, value: true, range: r) }
        storage.endEditing()
        for r in have + want { Self.invalidateGlyphs(storage, NSRange(location: max(0, r.location - 1), length: r.length + 2)) }
        return true
    }

    static func union(_ rs: [NSRange]) -> [NSRange] {
        var out: [NSRange] = []
        for r in rs.filter({ $0.length > 0 }).sorted(by: { $0.location < $1.location }) {
            if let last = out.last, NSMaxRange(last) >= r.location { out[out.count - 1] = NSUnionRange(last, r) } else { out.append(r) }
        }
        return out
    }

    /// After an edit: keeps only hidden text that a collapsed item still owns (structure ∩ its
    /// hidden run, so folds only shrink), and makes every hidden run whole lines (a run that ends
    /// right before a line break takes it, so text typed after a final fold starts a visible line).
    @discardableResult
    public func normalizeFolds(_ storage: NSTextStorage) -> Bool {
        guard storage.length > 0 else { return false }
        // Nothing collapsed and nothing hidden (the common case): nothing to do.
        if foldedRuns(storage).isEmpty, collapsedLines(storage).isEmpty { return false }
        let ns = storage.string as NSString
        let blocks = codeBlocks(storage)
        var keep: [NSRange] = []
        for line in collapsedLines(storage) where Self.isCollapsible(ns, line: line, blocks: blocks) {
            if let f = liveFold(storage, parent: line, blocks: blocks) { keep.append(f) }
        }
        keep = Self.union(keep).map { r in
            let endsMidLine = ns.character(at: NSMaxRange(r) - 1) != 0x0A
            return endsMidLine && NSMaxRange(r) < ns.length && ns.character(at: NSMaxRange(r)) == 0x0A
                ? NSRange(location: r.location, length: r.length + 1) : r
        }
        return setFolds(storage, keep)
    }

    /// Hides the structural children of every collapsed line (on load).
    @discardableResult
    public func applyStructuralFolds(_ storage: NSTextStorage) -> Bool {
        let ns = storage.string as NSString
        let blocks = codeBlocks(storage)
        let want = collapsedLines(storage).compactMap { Self.childrenRange(ns, parent: $0, blocks: blocks) }
        return setFolds(storage, foldedRuns(storage) + want)
    }

    /// Collapses `parent`: marks the line and hides its children as they are now.
    func collapse(_ storage: NSTextStorage, parent: LineInfo) {
        guard parent.enclosingRange.length > 0 else { return }
        mayHaveFolds = true
        storage.addAttribute(.nibbleCollapsed, value: true, range: parent.enclosingRange)
        if let kids = Self.childrenRange(storage.string as NSString, parent: parent) {
            setFolds(storage, foldedRuns(storage) + [kids])
        }
    }

    /// Expands `parent`: unmarks the line and shows what it hides, except what collapsed items
    /// inside it hide themselves (their structure, clipped to the old fold).
    func expand(_ storage: NSTextStorage, parent: LineInfo) {
        guard parent.enclosingRange.length > 0 else { return }
        let ns = storage.string as NSString
        let blocks = codeBlocks(storage)
        let fold = liveFold(storage, parent: parent, blocks: blocks)
        storage.removeAttribute(.nibbleCollapsed, range: parent.enclosingRange)
        guard let fold else { return }
        var want = foldedRuns(storage).flatMap { r -> [NSRange] in
            let i = NSIntersectionRange(r, fold)
            guard i.length > 0 else { return [r] }
            return [NSRange(location: r.location, length: i.location - r.location),
                    NSRange(location: NSMaxRange(i), length: NSMaxRange(r) - NSMaxRange(i))]
        }
        for line in collapsedLines(storage) where NSLocationInRange(line.range.location, fold) {
            if let kids = Self.childrenRange(ns, parent: line, blocks: blocks) {
                let i = NSIntersectionRange(kids, fold)
                if i.length > 0 { want.append(i) }
            }
        }
        setFolds(storage, want)
    }

    // MARK: Long blocks (truncation)
    //
    // A code block with more than `truncateAfter` content lines, or a quote with more lines, opens
    // truncated: `.nibbleTruncated` hides its tail (view state of this editor, never persisted,
    // separate from folds). The footer ("Show N more lines" / "Show less") is `.nibbleTruncFooter`
    // on a line plus extra paragraph spacing, derived from the blocks in `refreshTruncation`.

    static let truncateAfter = 6

    struct LongBlock: Equatable {
        /// Block start (the start of its `.nibbleCode` / `.nibbleQuote` run).
        var start: Int
        /// Hidden while truncated: from the first line past the limit to the end of the block
        /// (the closing fence and its line break included).
        var tail: NSRange
        /// The last line shown while truncated, and the block's last line.
        var visibleLast: LineInfo
        var last: LineInfo
        var hiddenLines: Int
    }

    func longBlocks(_ storage: NSTextStorage) -> [LongBlock] {
        let ns = storage.string as NSString
        let n = Self.truncateAfter
        var out: [LongBlock] = []
        func lines(from start: Int, to end: Int) -> [LineInfo] {
            var out: [LineInfo] = []
            var loc = start
            while loc < end {
                let info = TextLines.lineRange(in: ns, at: loc)
                out.append(info)
                let next = NSMaxRange(info.enclosingRange)
                if next == loc { break }
                loc = next
            }
            return out
        }
        for b in codeBlocks(storage) {
            let first = NSMaxRange(TextLines.lineRange(in: ns, at: b.open.location).enclosingRange)
            let content = lines(from: first, to: b.close?.location ?? NSMaxRange(b.range))
            guard content.count > n else { continue }
            let last = b.close.map { TextLines.lineRange(in: ns, at: $0.location) } ?? content[content.count - 1]
            let tailStart = content[n].range.location
            out.append(LongBlock(start: b.range.location, tail: NSRange(location: tailStart, length: NSMaxRange(b.range) - tailStart),
                                 visibleLast: content[n - 1], last: last, hiddenLines: content.count - n))
        }
        for r in mayHaveQuotes ? runs(of: .nibbleQuote, storage) : [] {
            let q = lines(from: r.location, to: NSMaxRange(r))
            guard q.count > n else { continue }
            let tailStart = q[n].range.location
            out.append(LongBlock(start: r.location, tail: NSRange(location: tailStart, length: NSMaxRange(r) - tailStart),
                                 visibleLast: q[n - 1], last: q[q.count - 1], hiddenLines: q.count - n))
        }
        return out.sorted { $0.start < $1.start }
    }

    func isTruncated(_ storage: NSTextStorage, _ b: LongBlock) -> Bool {
        b.tail.location < storage.length && storage.attribute(.nibbleTruncated, at: b.tail.location, effectiveRange: nil) != nil
    }

    /// Truncates every long block (on load).
    func truncateLongBlocks(_ storage: NSTextStorage) {
        for b in longBlocks(storage) { mayHaveTruncation = true; storage.addAttribute(.nibbleTruncated, value: true, range: b.tail) }
    }

    func setTruncated(_ storage: NSTextStorage, _ b: LongBlock, _ on: Bool) {
        if on { mayHaveTruncation = true; storage.addAttribute(.nibbleTruncated, value: true, range: b.tail) } else { storage.removeAttribute(.nibbleTruncated, range: b.tail) }
        Self.invalidateGlyphs(storage, NSRange(location: b.start, length: NSMaxRange(b.tail) - b.start))
    }

    /// Keeps `.nibbleTruncated` to whole tails of blocks that are still long (a truncated block's
    /// tail grows with it, e.g. a line break added after a final block), and puts each long
    /// block's footer on the right line: the last visible line while truncated (N hidden lines),
    /// else its last line ("Show less", 0). A block that grows long while open is not truncated.
    /// Returns whether the hidden tails changed (footer lines are invalidated here themselves).
    @discardableResult
    public func refreshTruncation(_ storage: NSTextStorage, selection: NSRange?) -> Bool {
        let blocks = longBlocks(storage)
        guard !blocks.isEmpty || mayHaveTruncation else { return false }
        mayHaveTruncation = true
        var want: [NSRange] = []
        var footers: [Int: Int] = [:]
        for b in blocks {
            if isTruncated(storage, b) { want.append(b.tail); footers[b.visibleLast.range.location] = b.hiddenLines }
            else { footers[b.last.range.location] = 0 }
        }
        var changed = false
        let have = runs(of: .nibbleTruncated, storage)
        want = Self.union(want)
        if want != have {
            changed = true
            storage.beginEditing()
            for r in have { storage.removeAttribute(.nibbleTruncated, range: r) }
            for r in want { storage.addAttribute(.nibbleTruncated, value: true, range: r) }
            storage.endEditing()
            for r in have + want { Self.invalidateGlyphs(storage, NSRange(location: max(0, r.location - 1), length: r.length + 2)) }
        }
        let ns = storage.string as NSString
        // A footer run must cover exactly its line: a line break typed at the end of a footer line
        // inherits the attribute, and the run then spills onto the new line (footer drawn below it).
        var current: [Int: Int] = [:]
        var stale: [NSRange] = []
        storage.enumerateAttribute(.nibbleTruncFooter, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            guard let n = v as? NSNumber else { return }
            if r == TextLines.lineRange(in: ns, at: r.location).enclosingRange { current[r.location] = n.intValue } else { stale.append(r) }
        }
        guard current != footers || !stale.isEmpty else { return changed }
        // Lines losing or changing a footer: drop it and restyle (resets their spacing; style()
        // keeps footers it finds), then add the new ones.
        let dropped = current.filter { footers[$0.key] != $0.value }.map { TextLines.lineRange(in: ns, at: $0.key).enclosingRange }
        for r in dropped + stale {
            storage.removeAttribute(.nibbleTruncFooter, range: r)
            style(storage, lineRange: r, selection: selection)
        }
        for (line, value) in footers where current[line] != value {
            let info = TextLines.lineRange(in: ns, at: line)
            guard info.enclosingRange.length > 0 else { continue }
            storage.beginEditing()
            addFooter(storage, info.enclosingRange, value: NSNumber(value: value))
            storage.endEditing()
            Self.invalidateGlyphs(storage, info.enclosingRange)
        }
        return changed
    }
}
