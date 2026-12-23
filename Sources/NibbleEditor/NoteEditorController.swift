import AppKit
import NibbleCore

/// What the editor needs from a note. `NoteDocument` conforms; tests use fakes.
@MainActor public protocol EditorDocument: AnyObject {
    var text: String { get }
    /// False when the text must not be changed (the file couldn't be read as text).
    var isEditable: Bool { get }
    func setText(_ text: String, from source: AnyObject?)
    func addObserver(_ owner: AnyObject, _ handler: @escaping (String) -> Void) -> UUID
    func removeObserver(_ token: UUID)
}

extension EditorDocument { public var isEditable: Bool { true } }

extension NoteDocument: EditorDocument {}

/// Owns one TextKit 1 stack (storage → NibbleLayoutManager → container → NoteTextView) and
/// implements all editor behavior. The main window and the popover each own one.
@MainActor
public final class NoteEditorController: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
    public let scrollView = EditorScrollView()
    public let textView: NoteTextView
    let storage = NSTextStorage()
    let layout = NibbleLayoutManager()
    public let styler: MarkdownStyler

    /// Main window: true. Popover: false.
    public var scrollPastEnd: Bool { didSet { updateScrollPastEnd() } }
    /// Called when the set of collapsed items changes (user toggle or line shift). nil = view-only collapsing.
    public var onCollapsedChange: (([CollapsedLine]) -> Void)?

    // MARK: Multi-pane hooks (defaults = a plain single editor)

    /// The multi-pane host this editor belongs to (nil = standalone).
    public weak var columnHandler: EditorColumnHandling?

    /// Pane editors: the text is `"\n" + paneText`; line 0 (the lead-in, normally empty) has no
    /// height, draws nothing, can't be selected or edited (except by undo/redo and the silent /
    /// external paths), so the pane's first real line behaves like any body line.
    public var hidesFirstLine = false {
        didSet {
            guard hidesFirstLine != oldValue else { return }
            layout.hidesFirstLine = hidesFirstLine
            invalidateAllLayout()
            redisplayAfterFoldChange()   // also re-sets the selection, which clamps it
            updateScrollPastEnd()
        }
    }

    /// Title editors: a user edit whose replacement contains a line break is refused and handed
    /// to `columnHandler` (`editor(_:wantsLineBreakIn:replacement:)`).
    public var isSingleLine = false

    /// When set, this manager is used for all undo registration (shared by several editors) and
    /// `load` doesn't replace it.
    public var sharedUndoManager: UndoManager?

    /// Called (synchronously, from the text view's `setFrameSize`) when the text view's height changes.
    public var onHeightChange: (() -> Void)?

    /// Overrides the top/bottom text inset (14 compact / 34 regular).
    public var verticalInset: CGFloat? { didSet { if verticalInset != oldValue { updateInsets() } } }

    public private(set) var document: EditorDocument?
    private var observerToken: UUID?
    private var ownUndo = UndoManager()
    /// The manager every undo registration and undo/redo check uses: `sharedUndoManager` when a
    /// host set one, else this editor's own (replaced by `load`).
    private var undo: UndoManager { sharedUndoManager ?? ownUndo }
    private var pendingEdited: NSRange?
    private var isAutoFormatting = false
    /// During `setTextSilently`: the change isn't written to the document.
    private var isSilentUpdate = false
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
        styler.tracksChanges = true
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
        let inset = NSSize(width: side, height: verticalInset ?? (compact ? 14 : 34))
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
        ownUndo = UndoManager()
        isAutoFormatting = true
        storage.beginEditing()
        storage.setAttributedString(NSAttributedString(string: doc?.text ?? ""))
        styler.textLoaded()
        applyCollapsed(collapsed)
        storage.endEditing()
        // Folds are recomputed from the structure on (re)open; while open they are a snapshot.
        styler.applyStructuralFolds(storage)
        isAutoFormatting = false
        pendingEdited = nil
        restyleAll()
        textView.setSelectedRange(NSRange(location: initialCaret(), length: 0))
        // Long blocks open truncated each time a note is loaded (view state, not saved).
        styler.truncateLongBlocks(storage)
        styler.refreshTruncation(storage, selection: textView.selectedRange())
        redisplayAfterFoldChange()
        lastCollapsed = currentCollapsedLines()
        textView.setSelectedRange(NSRange(location: initialCaret(), length: 0))
        textView.isEditable = doc?.isEditable ?? false
        if let doc {
            observerToken = doc.addObserver(self) { [weak self] text in self?.applyExternal(text) }
        }
        textView.scrollToBeginningOfDocument(nil)
    }

    /// Caret on open: the start, except after a `# Title` line so its hidden marker stays hidden.
    /// With a lead-in line: the start of line 1.
    func initialCaret() -> Int {
        if hidesFirstLine { return layout.leadInEnd }
        let ns = storage.string as NSString
        let first = TextLines.lineRange(in: ns, at: 0)
        return MarkdownParser.parse(ns.substring(with: first.range) as NSString).isHeading ? NSMaxRange(first.range) : 0
    }

    /// Swaps the bound document (and its observer) without reloading: no restyle, and selection,
    /// folds and scroll stay. If the new document's text differs from the editor's, the
    /// difference is applied like an external edit.
    public func rebind(_ doc: EditorDocument?) {
        if let t = observerToken { document?.removeObserver(t); observerToken = nil }
        document = doc
        textView.isEditable = doc?.isEditable ?? false
        guard let doc else { return }
        observerToken = doc.addObserver(self) { [weak self] text in self?.applyExternal(text) }
        if doc.text != storage.string { applyExternal(doc.text) }
    }

    /// Replaces the text by its minimal difference like an external edit (folds and truncation
    /// outside the change stay, the selection is mapped) but without registering undo and without
    /// writing to the document. `onCollapsedChange` fires at most once.
    public func setTextSilently(_ text: String) {
        replaceMinimally(with: text, silently: true)
    }

    /// The editor's current text (including the lead-in line, if any).
    public var text: String { storage.string }

    /// The selection (set: clamped to the text and, with a lead-in, to line 1 onwards).
    public var selectedRange: NSRange {
        get { textView.selectedRange() }
        set {
            let len = storage.length
            let loc = min(max(0, newValue.location), len)
            textView.setSelectedRange(NSRange(location: loc, length: min(max(0, newValue.length), len - loc)))
        }
    }

    /// Makes the text view first responder in its window, sets the selection if given (clamped)
    /// and scrolls it into view.
    public func focus(selecting range: NSRange? = nil) {
        textView.window?.makeFirstResponder(textView)
        if let range { selectedRange = range }
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    /// Height that shows the whole text without scrolling: the laid-out text plus the top and
    /// bottom insets. Lays out everything first, at the current width.
    public func fittingHeight() -> CGFloat {
        guard let tc = textView.textContainer else { return 0 }
        layout.ensureLayout(for: tc)
        return ceil(layout.usedRect(for: tc).height) + textView.textContainerInset.height * 2
    }

    private func applyCollapsed(_ entries: [CollapsedLine]) {
        guard !entries.isEmpty else { return }
        let ns = storage.string as NSString
        let (infos, parsed) = MarkdownParser.parseDocument(ns)
        let texts = infos.map { ns.substring(with: $0.range) }
        styler.willAddFolds()
        for i in Collapse.resolve(entries, lineTexts: texts, parsed: parsed) {
            storage.addAttribute(.nibbleCollapsed, value: true, range: infos[i].enclosingRange)
        }
    }

    func restyleAll() {
        styler.styleAll(storage, selection: revealSelection)
        styler.normalizeFolds(storage)
        styler.refreshTruncation(storage, selection: textView.selectedRange())
        lastFenceCount = styler.fences(storage).count
        updateTypingAttributes()
        updateCopyButtons()
        scheduleLinkToolTips()
        lastRevealRange = revealLines(for: textView.selectedRange())
        updateScrollPastEnd()
    }

    // MARK: External text (other editor, disk reload, store edits)

    func applyExternal(_ text: String) {
        textView.isEditable = document?.isEditable ?? false
        replaceMinimally(with: text, silently: false)
    }

    /// Replaces the text by its minimal difference (common prefix / suffix), keeping folds and
    /// truncation outside the change and mapping the selection. `silently`: not undo-registered
    /// and not written back to the document.
    private func replaceMinimally(with text: String, silently: Bool) {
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
        // Long blocks before the edit, by their start after it (nil = start was replaced).
        let delta = (repl as NSString).length - range.length
        let longBefore = Set(styler.longBlocks(storage).compactMap { b -> Int? in
            if b.start < range.location { return b.start }
            if b.start >= NSMaxRange(range) { return b.start + delta }
            return nil
        })
        isAutoFormatting = true
        isSilentUpdate = silently
        apply(EditResult(edits: [edit], selection: sel), actionName: nil, viaTextView: !silently && textView.isEditable)
        isSilentUpdate = false
        isAutoFormatting = false
        truncateBlocksGrownByOtherEditor(longBefore: longBefore)
    }

    /// A block that became long through an edit from elsewhere (the other editor, a disk reload)
    /// opens truncated here like on load, unless the caret is in it. Blocks that were already long
    /// keep this editor's state; the no-truncate-under-you rule is for the editor being typed in.
    func truncateBlocksGrownByOtherEditor(longBefore: Set<Int>) {
        let sel = textView.selectedRange()
        var changed = false
        for b in styler.longBlocks(storage) where !longBefore.contains(b.start) && !styler.isTruncated(storage, b) {
            let block = NSRange(location: b.start, length: NSMaxRange(b.tail) - b.start)
            if NSLocationInRange(sel.location, block) || NSMaxRange(block) == sel.location && sel.location == storage.length { continue }
            styler.setTruncated(storage, b, true)
            changed = true
        }
        guard changed else { return }
        styler.refreshTruncation(storage, selection: sel)
        invalidateAllLayout()
        redisplayAfterFoldChange()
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
        // Title editor: Return (list continuation included) is a plain line break request.
        if isSingleLine, !undo.isUndoing, !undo.isRedoing {
            // From a key handler (not inside an edit transaction): safe to call the host right away.
            if let h = columnHandler { h.editor(self, wantsLineBreakIn: textView.selectedRange(), replacement: "\n") }
            return true
        }
        let ns = storage.string as NSString
        let sel = textView.selectedRange()
        if let r = returnAfterCollapsedHeading(ns, sel) { apply(r, actionName: nil); textView.scrollRangeToVisible(textView.selectedRange()); return true }
        guard var r = MarkdownEditing.returnEdit(in: ns, selection: sel, unit: theme.indentUnit) else { return false }
        // Return at the end of a collapsed item: add the new item after its hidden children.
        if r.edits.count == 1, r.edits[0].range.length == 0, r.edits[0].replacement.hasPrefix("\n") {
            let line = TextLines.lineRange(in: ns, at: sel.location)
            if sel.location == NSMaxRange(line.range), storage.length > 0,
               storage.attribute(.nibbleCollapsed, at: min(line.range.location, storage.length - 1), effectiveRange: nil) != nil,
               let fold = styler.liveFold(storage, parent: line) {
                r = insertion(after: fold, line: r.edits[0].replacement, in: ns)
            }
        }
        apply(r, actionName: nil)
        textView.scrollRangeToVisible(textView.selectedRange())
        return true
    }

    /// Return at the end of a collapsed heading: a new visible line right after what it hides;
    /// the heading stays collapsed (live folds never grow, so the new line stays visible).
    func returnAfterCollapsedHeading(_ ns: NSString, _ sel: NSRange) -> EditResult? {
        guard sel.length == 0, storage.length > 0 else { return nil }
        let line = TextLines.lineRange(in: ns, at: sel.location)
        guard sel.location == NSMaxRange(line.range), line.range.location > 0,
              storage.attribute(.nibbleCollapsed, at: min(line.range.location, storage.length - 1), effectiveRange: nil) != nil,
              MarkdownParser.parse(ns.substring(with: line.range) as NSString).isHeading,
              let fold = styler.liveFold(storage, parent: line) else { return nil }
        return insertion(after: fold, line: "\n", in: ns)
    }

    /// Inserts `text` (a line break + the new line's start) as a new line after the hidden range
    /// `fold`, outside it: at the start of the next line when the fold ends with a line break,
    /// else (a fold reaching the end without one) at the end, where the break joins the fold.
    func insertion(after fold: NSRange, line text: String, in ns: NSString) -> EditResult {
        let end = NSMaxRange(fold)
        if end > 0, ns.character(at: end - 1) == 0x0A {
            let body = String(text.dropFirst())
            return EditResult(edits: [TextEdit(range: NSRange(location: end, length: 0), replacement: body + "\n")],
                              selection: NSRange(location: end + (body as NSString).length, length: 0))
        }
        return EditResult(edits: [TextEdit(range: NSRange(location: end, length: 0), replacement: text)],
                          selection: NSRange(location: end + (text as NSString).length, length: 0))
    }

    /// Hands a line break refused inside `shouldChangeText` (paste, insertText, drop…) to the host on
    /// a later main-queue turn: that is inside NSTextView's edit transaction, where the host must
    /// not touch the editor. (Return calls the host synchronously from `handleReturn` instead.)
    private func requestLineBreak(in range: NSRange, replacement: String) {
        guard columnHandler != nil else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let h = self.columnHandler else { return }
                h.editor(self, wantsLineBreakIn: range, replacement: replacement)
            }
        }
    }

    // MARK: Column commands

    /// Format ▸ Add Column (⌥⌘\): splits the pane at the caret (host decides).
    func addColumnCommand() {
        guard let h = columnHandler else { return }
        guard h.canAddColumn(self) else { NSSound.beep(); return }
        h.addColumn(self)
    }

    func removeColumnCommand() {
        guard let h = columnHandler else { return }
        guard h.canRemoveColumn(self) else { NSSound.beep(); return }
        h.removeColumn(self)
    }

    @discardableResult
    func moveToAdjacentColumn(forward: Bool) -> Bool { columnHandler?.moveToAdjacentColumn(self, forward: forward) ?? false }

    // MARK: Moving out of the editor (Up / Down at its first / last visible line)

    /// Up on the first visible line (`up`) / Down on the last: offers the move to the host.
    /// True = the host handled it.
    func handleMoveOut(up: Bool) -> Bool {
        guard let h = columnHandler else { return false }
        let sel = textView.selectedRange()
        let caret = up ? sel.location : NSMaxRange(sel)
        guard up ? isOnFirstVisibleLine(caret) : isOnLastVisibleLine(caret) else { return false }
        return h.moveOut(of: self, up: up)
    }

    /// Whether `caret` is on the first visual line (the first line, its first fragment).
    func isOnFirstVisibleLine(_ caret: Int) -> Bool {
        let ns = storage.string as NSString
        let first = layout.leadInEnd
        guard first < ns.length else { return true }
        guard TextLines.lineRange(in: ns, at: caret).range.location <= first else { return false }
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(ns.length, first + 1)))
        let g0 = layout.glyphIndexForCharacter(at: first)
        let g1 = layout.glyphIndexForCharacter(at: min(max(caret, first), ns.length - 1))
        return layout.lineFragmentRect(forGlyphAt: g0, effectiveRange: nil) == layout.lineFragmentRect(forGlyphAt: g1, effectiveRange: nil)
    }

    /// Whether `caret` is on the last visual line: its logical line is the last visible one
    /// (a fold reaching the end of the note hides the rest) and it is that line's last fragment.
    func isOnLastVisibleLine(_ caret: Int) -> Bool {
        let ns = storage.string as NSString
        let line = TextLines.lineRange(in: ns, at: caret)
        let next = NSMaxRange(line.enclosingRange)
        if next < ns.length {
            // Only hidden lines follow: a fold to the end of the note that ends without a line break
            // (with one, an empty visible line follows it).
            guard let f = finalFold(truncated: false), f.location <= next, ns.character(at: ns.length - 1) != 0x0A else { return false }
        } else if line.enclosingRange.length != line.range.length {
            return false   // ends with a line break: an empty last line follows
        }
        guard line.enclosingRange.length > 0 else { return true }   // the empty last line
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(ns.length, NSMaxRange(line.range) + 1)))
        let lastChar = NSMaxRange(line.enclosingRange) - 1
        let g0 = layout.glyphIndexForCharacter(at: lastChar)
        let g1 = layout.glyphIndexForCharacter(at: min(caret, lastChar))
        return layout.lineFragmentRect(forGlyphAt: g0, effectiveRange: nil) == layout.lineFragmentRect(forGlyphAt: g1, effectiveRange: nil)
    }

    // MARK: End of document after a fold

    /// The hidden range (a fold, or with `truncated` also a truncated block's tail) that reaches
    /// the end of the document. Keyboard moves pass `truncated: false`: arrowing into a truncated
    /// tail expands the block instead.
    func finalFold(truncated: Bool = true) -> NSRange? {
        let hidden = MarkdownStyler.union(styler.foldedRuns(storage) + (truncated ? styler.runs(of: .nibbleTruncated, storage) : []))
        guard let f = hidden.last, NSMaxRange(f) == storage.length else { return nil }
        return f
    }

    /// Puts the caret on a visible line after a fold that reaches the end of the document,
    /// without expanding it: the empty last line when the fold ends with a line break, else a
    /// line break is added (one undoable edit) and joins the fold. False when no fold reaches the end.
    @discardableResult
    func moveBelowFinalFold(truncated: Bool = true) -> Bool {
        guard let f = finalFold(truncated: truncated) else { return false }
        let ns = storage.string as NSString
        if ns.character(at: NSMaxRange(f) - 1) == 0x0A {
            textView.setSelectedRange(NSRange(location: storage.length, length: 0))
        } else {
            guard textView.isEditable else { return false }
            apply(EditResult(edits: [TextEdit(range: NSRange(location: storage.length, length: 0), replacement: "\n")],
                             selection: NSRange(location: storage.length + 1, length: 0)), actionName: nil)
        }
        textView.scrollRangeToVisible(textView.selectedRange())
        return true
    }

    /// Down arrow on the last visible line of a truncated block: its next line is hidden, so the
    /// block expands first (the caret then moves onto that line).
    func expandTruncatedBelowCaret() {
        let sel = textView.selectedRange()
        guard sel.length == 0 else { return }
        let ns = storage.string as NSString
        let line = TextLines.lineRange(in: ns, at: min(sel.location, ns.length))
        for b in styler.longBlocks(storage) where styler.isTruncated(storage, b) && b.visibleLast.range.location == line.range.location {
            styler.setTruncated(storage, b, false)
            styler.refreshTruncation(storage, selection: sel)
            redisplayAfterFoldChange()
            // moveDown: works from line geometry, which must be current.
            if let tc = textView.textContainer { layout.ensureLayout(for: tc) }
        }
    }

    /// Down arrow on the last visible line (everything after it hidden by a final fold).
    func moveDownIntoFinalFold() -> Bool {
        let sel = textView.selectedRange()
        guard let f = finalFold(truncated: false), f.location > 0, sel.location < f.location else { return false }
        // Only from the last line fragment before the fold (a wrapped line moves down normally first).
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: f.location))
        let caretGlyph = layout.glyphIndexForCharacter(at: min(sel.location, f.location - 1))
        let lastGlyph = layout.glyphIndexForCharacter(at: f.location - 1)
        guard layout.lineFragmentRect(forGlyphAt: caretGlyph, effectiveRange: nil) == layout.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil) else { return false }
        return moveBelowFinalFold(truncated: false)
    }

    /// Whether `point` (view coordinates) is below the last visible line, with a final fold.
    func isBelowFinalFold(_ point: NSPoint) -> Bool {
        guard let f = finalFold(), f.location > 0 else { return false }
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: storage.length))
        let g = layout.glyphIndexForCharacter(at: f.location - 1)
        let line = layout.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        return point.y - textView.textContainerOrigin.y > line.maxY
    }

    func handleIndent(outdent: Bool) -> Bool {
        let ns = storage.string as NSString
        let sel = textView.selectedRange()
        let unit = theme.indentUnit
        let r = outdent ? MarkdownEditing.outdent(in: ns, selection: sel, unit: unit) : MarkdownEditing.indent(in: ns, selection: sel, unit: unit)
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
        CodeBlocks.role(at: location, in: storage.string as NSString, blocks: styler.codeBlocks(storage)) != nil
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
            text = MarkdownEditing.sanitizePaste(t, inCode: false, unit: theme.indentUnit)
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
        if isOnCopyButton(point) || truncationFooter(at: point) != nil { return .pointingHand }
        if checkboxHitRects().contains(where: { $0.contains(point) })
            || visibleChevrons().contains(where: { $0.rect.contains(point) }) { return .pointingHand }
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
        let blocks = styler.codeBlocks(storage)
        var out: [(NSRect, String)] = []
        var loc = ns.lineRange(for: NSRange(location: min(chars.location, ns.length), length: 0)).location
        let end = NSMaxRange(chars)
        while loc <= end, loc <= ns.length {
            let info = TextLines.lineRange(in: ns, at: loc)
            if storage.attribute(.nibbleFolded, at: min(info.range.location, storage.length - 1), effectiveRange: nil) == nil {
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
            // Checkbox / chip / footer cursor rects move with scrolling and edits.
            self.textView.window?.invalidateCursorRects(for: self.textView)
        }
    }

    @objc func visibleRectChanged() { scheduleLinkToolTips() }

    // MARK: Checkbox cursor

    /// Click target (view coordinates) of the checkbox whose marker characters are `marker`: the
    /// marker's glyphs, 2 pt larger all round. Clicks and the pointing-hand cursor use the same rect.
    func checkboxHitRect(_ marker: NSRange) -> NSRect {
        guard let container = textView.textContainer else { return .zero }
        let mg = layout.glyphRange(forCharacterRange: marker, actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: mg, in: container)
        rect.origin.x += textView.textContainerOrigin.x; rect.origin.y += textView.textContainerOrigin.y
        return rect.insetBy(dx: -2, dy: -2)
    }

    /// Hit rects of the checkboxes on the visible lines (not hidden by a fold or truncation).
    func checkboxHitRects() -> [NSRect] { visibleCheckboxes().map(\.rect) }

    /// The visible fold chevrons (headings and list items with children): hit rect (the drawn
    /// chevron, 4 pt larger all round) and the character carrying `.nibbleFoldable`.
    func visibleChevrons() -> [(rect: NSRect, at: Int)] {
        guard storage.length > 0 else { return [] }
        let origin = textView.textContainerOrigin
        var out: [(NSRect, Int)] = []
        storage.enumerateAttribute(.nibbleFoldable, in: visibleCharacterRange()) { v, r, _ in
            guard v != nil, hiddenRun(at: r.location) == nil else { return }
            out.append((layout.foldControlRect(atCharacter: r.location, origin: origin).insetBy(dx: -4, dy: -4), r.location))
        }
        return out
    }

    /// Characters on the visible lines.
    func visibleCharacterRange() -> NSRange {
        guard let container = textView.textContainer else { return NSRange(location: 0, length: 0) }
        let origin = textView.textContainerOrigin
        var visible = textView.visibleRect
        if visible.isEmpty { visible = textView.bounds }
        let gr = layout.glyphRange(forBoundingRect: visible.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        return layout.characterRange(forGlyphRange: gr, actualGlyphRange: nil)
    }

    /// The visible checkboxes: hit rect and marker start.
    func visibleCheckboxes() -> [(rect: NSRect, marker: Int)] {
        guard storage.length > 0 else { return [] }
        var out: [(NSRect, Int)] = []
        storage.enumerateAttribute(.nibbleMarker, in: visibleCharacterRange()) { v, r, _ in
            guard let raw = v as? Int, let deco = MarkerDecoration(rawValue: raw), deco != .bullet,
                  hiddenRun(at: r.location) == nil else { return }
            out.append((checkboxHitRect(r), r.location))
        }
        return out
    }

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
        return BlockCopy.target(at: location, in: storage.string as NSString, blocks: styler.codeBlocks(storage))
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
        updateFooterHover()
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

    // MARK: Long blocks (truncation)

    /// Expands the truncated blocks whose hidden tail `range` touches (a caret inside it, or at
    /// the end of a tail that ends the document without a line break when `caretAtEnd`).
    @discardableResult
    func expandTruncated(touching range: NSRange, caretAtEnd: Bool) -> Bool {
        // Fast path (every keystroke moves the selection): nothing truncated at or around it.
        let probe = NSRange(location: max(0, range.location - 1), length: range.length + 2)
        guard !styler.runs(of: .nibbleTruncated, storage, in: probe).isEmpty else { return false }
        var changed = false
        for b in styler.longBlocks(storage) where styler.isTruncated(storage, b) {
            let t = b.tail
            let inside = range.length > 0 ? NSIntersectionRange(t, range).length > 0
                : NSLocationInRange(range.location, t)
                  || (caretAtEnd && range.location == NSMaxRange(t) && range.location == storage.length
                      && (storage.string as NSString).character(at: range.location - 1) != 0x0A)
            if inside { styler.setTruncated(storage, b, false); changed = true }
        }
        if changed {
            styler.refreshTruncation(storage, selection: textView.selectedRange())
            redisplayAfterFoldChange()
        }
        return changed
    }

    /// The long block whose footer is at `point` (view coordinates).
    func truncationFooter(at point: NSPoint) -> MarkdownStyler.LongBlock? {
        guard storage.length > 0 else { return nil }
        let origin = textView.textContainerOrigin
        for b in styler.longBlocks(storage) {
            let line = styler.isTruncated(storage, b) ? b.visibleLast : b.last
            layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(NSMaxRange(line.enclosingRange), storage.length)))
            if layout.truncationFooterRect(forLineAt: line.range.location, origin: origin).contains(point) { return b }
        }
        return nil
    }

    /// "Show N more lines" / "Show less". A caret left inside the hidden tail moves to the end of
    /// the last visible line.
    func toggleTruncation(_ b: MarkdownStyler.LongBlock) {
        let truncate = !styler.isTruncated(storage, b)
        styler.setTruncated(storage, b, truncate)
        styler.refreshTruncation(storage, selection: textView.selectedRange())
        if truncate {
            let sel = textView.selectedRange()
            if NSIntersectionRange(sel, b.tail).length > 0 || NSLocationInRange(sel.location, b.tail) {
                textView.setSelectedRange(NSRange(location: NSMaxRange(b.visibleLast.range), length: 0))
            }
        }
        redisplayAfterFoldChange()
        updateFooterHover()
    }

    func updateFooterHover() {
        let want = hoverPoint.flatMap { truncationFooter(at: $0) }?.start
        guard want != layout.hoveredFooter else { return }
        layout.hoveredFooter = want
        textView.needsDisplay = true
    }

    // MARK: Clicks

    /// Character index of a click if it lands on a marker / disclosure control.
    func handleClick(at point: NSPoint) -> Bool {
        guard storage.length > 0, let container = textView.textContainer else { return false }
        // Empty area below a note ending in a collapsed section: a visible line after it.
        if isBelowFinalFold(point), textView.isEditable {
            textView.window?.makeFirstResponder(textView)
            if moveBelowFinalFold() { return true }
        }
        // "Show N more lines" / "Show less" footer of a long block.
        if let b = truncationFooter(at: point) { toggleTruncation(b); return true }
        // Checkbox / fold chevron: the same rects that show the pointing hand.
        if textView.isEditable, let box = visibleCheckboxes().first(where: { $0.rect.contains(point) }) {
            toggleCheckbox(lineAt: box.marker)
            return true
        }
        if let chevron = visibleChevrons().first(where: { $0.rect.contains(point) }) {
            toggleCollapse(lineAt: TextLines.lineRange(in: storage.string as NSString, at: chevron.at))
            return true
        }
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
        guard CodeBlocks.role(at: line.range.location, in: ns, blocks: styler.codeBlocks(storage)) == nil else { return false }  // code is literal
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
            if now - start >= NibbleLayoutManager.checkAnimationDuration { layout.checkAnimations[loc] = nil }
            if loc < storage.length {
                layout.invalidateDisplay(forCharacterRange: NSRange(location: loc, length: min(6, storage.length - loc)))
            }
        }
        if layout.checkAnimations.isEmpty { checkTimer?.invalidate(); checkTimer = nil }
    }

    func toggleCollapse(lineAt line: LineInfo) {
        let range = line.enclosingRange
        guard range.length > 0 else { return }
        let collapsed = storage.attribute(.nibbleCollapsed, at: range.location, effectiveRange: nil) != nil
        // Collapsing hides the children as they are now (structure); expanding shows the live fold.
        if collapsed { styler.expand(storage, parent: line) } else { styler.collapse(storage, parent: line) }
        styler.style(storage, lineRange: line.range, selection: textView.selectedRange())
        // Keep the caret visible.
        let sel = textView.selectedRange()
        if let f = foldRange(containing: sel.location) {
            textView.setSelectedRange(NSRange(location: max(0, f.location - 1), length: 0))
        }
        notifyCollapsedIfChanged()
        redisplayAfterFoldChange()
    }

    /// The fold / truncated-tail run containing `location`, if any.
    func hiddenRun(at location: Int) -> NSRange? {
        guard location < storage.length else { return nil }
        var r = NSRange()
        let all = NSRange(location: 0, length: storage.length)
        if storage.attribute(.nibbleFolded, at: location, longestEffectiveRange: &r, in: all) != nil { return r }
        if storage.attribute(.nibbleTruncated, at: location, longestEffectiveRange: &r, in: all) != nil { return r }
        return nil
    }

    func invalidateAllLayout() {
        let all = NSRange(location: 0, length: storage.length)
        layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        textView.needsDisplay = true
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

    /// Expands everything that hides `range` (used when an edit would touch hidden text). Outer
    /// items first; a nested collapsed item that still hides the range is expanded in turn.
    func unfold(intersecting range: NSRange) {
        var changed = false
        for line in styler.collapsedLines(storage) {
            guard let f = styler.liveFold(storage, parent: line) else { continue }
            if NSIntersectionRange(f, range).length > 0 || (range.length == 0 && NSLocationInRange(range.location, f)) {
                styler.expand(storage, parent: line); changed = true
            }
        }
        if changed {
            styler.style(storage, lineRange: NSRange(location: 0, length: storage.length), selection: textView.selectedRange())
            notifyCollapsedIfChanged()
            redisplayAfterFoldChange()
        }
    }

    func foldRange(containing loc: Int) -> NSRange? {
        guard storage.length > 0 else { return nil }
        for f in styler.foldedRuns(storage) {
            if loc >= f.location && loc < NSMaxRange(f) { return f }
            // The end of a fold reaching the end of the document without a final line break is
            // still on the hidden last line; after a final line break it is the visible empty line.
            if loc == NSMaxRange(f), loc == storage.length, (storage.string as NSString).character(at: loc - 1) != 0x0A { return f }
        }
        return nil
    }

    // MARK: Collapsed persistence

    /// The collapsed items (line indices are this editor's own, lead-in line included).
    public func currentCollapsedLines() -> [CollapsedLine] {
        guard styler.mayHaveFolds else { return [] }
        var out: [CollapsedLine] = []
        let ns = storage.string as NSString
        var lineIndex = 0
        var scanned = 0
        let blocks = styler.codeBlocks(storage)
        storage.enumerateAttribute(.nibbleCollapsed, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            guard v != nil else { return }
            // Count lines up to r.location incrementally.
            var i = scanned
            while i < r.location { if ns.character(at: i) == 0x0A { lineIndex += 1 }; i += 1 }
            scanned = r.location
            let line = TextLines.lineRange(in: ns, at: r.location)
            if MarkdownStyler.isCollapsible(ns, line: line, blocks: blocks) {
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
        styler.textChanged()
        stripInheritedFold(textStorage, editedRange)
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

    /// Inserted text never inherits `.nibbleFolded` (a plain-string replace takes the attributes of
    /// the character before): text added after a hidden range stays visible. Kept only when it
    /// lands strictly inside a hidden run, or is whole lines right before one — both only possible
    /// for edits from the other editor, where the text is hidden here.
    func stripInheritedFold(_ s: NSTextStorage, _ r: NSRange) {
        guard r.length > 0, NSMaxRange(r) <= s.length else { return }
        let ns = s.string as NSString
        let wholeLines = (r.location == 0 || ns.character(at: r.location - 1) == 0x0A) && ns.character(at: NSMaxRange(r) - 1) == 0x0A
        for key in [NSAttributedString.Key.nibbleFolded, .nibbleTruncated] {
            let after = NSMaxRange(r) < s.length && s.attribute(key, at: NSMaxRange(r), effectiveRange: nil) != nil
            let before = r.location > 0 && s.attribute(key, at: r.location - 1, effectiveRange: nil) != nil
            if after && (before || wholeLines) { s.addAttribute(key, value: true, range: r) } else { s.removeAttribute(key, range: r) }
        }
    }

    // MARK: NSTextViewDelegate

    public func undoManager(for view: NSTextView) -> UndoManager? { undo }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard !isAutoFormatting else { return true }
        // Undo / redo replay is never intercepted by the pane rules below.
        if !undo.isUndoing, !undo.isRedoing {
            // The lead-in line is inert: nothing may touch it (⌫ at the start of line 1 does nothing).
            if hidesFirstLine, affectedCharRange.location < layout.leadInEnd { return false }
            // Title editor: line breaks go to the host.
            if isSingleLine, let r = replacementString, r.rangeOfCharacter(from: .newlines) != nil {
                requestLineBreak(in: affectedCharRange, replacement: r)
                return false
            }
        }
        if handleSlashCommand(affectedCharRange, replacementString) { return false }
        // Never edit hidden (collapsed) text invisibly: expand and refuse this one edit.
        // Exception: undo/redo of the line break added after a final fold (`moveBelowFinalFold`).
        if isUndoingFinalBreak(affectedCharRange) { return true }
        // Same for a truncated block's hidden tail: show the whole block and refuse this edit;
        // an undo/redo landing there shows the block and goes ahead.
        if expandTruncated(touching: affectedCharRange, caretAtEnd: false) { return undo.isUndoing || undo.isRedoing }
        for f in styler.foldedRuns(storage) where NSIntersectionRange(f, affectedCharRange).length > 0 {
            if !(affectedCharRange.location <= f.location && NSMaxRange(affectedCharRange) >= NSMaxRange(f)) {
                unfold(intersecting: affectedCharRange)
                return false
            }
        }
        return true
    }

    /// An undo/redo that removes only the last character of the document, a line break ending a
    /// hidden range that reaches the end (the break `moveBelowFinalFold` added).
    func isUndoingFinalBreak(_ r: NSRange) -> Bool {
        guard undo.isUndoing || undo.isRedoing, r.length == 1, NSMaxRange(r) == storage.length,
              (storage.string as NSString).character(at: r.location) == 0x0A, let f = finalFold() else { return false }
        return f.length > 1 && NSLocationInRange(r.location, f)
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
        if !isSilentUpdate, let document {
            document.setText(nativeText(), from: self)
        }
        notifyCollapsedIfChanged()
        updateScrollPastEnd()
        updateCopyButtons()
        scheduleLinkToolTips()
    }

    /// The text as a native Swift string, copied in one go. (`storage.string` is read one character
    /// at a time by whoever compares or scans it.)
    private func nativeText() -> String {
        let ns = storage.string as NSString
        let chars = [unichar](unsafeUninitializedCapacity: ns.length) { b, n in
            if let p = b.baseAddress { ns.getCharacters(p, range: NSRange(location: 0, length: ns.length)) }
            n = ns.length
        }
        return String(decoding: chars, as: UTF16.self)
    }

    func restylePending() {
        // Don't touch attributes while an input method is composing; restyle once it commits.
        guard !textView.hasMarkedText(), let p = pendingEdited else { return }
        pendingEdited = nil
        let ns = storage.string as NSString
        // ±1 line: the previous line's foldability depends on this one; line 0 is the title.
        var start = min(p.location, ns.length)
        if start > 0 { start = TextLines.lineRange(in: ns, at: start - 1).range.location }
        // Hidden text right before: TextKit 1 lays its null glyphs out with the visible line above
        // it, so relayout from that line too (else an edit after a fold reuses stale fragments).
        while start > 0, let run = hiddenRun(at: start - 1) {
            start = TextLines.lineRange(in: ns, at: max(0, run.location - 1)).range.location
        }
        var end = min(NSMaxRange(p), ns.length)
        let endLine = TextLines.lineRange(in: ns, at: end)
        end = NSMaxRange(endLine.enclosingRange)
        if end < ns.length { end = NSMaxRange(TextLines.lineRange(in: ns, at: end).enclosingRange) }
        // Block context: adding, removing or editing a ``` line changes every line after it.
        let fences = styler.fences(storage)
        if fences.count != lastFenceCount || fences.contains(where: { $0 >= start && $0 <= end }) { end = ns.length }
        lastFenceCount = fences.count
        styler.style(storage, lineRange: NSRange(location: start, length: end - start), selection: revealSelection, keepTokens: true)
        if end < ns.length { styler.refreshSyntax(storage, after: NSRange(location: start, length: end - start)) }
        styler.endPass()
        let foldsChanged = styler.normalizeFolds(storage)
        let truncChanged = styler.refreshTruncation(storage, selection: textView.selectedRange())
        // A hidden range changed under an edit (e.g. a line break joined a final fold): TextKit 1
        // attaches null glyphs to neighbouring fragments, so a local invalidation leaves stale
        // fragments; relayout everything (rare: hidden ranges seldom change while typing).
        if foldsChanged || truncChanged { invalidateAllLayout() }
        updateTypingAttributes()
    }

    public func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
        var new = new
        if hidesFirstLine {
            // Never into the lead-in line: ⌘A, ⌘↑, a click above the text, Up on line 1 all stop at line 1.
            let lead = layout.leadInEnd
            if new.location < lead {
                let end = NSMaxRange(new)
                new = NSRange(location: lead, length: max(0, end - lead))
            }
        }
        // A selection reaching into a truncated block's hidden lines shows the whole block first.
        expandTruncated(touching: new, caretAtEnd: true)
        guard new.length == 0, let f = foldRange(containing: new.location) else { return new }
        // Skip over hidden lines in the direction of travel.
        let backward = new.location < old.location
        if backward || foldRange(containing: NSMaxRange(f)) != nil { return NSRange(location: max(0, f.location - 1), length: 0) }
        return NSRange(location: NSMaxRange(f), length: 0)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard !textView.hasMarkedText() else { return }
        updateRevealForSelection()
        updateTypingAttributes()
        updateCopyButtons()
    }

    /// The selection that reveals Markdown markers. A pane editor (`hidesFirstLine`) reveals only
    /// while it has focus: several panes show at once and each keeps a caret, so an unfocused
    /// pane whose caret sits on a `## ` line would otherwise show the raw marker.
    var revealSelection: NSRange? {
        if hidesFirstLine, textView.window?.firstResponder !== textView { return nil }
        return textView.selectedRange()
    }

    func updateRevealForSelection() {
        let sel = revealSelection
        let newLines = sel.map { revealLines(for: $0) } ?? NSRange(location: 0, length: 0)
        styler.updateReveal(storage, lines: NSUnionRange(lastRevealRange, newLines), selection: sel)
        lastRevealRange = newLines
    }

    /// Focus moved into or out of this editor.
    func focusChanged() {
        guard hidesFirstLine, !textView.hasMarkedText() else { return }
        updateRevealForSelection()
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
        let origin = textView.textContainerOrigin
        for r in checkboxHitRects() + visibleChevrons().map(\.rect) { textView.addCursorRect(r, cursor: .pointingHand) }
        for b in styler.longBlocks(storage) {
            let line = styler.isTruncated(storage, b) ? b.visibleLast : b.last
            textView.addCursorRect(layout.truncationFooterRect(forLineAt: line.range.location, origin: origin), cursor: .pointingHand)
        }
        for key in layout.copyButtonBlocks where key < storage.length {
            if let t = copyTarget(at: key), t.range.location == key {
                textView.addCursorRect(copyButtonRect(for: t), cursor: .pointingHand)
            }
        }
    }
}

/// The editor's scroll view. With `forwardsScrollWheel` the wheel / trackpad scrolls the enclosing
/// scroll view instead (an editor sized to its content inside an outer scroll view).
public final class EditorScrollView: NSScrollView {
    public var forwardsScrollWheel = false

    public override func scrollWheel(with event: NSEvent) {
        if forwardsScrollWheel, let next = nextResponder { next.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}
