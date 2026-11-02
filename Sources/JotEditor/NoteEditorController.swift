import AppKit
import JotCore

/// What the editor needs from a note. `NoteDocument` conforms; tests use fakes.
@MainActor public protocol EditorDocument: AnyObject {
    var text: String { get }
    func setText(_ text: String, from source: AnyObject?)
    func addObserver(_ owner: AnyObject, _ handler: @escaping (String) -> Void) -> UUID
    func removeObserver(_ token: UUID)
}

extension NoteDocument: EditorDocument {}

/// Owns one TextKit 1 stack (storage → JotLayoutManager → container → NoteTextView) and
/// implements all editor behavior. The main window and the popover each own one.
@MainActor
public final class NoteEditorController: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
    public let scrollView = NSScrollView()
    public let textView: NoteTextView
    let storage = NSTextStorage()
    let layout = JotLayoutManager()
    public let styler: MarkdownStyler

    /// Main window: true. Popover: false.
    public var scrollPastEnd: Bool { didSet { updateScrollPastEnd() } }
    /// Called when the set of collapsed items changes (user toggle or line shift). nil = view-only collapsing.
    public var onCollapsedChange: (([CollapsedLine]) -> Void)?

    public private(set) var document: EditorDocument?
    private var observerToken: UUID?
    private var undo = UndoManager()
    private var pendingEdited: NSRange?
    private var isAutoFormatting = false
    private var lastRevealRange = NSRange(location: 0, length: 0)
    private var lastCollapsed: [CollapsedLine] = []
    /// Number of ``` lines after the last restyle; a change (or an edit on such a line) restyles
    /// from the edit to the end of the document, since a fence changes every line after it.
    private var lastFenceCount = 0
    /// Copy buttons: the block under the pointer and the block holding the caret (keys = block start).
    private var hoverPoint: NSPoint?
    private var copiedTimer: Timer?
    static let copiedDuration: TimeInterval = 1.2

    public var theme: EditorTheme {
        get { styler.theme }
        set {
            guard newValue != styler.theme else { return }
            let fontChanged = newValue.font != styler.theme.font
            styler.theme = newValue
            applyThemeToViews()
            // Colors live in attributes too (ink, secondary ink), so restyle on any change;
            // a font change additionally needs the glyph invalidation that style() does.
            restyleAll()
            if fontChanged { redisplayAfterFoldChange() }
        }
    }

    /// Tests can force Reduce Motion; nil = follow the system setting.
    var reduceMotionOverride: Bool?
    var reduceMotion: Bool { reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var checkTimer: Timer?

    public init(theme: EditorTheme = .default, scrollPastEnd: Bool) {
        styler = MarkdownStyler(theme: theme)
        self.scrollPastEnd = scrollPastEnd
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        // Wide padding = a gutter inside the container where disclosure triangles can draw (insets are clipped).
        container.lineFragmentPadding = 20
        layout.addTextContainer(container)
        textView = NoteTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), textContainer: container)
        super.init()
        storage.delegate = self
        let tv = textView
        tv.controller = self
        tv.delegate = self
        tv.isRichText = false
        tv.importsGraphics = false
        tv.usesFontPanel = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainerInset = NSSize(width: 12, height: 14)
        tv.drawsBackground = true
        tv.typingAttributes = baseTypingAttributes
        scrollView.documentView = tv
        scrollView.contentView.postsFrameChangedNotifications = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrollFrameChanged), name: NSView.frameDidChangeNotification, object: scrollView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(visibleRectChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        applyThemeToViews()
        updateScrollPastEnd()
    }

    /// View-level theme: paper, caret, selection, decoration colors and the text column.
    /// Colors are handed over as (dynamic) NSColors and resolved by AppKit at draw time, so an
    /// appearance change redraws with the right colors without any restyle.
    func applyThemeToViews() {
        let c = theme.colors
        textView.backgroundColor = c.paper
        scrollView.backgroundColor = c.paper
        textView.insertionPointColor = c.accent
        textView.selectedTextAttributes = [.backgroundColor: c.selection]
        layout.colors = c
        updateInsets()
        textView.needsDisplay = true
    }

    /// Below this width the editor is "compact" (the ~380 pt popover): smaller margins.
    static let compactWidth: CGFloat = 520

    /// Centers a text column no wider than `theme.maxTextWidth` via the horizontal container
    /// inset. The container's 20 pt lineFragmentPadding stays as the disclosure-triangle gutter.
    func updateInsets() {
        let w = textView.frame.width
        let pad = textView.textContainer?.lineFragmentPadding ?? 0
        let compact = w < Self.compactWidth
        var side: CGFloat = compact ? 8 : 24
        if theme.maxTextWidth > 0 {
            side = max(side, ((w - theme.maxTextWidth - 2 * pad) / 2).rounded(.down))
        }
        let inset = NSSize(width: side, height: compact ? 14 : 34)
        guard inset != textView.textContainerInset else { return }
        textView.textContainerInset = inset
        if let tc = textView.textContainer, tc.widthTracksTextView {
            tc.size = NSSize(width: max(0, textView.frame.width - 2 * side), height: tc.size.height)
        }
        textView.setFrameSize(textView.frame.size)
        textView.needsDisplay = true
    }

    deinit {
        if let t = observerToken, let d = document { MainActor.assumeIsolated { d.removeObserver(t) } }
    }

    var baseTypingAttributes: [NSAttributedString.Key: Any] {
        [.font: theme.font, .foregroundColor: theme.colors.ink, .paragraphStyle: styler.paragraphStyle(headIndent: 0)]
    }

    // MARK: Loading

    /// Binds to a document. `collapsed` is the saved collapse state (applied in both editors).
    public func load(_ doc: EditorDocument?, collapsed: [CollapsedLine] = []) {
        if let t = observerToken { document?.removeObserver(t); observerToken = nil }
        document = doc
        undo = UndoManager()
        isAutoFormatting = true
        storage.beginEditing()
        storage.setAttributedString(NSAttributedString(string: doc?.text ?? ""))
        applyCollapsed(collapsed)
        storage.endEditing()
        isAutoFormatting = false
        pendingEdited = nil
        restyleAll()
        lastCollapsed = currentCollapsedLines()
        textView.setSelectedRange(NSRange(location: initialCaret(), length: 0))
        textView.isEditable = doc != nil
        if let doc {
            observerToken = doc.addObserver(self) { [weak self] text in self?.applyExternal(text) }
        }
        textView.scrollToBeginningOfDocument(nil)
    }

    /// Caret on open: the start, except after a `# Title` line so its hidden marker stays hidden.
    func initialCaret() -> Int {
        let ns = storage.string as NSString
        let first = TextLines.lineRange(in: ns, at: 0)
        return MarkdownParser.parse(ns.substring(with: first.range) as NSString).isHeading ? NSMaxRange(first.range) : 0
    }

    private func applyCollapsed(_ entries: [CollapsedLine]) {
        guard !entries.isEmpty else { return }
        let ns = storage.string as NSString
        let (infos, parsed) = MarkdownParser.parseDocument(ns)
        let texts = infos.map { ns.substring(with: $0.range) }
        for i in Collapse.resolve(entries, lineTexts: texts, parsed: parsed) {
            storage.addAttribute(.jotCollapsed, value: true, range: infos[i].enclosingRange)
        }
    }

    func restyleAll() {
        styler.styleAll(storage, selection: textView.selectedRange())
        styler.refreshFolds(storage)
        lastFenceCount = CodeBlocks.fenceCandidates(in: storage.string as NSString).count
        updateTypingAttributes()
        updateCopyButtons()
        scheduleLinkToolTips()
        lastRevealRange = revealLines(for: textView.selectedRange())
        updateScrollPastEnd()
    }

    // MARK: External text (other editor, disk reload, store edits)

    func applyExternal(_ text: String) {
        let old = storage.string as NSString
        let new = text as NSString
        guard old as String != text else { return }
        // Minimal replacement: common prefix/suffix.
        var p = 0
        let minLen = min(old.length, new.length)
        while p < minLen, old.character(at: p) == new.character(at: p) { p += 1 }
        var s = 0
        while s < minLen - p, old.character(at: old.length - 1 - s) == new.character(at: new.length - 1 - s) { s += 1 }
        let range = NSRange(location: p, length: old.length - p - s)
        let repl = new.substring(with: NSRange(location: p, length: new.length - p - s))
        let edit = TextEdit(range: range, replacement: repl)
        let sel = MarkdownEditing.mapSelection(textView.selectedRange(), through: [edit])
        isAutoFormatting = true
        apply(EditResult(edits: [edit], selection: sel), actionName: nil, viaTextView: textView.isEditable)
        isAutoFormatting = false
    }

    // MARK: Editing primitives

    /// Applies edits as one undoable change through the text view.
    func apply(_ r: EditResult, actionName: String?, viaTextView: Bool = true) {
        guard !r.edits.isEmpty else { textView.setSelectedRange(r.selection); return }
        let sorted = r.edits.sorted { $0.range.location > $1.range.location }
        if viaTextView {
            guard textView.shouldChangeText(inRanges: r.edits.map { NSValue(range: $0.range) }, replacementStrings: r.edits.map(\.replacement)) else { return }
        }
        storage.beginEditing()
        for e in sorted { storage.replaceCharacters(in: e.range, with: e.replacement) }
        storage.endEditing()
        if viaTextView { textView.didChangeText() } else { textDidChangeInternal() }
        let len = storage.length
        textView.setSelectedRange(NSRange(location: min(r.selection.location, len), length: min(r.selection.length, len - min(r.selection.location, len))))
        if let actionName { undo.setActionName(actionName) }
    }

    func handleReturn() -> Bool {
        let ns = storage.string as NSString
        let sel = textView.selectedRange()
        if let r = returnAfterCollapsedHeading(ns, sel) { apply(r, actionName: nil); textView.scrollRangeToVisible(textView.selectedRange()); return true }
        guard var r = MarkdownEditing.returnEdit(in: ns, selection: sel) else { return false }
        // Return at the end of a collapsed item: add the new item after its hidden children.
        if r.edits.count == 1, r.edits[0].range.length == 0, r.edits[0].replacement.hasPrefix("\n") {
            let line = TextLines.lineRange(in: ns, at: sel.location)
            if sel.location == NSMaxRange(line.range), storage.length > 0,
               storage.attribute(.jotCollapsed, at: min(line.range.location, storage.length - 1), effectiveRange: nil) != nil,
               let kids = MarkdownStyler.childrenRange(ns, parent: line) {
                var end = NSMaxRange(kids)
                var ins = r.edits[0].replacement
                if end > 0, ns.character(at: end - 1) == 0x0A { end -= 1 }  // insert before the last child's newline
                else { ins = r.edits[0].replacement }
                r = EditResult(edits: [TextEdit(range: NSRange(location: end, length: 0), replacement: ins)],
                               selection: NSRange(location: end + (ins as NSString).length, length: 0))
            }
        }
        apply(r, actionName: nil)
        textView.scrollRangeToVisible(textView.selectedRange())
        return true
    }

    /// Return at the end of a collapsed heading: the new line goes after the hidden section. Every
    /// line before the next same-or-higher heading belongs to the section, so the new line would be
    /// hidden too; the heading is expanded so the caret stays visible.
    func returnAfterCollapsedHeading(_ ns: NSString, _ sel: NSRange) -> EditResult? {
        guard sel.length == 0, storage.length > 0 else { return nil }
        let line = TextLines.lineRange(in: ns, at: sel.location)
        guard sel.location == NSMaxRange(line.range), line.range.location > 0,
              storage.attribute(.jotCollapsed, at: min(line.range.location, storage.length - 1), effectiveRange: nil) != nil,
              MarkdownParser.parse(ns.substring(with: line.range) as NSString).isHeading,
              let kids = MarkdownStyler.childrenRange(ns, parent: line) else { return nil }
        toggleCollapse(lineAt: line)   // expand (records the change for persistence)
        var end = NSMaxRange(kids)
        if end > 0, ns.character(at: end - 1) == 0x0A { end -= 1 }  // before the last child's newline
        return EditResult(edits: [TextEdit(range: NSRange(location: end, length: 0), replacement: "\n")],
                          selection: NSRange(location: end + 1, length: 0))
    }

    func handleIndent(outdent: Bool) -> Bool {
        let ns = storage.string as NSString
        let sel = textView.selectedRange()
        let r = outdent ? MarkdownEditing.outdent(in: ns, selection: sel) : MarkdownEditing.indent(in: ns, selection: sel)
        apply(r, actionName: outdent ? "Outdent" : "Indent")
        return true  // Tab never inserts a tab character
    }

    public func toggleInline(_ style: InlineStyle) {
        guard textView.isEditable, !textView.hasMarkedText() else { return }
        // Code is literal: no inline toggles there.
        let sel = textView.selectedRange()
        if isInCode(sel.location) || (sel.length > 0 && isInCode(NSMaxRange(sel) - 1)) { NSSound.beep(); return }
        guard let r = MarkdownEditing.toggleInline(style, in: storage.string as NSString, selection: textView.selectedRange()) else { NSSound.beep(); return }
        apply(r, actionName: style == .bold ? "Bold" : style == .italic ? "Italic" : "Strikethrough")
    }

    // MARK: Code blocks and quotes

    /// Whether the line containing `location` belongs to a fenced code block (fences included).
    public func isInCode(_ location: Int) -> Bool {
        CodeBlocks.role(at: location, in: storage.string as NSString) != nil
    }

    /// Format → Code Block (⌥⌘C): fences around the selected lines, or an empty block.
    public func insertCodeBlock() {
        guard textView.isEditable, !textView.hasMarkedText() else { return }
        guard let r = MarkdownEditing.insertCodeBlock(in: storage.string as NSString, selection: textView.selectedRange()) else { NSSound.beep(); return }
        apply(r, actionName: "Code Block")
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    /// Format → Quote (⌘'): toggles `> ` on the selected lines.
    public func insertQuote() {
        guard textView.isEditable, !textView.hasMarkedText() else { return }
        guard let r = MarkdownEditing.toggleQuote(in: storage.string as NSString, selection: textView.selectedRange()) else { NSSound.beep(); return }
        apply(r, actionName: "Quote")
    }

    /// Format → Link (⌘K).
    public func insertLink() {
        guard textView.isEditable, !textView.hasMarkedText() else { return }
        guard let r = MarkdownEditing.insertLink(in: storage.string as NSString, selection: textView.selectedRange()) else { NSSound.beep(); return }
        apply(r, actionName: "Link")
    }

    /// Format → Checkbox (⌘L): see `MarkdownEditing.checkboxCommand`. Newly checked boxes animate
    /// like a click (skipped under Reduce Motion).
    public func checkboxCommand() {
        guard textView.isEditable, !textView.hasMarkedText() else { return }
        guard let (r, checked) = MarkdownEditing.checkboxCommand(in: storage.string as NSString, selection: textView.selectedRange()) else { NSSound.beep(); return }
        apply(r, actionName: "Checkbox")
        for loc in checked { startCheckAnimation(at: loc) }
    }

    public enum PasteMode { case formatted, plain }

    /// Paste.
    /// - `.formatted` (⌘V): rich text on the pasteboard (HTML preferred, else RTF/RTFD) becomes
    ///   Markdown; plain text keeps the plain rules (a URL over a one-line selection makes a link,
    ///   tabs become indent units). Rich text that is all monospaced (code from an editor or a
    ///   terminal) pastes as its plain text.
    /// - `.plain` (⇧⌘V, ⌥⇧⌘V): the plain string, line endings normalized, nothing else.
    /// - In a code block both paste the plain text verbatim. One undo step each.
    public func paste(_ mode: PasteMode) {
        guard textView.isEditable else { return }
        let pb = NSPasteboard.general
        let ns = storage.string as NSString
        let sel = textView.selectedRange()
        let plain = pb.string(forType: .string)
        let text: String
        if mode == .plain || isInCode(sel.location) {
            guard let t = plain ?? Self.richText(pb)?.string else { return }
            text = MarkdownEditing.normalizeLineEndings(t)
        } else if plain.flatMap(MarkdownEditing.pastedLinkURL) == nil, let md = Self.markdown(fromRich: pb) {
            text = md
        } else {
            guard let t = plain ?? Self.richText(pb)?.string else { return }
            if let r = MarkdownEditing.pasteLink(in: ns, selection: sel, pasted: t) { apply(r, actionName: "Paste"); return }
            text = MarkdownEditing.sanitizePaste(t, inCode: false)
        }
        apply(EditResult(edits: [TextEdit(range: sel, replacement: text)],
                         selection: NSRange(location: sel.location + (text as NSString).length, length: 0)), actionName: "Paste")
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    /// Back-compat for the earlier API: `raw` = `.plain`.
    public func paste(raw: Bool) { paste(raw ? .plain : .formatted) }

    /// Markdown for the pasteboard's rich text, nil when there is none (or it's all code / empty).
    static func markdown(fromRich pb: NSPasteboard) -> String? {
        if let html = pb.string(forType: .html) ?? pb.data(forType: .html).flatMap({ String(data: $0, encoding: .utf8) }),
           let r = HTMLToMarkdown.convert(html) {
            return r.allMonospace || r.markdown.isEmpty ? nil : r.markdown
        }
        if let a = richText(pb) {
            let r = AttributedToMarkdown.convert(a)
            return r.allMonospace || r.markdown.isEmpty ? nil : r.markdown
        }
        return nil
    }

    static func richText(_ pb: NSPasteboard) -> NSAttributedString? {
        if let d = pb.data(forType: .rtfd), let a = NSAttributedString(rtfd: d, documentAttributes: nil) { return a }
        if let d = pb.data(forType: .rtf), let a = NSAttributedString(rtf: d, documentAttributes: nil) { return a }
        return nil
    }

    // MARK: Links

    /// Opens a URL (⌘-click). Tests replace it.
    public var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// The link under `point` (view coordinates): only when the point is on the link's visible text.
    func link(atPoint point: NSPoint) -> (text: NSRange, url: URL)? {
        guard storage.length > 0, let container = textView.textContainer else { return nil }
        let origin = textView.textContainerOrigin
        let cp = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let g = layout.glyphIndex(for: cp, in: container)
        let ci = layout.characterIndexForGlyph(at: g)
        guard let l = MarkdownLinks.link(at: ci, in: storage.string as NSString) else { return nil }
        let tg = layout.glyphRange(forCharacterRange: l.text, actualCharacterRange: nil)
        var found = false
        layout.enumerateEnclosingRects(forGlyphRange: tg, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { r, stop in
            if r.contains(cp) { found = true; stop.pointee = true }
        }
        guard found, let url = MarkdownLinks.openableURL(l.url) else { return nil }
        return (l.text, url)
    }

    /// Cursor for the pointer at `point`: a pointing hand over a showing copy button, or over a
    /// link while ⌘ is held; nil = the text view's normal cursor (I-beam).
    func cursor(at point: NSPoint, modifiers: NSEvent.ModifierFlags) -> NSCursor? {
        if isOnCopyButton(point) { return .pointingHand }
        if modifiers.contains(.command), link(atPoint: point) != nil { return .pointingHand }
        return nil
    }

    /// Tooltip rects (view coordinates) for the links on the visible lines: the link's visible
    /// text (one rect per line fragment) with "url" + "⌘-click to open".
    func linkToolTips() -> [(rect: NSRect, text: String)] {
        guard storage.length > 0, let container = textView.textContainer else { return [] }
        let ns = storage.string as NSString
        let origin = textView.textContainerOrigin
        var visible = textView.visibleRect
        if visible.isEmpty { visible = textView.bounds }
        let gr = layout.glyphRange(forBoundingRect: visible.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let chars = layout.characterRange(forGlyphRange: gr, actualGlyphRange: nil)
        let blocks = CodeBlocks.find(in: ns)
        var out: [(NSRect, String)] = []
        var loc = ns.lineRange(for: NSRange(location: min(chars.location, ns.length), length: 0)).location
        let end = NSMaxRange(chars)
        while loc <= end, loc <= ns.length {
            let info = TextLines.lineRange(in: ns, at: loc)
            if storage.attribute(.jotFolded, at: min(info.range.location, storage.length - 1), effectiveRange: nil) == nil {
                let p = MarkdownParser.parse(ns, line: info, blocks: blocks)
                for sp in p.spans where sp.style == .link || sp.style == .url {
                    guard let u = sp.url, u.length > 0 else { continue }
                    let url = (ns.substring(with: info.range) as NSString).substring(with: u)
                    let text = NSRange(location: info.range.location + sp.contentRange.location, length: sp.contentRange.length)
                    let g = layout.glyphRange(forCharacterRange: text, actualCharacterRange: nil)
                    layout.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { r, _ in
                        out.append((r.offsetBy(dx: origin.x, dy: origin.y), url + "\n⌘-click to open"))
                    }
                }
            }
            let next = NSMaxRange(info.enclosingRange)
            if next == loc || info.enclosingRange.length == info.range.length { break }
            loc = next
        }
        return out
    }

    private var toolTipsScheduled = false

    /// Rebuilds the link tooltips on the next run loop pass (coalesces keystrokes and scrolling).
    func scheduleLinkToolTips() {
        guard !toolTipsScheduled else { return }
        toolTipsScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.toolTipsScheduled = false
            self.textView.setLinkToolTips(self.linkToolTips())
        }
    }

    @objc func visibleRectChanged() { scheduleLinkToolTips() }

    /// ⌘-click: opens the link under the point. False when there's no openable link there.
    func openLink(atPoint point: NSPoint) -> Bool {
        guard let l = link(atPoint: point) else { return false }
        openURL(l.url)
        return true
    }

    func updateTypingAttributes() {
        let sel = textView.selectedRange()
        textView.typingAttributes = isInCode(sel.location) ? styler.codeTypingAttributes() : baseTypingAttributes
    }

    // MARK: Copy buttons

    /// The copy target (code block or quote) of the block containing `location`.
    public func copyTarget(at location: Int) -> BlockCopyTarget? {
        guard storage.length > 0 else { return nil }
        return BlockCopy.target(at: location, in: storage.string as NSString)
    }

    /// Copy button rect (view coordinates) of a block.
    func copyButtonRect(for t: BlockCopyTarget) -> NSRect {
        // Non-contiguous layout: positions are provisional until the text before the block is laid out.
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(NSMaxRange(t.range), storage.length)))
        return layout.copyButtonRect(t.range, code: t.kind == .code, origin: textView.textContainerOrigin)
    }

    /// The block whose lines are under `point` (view coordinates), if any.
    func copyTarget(atPoint point: NSPoint) -> BlockCopyTarget? {
        guard storage.length > 0, let container = textView.textContainer else { return nil }
        let origin = textView.textContainerOrigin
        let cp = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let g = layout.glyphIndex(for: cp, in: container)
        let frag = layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        guard cp.y >= frag.minY, cp.y <= frag.maxY else { return nil }
        return copyTarget(at: layout.characterIndexForGlyph(at: g))
    }

    /// Copies a block's text to the general pasteboard and shows the check for a moment.
    @discardableResult
    func copyBlock(_ t: BlockCopyTarget) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(t.text, forType: .string)
        layout.copiedBlock = t.range.location
        layout.copyButtonBlocks.insert(t.range.location)
        textView.setNeedsDisplay(copyButtonRect(for: t).insetBy(dx: -2, dy: -2))
        copiedTimer?.invalidate()
        let t2 = Timer(timeInterval: Self.copiedDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearCopied() }
        }
        RunLoop.main.add(t2, forMode: .common)
        copiedTimer = t2
        NSAccessibility.post(element: textView, notification: .announcementRequested,
                             userInfo: [.announcement: "Copied", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        return true
    }

    func clearCopied() {
        copiedTimer?.invalidate(); copiedTimer = nil
        layout.copiedBlock = nil
        updateCopyButtons(force: true)
    }

    /// Format → Copy Block: copies the code block / quote holding the caret. False (beep) outside one.
    @discardableResult
    public func copyBlockAtCaret() -> Bool {
        guard let t = copyTarget(at: textView.selectedRange().location) else { NSSound.beep(); return false }
        return copyBlock(t)
    }

    public var canCopyBlockAtCaret: Bool { copyTarget(at: textView.selectedRange().location) != nil }

    /// Pointer moved over the text view (nil = left it).
    func hover(at point: NSPoint?) {
        hoverPoint = point
        updateCopyButtons()
    }

    /// Whether `point` is on a showing copy button.
    func isOnCopyButton(_ point: NSPoint) -> Bool {
        guard let t = copyTarget(atPoint: point), layout.copyButtonBlocks.contains(t.range.location) else { return false }
        return copyButtonRect(for: t).contains(point)
    }

    /// Recomputes which blocks show their copy button (hover + caret) and redraws only those rects.
    func updateCopyButtons(force: Bool = false) {
        var targets: [BlockCopyTarget] = []
        if let p = hoverPoint, let t = copyTarget(atPoint: p) { targets.append(t) }
        if let t = copyTarget(at: textView.selectedRange().location), !targets.contains(t) { targets.append(t) }
        var want = Set(targets.map(\.range.location))
        if let c = layout.copiedBlock { want.insert(c) }
        guard force || want != layout.copyButtonBlocks else { return }
        let old = layout.copyButtonBlocks
        layout.copyButtonBlocks = want
        for key in old.union(want) where key < storage.length {
            if let t = copyTarget(at: key), t.range.location == key {
                textView.setNeedsDisplay(copyButtonRect(for: t).insetBy(dx: -2, dy: -2))
            } else {
                textView.needsDisplay = true
            }
        }
        textView.window?.invalidateCursorRects(for: textView)
    }

    // MARK: Clicks

    /// Character index of a click if it lands on a marker / disclosure control.
    func handleClick(at point: NSPoint) -> Bool {
        guard storage.length > 0, let container = textView.textContainer else { return false }
        let origin = textView.textContainerOrigin
        let cp = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let g = layout.glyphIndex(for: cp, in: container)
        let lineGlyphs = layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        guard cp.y >= lineGlyphs.minY, cp.y <= lineGlyphs.maxY else { return false }
        let ci = layout.characterIndexForGlyph(at: g)
        let ns = storage.string as NSString
        // Copy button of a code block / quote (doesn't move the caret or edit text).
        if isOnCopyButton(point), let t = copyTarget(atPoint: point) { copyBlock(t); return true }
        let line = TextLines.lineRange(in: ns, at: min(ci, ns.length))
        guard CodeBlocks.role(at: line.range.location, in: ns) == nil else { return false }  // code is literal
        let parsed = MarkdownParser.parse(ns.substring(with: line.range) as NSString)
        // Heading chevron (on the line's first character).
        if parsed.isHeading, storage.attribute(.jotFoldable, at: line.range.location, effectiveRange: nil) != nil {
            let r = layout.foldControlRect(atCharacter: line.range.location, origin: origin).insetBy(dx: -4, dy: -4)
            if r.contains(point) { toggleCollapse(lineAt: line); return true }
        }
        guard let m = parsed.marker else { return false }
        let markerStart = line.range.location + m.range.location

        // Disclosure triangle.
        if storage.attribute(.jotFoldable, at: markerStart, effectiveRange: nil) != nil {
            let r = layout.foldControlRect(atCharacter: markerStart, origin: origin).insetBy(dx: -4, dy: -4)
            if r.contains(point) { toggleCollapse(lineAt: line); return true }
        }
        // Checkbox.
        if m.kind.isCheckbox {
            let mg = layout.glyphRange(forCharacterRange: NSRange(location: markerStart, length: m.range.length), actualCharacterRange: nil)
            var rect = layout.boundingRect(forGlyphRange: mg, in: container)
            rect.origin.x += origin.x; rect.origin.y += origin.y
            if rect.insetBy(dx: -2, dy: -2).contains(point) {
                toggleCheckbox(lineAt: markerStart)
                return true
            }
        }
        return false
    }

    func toggleCheckbox(lineAt location: Int) {
        guard let e = MarkdownEditing.toggleCheckbox(in: storage.string as NSString, lineAt: location) else { return }
        let sel = MarkdownEditing.mapSelection(textView.selectedRange(), through: [e])
        let before = storage.string
        apply(EditResult(edits: [e], selection: sel), actionName: "Toggle Checkbox", viaTextView: true)
        if storage.string != before, e.replacement.hasPrefix("- [x]") { startCheckAnimation(at: e.range.location) }
    }

    // MARK: Check animation

    /// ~180 ms fill + check draw-in for the checkbox whose marker starts at `location`.
    /// Redraws only that marker's rect from a short timer; skipped under Reduce Motion.
    func startCheckAnimation(at location: Int) {
        guard !reduceMotion else { return }
        layout.checkAnimations[location] = CACurrentMediaTime()
        guard checkTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickCheckAnimations() }
        }
        RunLoop.main.add(t, forMode: .common)
        checkTimer = t
    }

    func tickCheckAnimations() {
        let now = CACurrentMediaTime()
        for (loc, start) in layout.checkAnimations {
            if now - start >= JotLayoutManager.checkAnimationDuration { layout.checkAnimations[loc] = nil }
            if loc < storage.length {
                layout.invalidateDisplay(forCharacterRange: NSRange(location: loc, length: min(6, storage.length - loc)))
            }
        }
        if layout.checkAnimations.isEmpty { checkTimer?.invalidate(); checkTimer = nil }
    }

    func toggleCollapse(lineAt line: LineInfo) {
        let range = line.enclosingRange
        guard range.length > 0 else { return }
        let collapsed = storage.attribute(.jotCollapsed, at: range.location, effectiveRange: nil) != nil
        storage.beginEditing()
        if collapsed { storage.removeAttribute(.jotCollapsed, range: range) } else { storage.addAttribute(.jotCollapsed, value: true, range: range) }
        storage.endEditing()
        styler.style(storage, lineRange: line.range, selection: textView.selectedRange())
        styler.refreshFolds(storage)
        // Keep the caret visible.
        let sel = textView.selectedRange()
        if let f = foldRange(containing: sel.location) {
            textView.setSelectedRange(NSRange(location: max(0, f.location - 1), length: 0))
        }
        notifyCollapsedIfChanged()
        redisplayAfterFoldChange()
    }

    /// Line positions below a fold change move; refresh layout, selection highlight and drawing.
    func redisplayAfterFoldChange() {
        let all = NSRange(location: 0, length: storage.length)
        layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        layout.invalidateDisplay(forCharacterRange: all)
        textView.setSelectedRange(textView.selectedRange())
        textView.setFrameSize(textView.frame.size)
        textView.needsDisplay = true
    }

    /// Expands everything that hides `range` (used when an edit would touch hidden text).
    func unfold(intersecting range: NSRange) {
        let ns = storage.string as NSString
        var changed = false
        storage.beginEditing()
        storage.enumerateAttribute(.jotCollapsed, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            guard v != nil else { return }
            let line = TextLines.lineRange(in: ns, at: r.location)
            if let kids = MarkdownStyler.childrenRange(ns, parent: line), NSIntersectionRange(kids, range).length > 0 || (range.length == 0 && NSLocationInRange(range.location, kids)) {
                storage.removeAttribute(.jotCollapsed, range: r); changed = true
            }
        }
        storage.endEditing()
        if changed {
            styler.style(storage, lineRange: NSRange(location: 0, length: storage.length), selection: textView.selectedRange())
            styler.refreshFolds(storage)
            notifyCollapsedIfChanged()
            redisplayAfterFoldChange()
        }
    }

    func foldRange(containing loc: Int) -> NSRange? {
        guard storage.length > 0 else { return nil }
        for f in styler.foldedRuns(storage) {
            if loc >= f.location && loc < NSMaxRange(f) { return f }
            if loc == NSMaxRange(f) && loc == storage.length { return f }
        }
        return nil
    }

    // MARK: Collapsed persistence

    func currentCollapsedLines() -> [CollapsedLine] {
        var out: [CollapsedLine] = []
        let ns = storage.string as NSString
        var lineIndex = 0
        var scanned = 0
        storage.enumerateAttribute(.jotCollapsed, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            guard v != nil else { return }
            // Count lines up to r.location incrementally.
            var i = scanned
            while i < r.location { if ns.character(at: i) == 0x0A { lineIndex += 1 }; i += 1 }
            scanned = r.location
            let line = TextLines.lineRange(in: ns, at: r.location)
            if MarkdownStyler.childrenRange(ns, parent: line) != nil {
                out.append(CollapsedLine(line: lineIndex, text: ns.substring(with: line.range)))
            }
        }
        return out
    }

    func notifyCollapsedIfChanged() {
        guard let cb = onCollapsedChange else { return }
        let now = currentCollapsedLines()
        if now != lastCollapsed { lastCollapsed = now; cb(now) }
    }

    /// Exposed for tests and for the window: the collapsed items right now.
    public var collapsedLines: [CollapsedLine] { currentCollapsedLines() }

    // MARK: NSTextStorageDelegate

    public func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        if let p = pendingEdited {
            // Shift the previous pending range and union.
            var prev = p
            if prev.location > editedRange.location { prev.location = max(editedRange.location, prev.location + delta) }
            else if NSMaxRange(prev) > editedRange.location { prev.length = max(0, prev.length + delta) }
            let u = NSUnionRange(prev, editedRange)
            pendingEdited = NSRange(location: u.location, length: min(u.length, textStorage.length - u.location))
        } else {
            pendingEdited = editedRange
        }
    }

    // MARK: NSTextViewDelegate

    public func undoManager(for view: NSTextView) -> UndoManager? { undo }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard !isAutoFormatting else { return true }
        if handleSlashCommand(affectedCharRange, replacementString) { return false }
        // Never edit hidden (collapsed) text invisibly: expand and refuse this one edit.
        for f in styler.foldedRuns(storage) where NSIntersectionRange(f, affectedCharRange).length > 0 {
            if !(affectedCharRange.location <= f.location && NSMaxRange(affectedCharRange) >= NSMaxRange(f)) {
                unfold(intersecting: affectedCharRange)
                return false
            }
        }
        return true
    }

    public func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        guard !isAutoFormatting else { return true }
        for (i, v) in affectedRanges.enumerated() {
            if !self.textView(textView, shouldChangeTextIn: v.rangeValue, replacementString: replacementStrings?[i]) { return false }
        }
        return true
    }

    /// Slash commands: a Space / Return about to be inserted at the end of a `/code` or `/quote`
    /// line (any insertion path: keys, accessibility, insertText) is refused and the command is
    /// replaced instead, as a single undoable edit, so ⌘Z gives back exactly `/code`.
    /// Not inside code, not on the title line, never while an input method is composing.
    func handleSlashCommand(_ range: NSRange, _ replacement: String?) -> Bool {
        guard let r = replacement, r == "\n" || r == " ", range.length == 0,
              !textView.hasMarkedText(), !textView.isSettingMarkedText else { return false }
        let ns = storage.string as NSString
        let line = TextLines.lineRange(in: ns, at: range.location)
        guard line.range.location > 0, range.location == NSMaxRange(line.range), line.range.length <= 6,
              MarkdownEditing.slashCommand(named: ns.substring(with: line.range)) != nil else { return false }
        // Evaluate as if the character were inserted (the core rule owns the details).
        let after = ns.replacingCharacters(in: range, with: r) as NSString
        guard let edit = MarkdownEditing.slashCommandEdit(in: after, insertedAt: range.location, inserted: r) else { return false }
        // The same edit expressed on the current text: the inserted char isn't there yet.
        var e = edit.edits[0]
        e.range.length -= 1
        isAutoFormatting = true
        apply(EditResult(edits: [e], selection: edit.selection), actionName: nil)
        isAutoFormatting = false
        textView.scrollRangeToVisible(textView.selectedRange())
        return true
    }

    public func textDidChange(_ notification: Notification) { textDidChangeInternal() }

    func textDidChangeInternal() {
        restylePending()
        if !isAutoFormatting, !textView.hasMarkedText() {
            isAutoFormatting = true
            let sel = textView.selectedRange()
            var ns = storage.string as NSString
            // Code is literal: no checkbox normalization or renumbering there.
            if !isInCode(sel.location) {
                if let norm = MarkdownEditing.checkboxNormalization(in: ns, selection: sel) {
                    apply(norm, actionName: nil)
                    ns = storage.string as NSString
                }
                let around = TextLines.lineRange(in: ns, at: min(textView.selectedRange().location, ns.length)).enclosingRange
                let renum = MarkdownEditing.renumberEdits(in: ns, touching: around)
                if !renum.isEmpty {
                    apply(EditResult(edits: renum, selection: MarkdownEditing.mapSelection(textView.selectedRange(), through: renum)), actionName: nil)
                }
            }
            isAutoFormatting = false
            restylePending()
        }
        // Uncommitted IME text isn't synced or saved; the commit triggers another change.
        guard !textView.hasMarkedText() else { return }
        document?.setText(storage.string, from: self)
        notifyCollapsedIfChanged()
        updateScrollPastEnd()
        updateCopyButtons()
        scheduleLinkToolTips()
    }

    func restylePending() {
        // Don't touch attributes while an input method is composing; restyle once it commits.
        guard !textView.hasMarkedText(), let p = pendingEdited else { return }
        pendingEdited = nil
        let ns = storage.string as NSString
        // ±1 line: the previous line's foldability depends on this one; line 0 is the title.
        var start = min(p.location, ns.length)
        if start > 0 { start = TextLines.lineRange(in: ns, at: start - 1).range.location }
        var end = min(NSMaxRange(p), ns.length)
        let endLine = TextLines.lineRange(in: ns, at: end)
        end = NSMaxRange(endLine.enclosingRange)
        if end < ns.length { end = NSMaxRange(TextLines.lineRange(in: ns, at: end).enclosingRange) }
        // Block context: adding, removing or editing a ``` line changes every line after it.
        let fences = CodeBlocks.fenceCandidates(in: ns)
        if fences.count != lastFenceCount || fences.contains(where: { $0 >= start && $0 <= end }) { end = ns.length }
        lastFenceCount = fences.count
        styler.style(storage, lineRange: NSRange(location: start, length: end - start), selection: textView.selectedRange(), keepTokens: true)
        if end < ns.length { styler.refreshSyntax(storage, after: NSRange(location: start, length: end - start)) }
        styler.endPass()
        styler.refreshFolds(storage)
        updateTypingAttributes()
    }

    public func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
        guard new.length == 0, let f = foldRange(containing: new.location) else { return new }
        // Skip over hidden lines in the direction of travel.
        let backward = new.location < old.location
        if backward || NSMaxRange(f) >= storage.length { return NSRange(location: max(0, f.location - 1), length: 0) }
        return NSRange(location: NSMaxRange(f), length: 0)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard !textView.hasMarkedText() else { return }
        let sel = textView.selectedRange()
        let newLines = revealLines(for: sel)
        styler.updateReveal(storage, lines: NSUnionRange(lastRevealRange, newLines), selection: sel)
        lastRevealRange = newLines
        updateTypingAttributes()
        updateCopyButtons()
    }

    func revealLines(for sel: NSRange) -> NSRange {
        let ns = storage.string as NSString
        let loc = min(sel.location, ns.length)
        return ns.lineRange(for: NSRange(location: loc, length: min(sel.length, ns.length - loc)))
    }

    // MARK: Scroll past end

    @objc func scrollFrameChanged() {
        scheduleLinkToolTips()
        // Keep the document view as wide as the clip view so the container wraps.
        let w = scrollView.contentSize.width
        if abs(textView.frame.width - w) > 0.5 { textView.setFrameSize(NSSize(width: w, height: max(textView.frame.height, scrollView.contentSize.height))) }
        updateInsets()
        updateScrollPastEnd()
    }

    func updateScrollPastEnd() {
        textView.scrollPastEnd = scrollPastEnd
        textView.setFrameSize(textView.frame.size)
    }

    func addControlCursorRects() {
        for key in layout.copyButtonBlocks where key < storage.length {
            if let t = copyTarget(at: key), t.range.location == key {
                textView.addCursorRect(copyButtonRect(for: t), cursor: .pointingHand)
            }
        }
    }
}
