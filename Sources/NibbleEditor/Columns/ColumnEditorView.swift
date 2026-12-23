import AppKit
import NibbleCore

/// Hosts one note's editors: a single editor for a 1-pane note (today's editor, unchanged), or a
/// full-width title editor above 2–4 equal-width pane editors side by side (they share the width
/// evenly and follow the window as it resizes), separated by a faint hairline. When the
/// panes can't each get `minPaneWidth` (and always in the popover) they stack vertically in one
/// scroll view instead.
///
/// Every editor of a host shares one UndoManager. Structural changes (add / split / remove) keep
/// the editor objects and change their texts silently, registering one undo action that restores
/// the exact previous arrangement, so each pane's earlier typing undo stays valid.
@MainActor
public final class ColumnEditorView: NSView, EditorColumnHandling {
    public static let minPaneWidth: CGFloat = 240

    // MARK: Configuration (set by the app)

    public var theme: EditorTheme { didSet { if theme != oldValue { applyTheme() } } }
    /// Popover: panes always stack.
    public let alwaysStacked: Bool
    /// Scroll past end in the main window (single editor / side-by-side panes).
    public let scrollPastEnd: Bool
    /// Saved collapse state (whole-file line indices) read when editors (re)load.
    public var loadCollapsed: () -> [CollapsedLine] = { [] }
    /// nil = view-only collapsing (popover).
    public var saveCollapsed: (([CollapsedLine]) -> Void)?
    /// Pane count changed (structure op, reload, other editor).
    public var onPaneCountChange: ((Int) -> Void)?
    /// One of this host's editors became first responder.
    public var onFocus: (() -> Void)?

    // MARK: State

    public private(set) var model: ColumnModel?
    public let undoManagerForEditors = UndoManager()
    /// 2+ panes: the title editor.
    public private(set) var titleEditor: NoteEditorController?
    /// 1 pane: the one editor (whole text). 2+ panes: one per pane.
    public private(set) var paneEditors: [NoteEditorController] = []
    public var paneCount: Int { model?.count ?? 1 }
    public var canAddPane: Bool { model?.document.isEditable == true && paneCount < NoteColumns.maxPanes }
    private var listenerToken: UUID?
    private weak var lastFocused: NoteEditorController?

    enum Mode: Equatable { case single, sideBySide, stacked }
    private(set) var mode: Mode = .single

    // Views
    private let stackScroll = NSScrollView()
    private let stackDocument = FlippedView()
    /// Hairlines between panes (vertical side by side, horizontal stacked).
    private var dividers: [DividerView] = []

    public init(theme: EditorTheme, alwaysStacked: Bool, scrollPastEnd: Bool) {
        self.theme = theme
        self.alwaysStacked = alwaysStacked
        self.scrollPastEnd = scrollPastEnd
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        clipsToBounds = true
        stackScroll.documentView = stackDocument
        stackScroll.hasVerticalScroller = true
        stackScroll.autohidesScrollers = true
        stackScroll.drawsBackground = true
        stackDocument.autoresizingMask = [.width]
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        // Views don't clip by default (macOS 14+) and the dirty rect can reach past the bounds:
        // fill only our own area, or the paper covers siblings (the popover header).
        theme.colors.paper.setFill()
        dirtyRect.intersection(bounds).fill()
    }

    private func applyColors() {
        stackScroll.backgroundColor = theme.colors.paper
        for d in dividers { d.color = theme.colors.columnRule; d.needsDisplay = true }
        needsDisplay = true
    }

    // MARK: Binding

    /// Shows `doc` (nil: nothing). Rebinding the same document is a no-op.
    public func bind(_ doc: EditorDocument?) {
        if doc === model?.document { return }
        if let t = listenerToken { model?.removeListener(t); listenerToken = nil }
        model = doc.map { ColumnModel.shared(for: $0) }
        if let model {
            listenerToken = model.addListener(self) { [weak self] change in self?.modelChanged(change) }
        }
        rebuild(focusPane: nil)
    }

    private func modelChanged(_ change: ColumnModel.Change) {
        guard case .structure(let origin) = change, origin !== self else { return }
        // Another editor or the disk changed the structure: rebuild, keep the caret's pane.
        let focused = focusedPaneIndex()
        rebuild(focusPane: focused)
    }

    /// Fresh editors for the model's current structure (load, reload, other host's change).
    private func rebuild(focusPane: Int?) {
        for e in allEditors { e.scrollView.removeFromSuperview() }
        undoManagerForEditors.removeAllActions()
        titleEditor = nil
        paneEditors = []
        guard let model else {
            let e = makeEditor()
            configure(e, role: .whole, count: 1)
            e.load(nil)
            paneEditors = [e]
            arrange(force: true)
            onPaneCountChange?(1)
            return
        }
        let saved = loadCollapsed()
        if model.count == 1, let whole = model.whole {
            let e = makeEditor()
            configure(e, role: .whole, count: 1)
            e.load(whole, collapsed: saved)
            paneEditors = [e]
        } else if let title = model.title {
            let t = makeEditor()
            configure(t, role: .title, count: model.count)
            t.load(title)
            titleEditor = t
            for (i, slice) in model.panes.enumerated() {
                let e = makeEditor()
                configure(e, role: .pane(i), count: model.count)
                let local = model.columns.collapsed(saved, inPane: i).map { CollapsedLine(line: $0.line + 1, text: $0.text) }
                e.load(slice, collapsed: local)
                paneEditors.append(e)
            }
        }
        arrange(force: true)
        if let f = focusPane, window != nil {
            let e = model.count == 1 ? paneEditors[0] : paneEditors[min(f, paneEditors.count - 1)]
            e.focus(selecting: nil)
        }
        onPaneCountChange?(model.count)
    }

    /// Focus for a freshly opened note: the title (end of line 0, as before).
    public func focusEditor() {
        let e = titleEditor ?? paneEditors.first
        e?.focus(selecting: nil)
    }

    var allEditors: [NoteEditorController] { (titleEditor.map { [$0] } ?? []) + paneEditors }

    // MARK: Editor setup

    enum Role: Equatable { case whole, title, pane(Int) }

    private func makeEditor() -> NoteEditorController {
        let e = NoteEditorController(theme: theme, scrollPastEnd: scrollPastEnd)
        e.sharedUndoManager = undoManagerForEditors
        e.columnHandler = self
        e.onHeightChange = { [weak self] in self?.editorHeightChanged() }
        return e
    }

    private func role(of e: NoteEditorController) -> Role? {
        if e === titleEditor { return .title }
        guard let i = paneEditors.firstIndex(where: { $0 === e }) else { return nil }
        return paneEditors.count == 1 && titleEditor == nil ? .whole : .pane(i)
    }

    private func editorTheme(_ role: Role) -> EditorTheme {
        guard role != .whole else { return theme }
        var t = theme
        t.maxTextWidth = 0   // panes fill the editor area; the width setting is for 1-pane notes
        return t
    }

    private func configure(_ e: NoteEditorController, role: Role, count: Int) {
        let stacked = isStacked(count: count)
        e.theme = editorTheme(role)
        e.hidesFirstLine = { if case .pane = role { return true }; return false }()
        e.isSingleLine = role == .title
        switch role {
        case .whole:
            e.verticalInset = nil
            e.scrollPastEnd = scrollPastEnd
            e.scrollView.forwardsScrollWheel = false
            e.scrollView.hasVerticalScroller = true
            e.textView.setAccessibilityLabel(nil)
            e.onCollapsedChange = saveCollapsed.map { save in { lines in save(lines) } }
        case .title:
            e.verticalInset = 4
            e.scrollPastEnd = false
            e.scrollView.forwardsScrollWheel = true
            e.scrollView.hasVerticalScroller = false
            e.textView.setAccessibilityLabel("Title")
            e.onCollapsedChange = nil
        case .pane(let i):
            e.verticalInset = stacked ? 6 : 12
            e.scrollPastEnd = stacked ? false : scrollPastEnd
            e.scrollView.forwardsScrollWheel = stacked
            e.scrollView.hasVerticalScroller = !stacked
            e.textView.setAccessibilityLabel("Column \(i + 1) of \(count)")
            e.onCollapsedChange = saveCollapsed == nil ? nil : { [weak self] _ in self?.saveMergedCollapsed() }
        }
    }

    private func applyTheme() {
        for e in allEditors { if let r = role(of: e) { e.theme = editorTheme(r) } }
        applyColors()
        needsLayout = true
    }

    private func saveMergedCollapsed() {
        guard let save = saveCollapsed, let model else { return }
        if titleEditor == nil, let e = paneEditors.first { save(e.currentCollapsedLines()); return }
        let perPane = paneEditors.map { e in
            e.currentCollapsedLines().compactMap { $0.line >= 1 ? CollapsedLine(line: $0.line - 1, text: $0.text) : nil }
        }
        save(model.columns.fileCollapsed(perPane))
    }

    // MARK: Layout

    private func isStacked(count: Int) -> Bool {
        guard count > 1 else { return false }
        if alwaysStacked { return true }
        let need = CGFloat(count) * Self.minPaneWidth
        return bounds.width < need
    }

    private var wantedMode: Mode {
        paneEditors.count <= 1 && titleEditor == nil ? .single : (isStacked(count: paneEditors.count) ? .stacked : .sideBySide)
    }

    /// Puts the editors' scroll views where the current mode wants them.
    private func arrange(force: Bool = false) {
        let m = wantedMode
        guard force || m != mode else { needsLayout = true; return }
        let firstResponder = window?.firstResponder
        // Moving scroll views between containers resizes them through odd intermediate sizes;
        // keep each editor's scroll position (side by side ↔ side by side keeps it exactly).
        let origins = allEditors.map { ($0, $0.scrollView.contentView.bounds.origin) }
        let keepScroll = mode == m || m != .stacked
        mode = m
        for e in allEditors { e.scrollView.removeFromSuperview() }
        stackScroll.removeFromSuperview()
        for d in dividers { d.removeFromSuperview() }
        dividers = []
        func divider(in parent: NSView) {
            let d = DividerView()
            d.color = theme.colors.columnRule
            parent.addSubview(d)
            dividers.append(d)
        }
        // Roles depend on the mode (insets, scrolling): reconfigure.
        for e in allEditors { if let r = role(of: e) { configure(e, role: r, count: paneEditors.count) } }
        switch m {
        case .single:
            if let e = paneEditors.first { addSubview(e.scrollView) }
        case .sideBySide:
            if let t = titleEditor { addSubview(t.scrollView) }
            for e in paneEditors { addSubview(e.scrollView) }
            for _ in paneEditors.dropFirst() { divider(in: self) }   // above the panes
        case .stacked:
            addSubview(stackScroll)
            if let t = titleEditor { stackDocument.addSubview(t.scrollView) }
            for (i, e) in paneEditors.enumerated() {
                if i > 0 { divider(in: stackDocument) }
                stackDocument.addSubview(e.scrollView)
            }
        }
        layoutNow()
        for (e, o) in origins where e.scrollView.superview != nil {
            let y = keepScroll && m != .stacked ? o.y : 0
            e.scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            e.scrollView.reflectScrolledClipView(e.scrollView.contentView)
        }
        if let fr = firstResponder as? NSView, fr.window == nil || fr.window === window, let tv = fr as? NoteTextView, allEditors.contains(where: { $0.textView === tv }) {
            window?.makeFirstResponder(tv)
        }
    }

    public override func layout() {
        super.layout()
        if wantedMode != mode { arrange() } else { layoutNow() }
    }

    private var isLayingOut = false

    private func layoutNow() {
        guard !isLayingOut else { return }
        isLayingOut = true
        defer { isLayingOut = false }
        let b = bounds
        switch mode {
        case .single:
            paneEditors.first?.scrollView.frame = b
        case .sideBySide:
            var y: CGFloat = 0
            if let t = titleEditor {
                let top = topPadding
                t.scrollView.frame = NSRect(x: 0, y: top, width: b.width, height: 1000)
                let h = ceil(t.fittingHeight())
                t.scrollView.frame = NSRect(x: 0, y: top, width: b.width, height: h)
                y = top + h
            }
            // Equal widths, recomputed on every layout so the panes follow the window.
            let n = paneEditors.count
            let h = max(0, b.height - y)
            let line = DividerView.hairline(in: window)
            for (i, e) in paneEditors.enumerated() {
                let x0 = (b.width * CGFloat(i) / CGFloat(n)).rounded()
                let x1 = (b.width * CGFloat(i + 1) / CGFloat(n)).rounded()
                e.scrollView.frame = NSRect(x: x0, y: y, width: x1 - x0, height: h)
                if i > 0, i - 1 < dividers.count {
                    dividers[i - 1].frame = NSRect(x: x0, y: y + 8, width: line, height: max(0, h - 16))
                }
            }
        case .stacked:
            stackScroll.frame = b
            let w = stackScroll.contentSize.width
            var y: CGFloat = topPadding
            func place(_ v: NSView, _ h: CGFloat) { v.frame = NSRect(x: 0, y: y, width: w, height: h); y += h }
            if let t = titleEditor {
                t.scrollView.frame = NSRect(x: 0, y: y, width: w, height: 1000)
                place(t.scrollView, ceil(t.fittingHeight()))
            }
            for (i, e) in paneEditors.enumerated() {
                if i > 0, i - 1 < dividers.count {
                    let d = dividers[i - 1]
                    d.frame = NSRect(x: 24, y: y + 6, width: max(0, w - 48), height: DividerView.hairline(in: window))
                    y += 13
                }
                e.scrollView.frame = NSRect(x: 0, y: y, width: w, height: 1000)
                var h = ceil(e.fittingHeight())
                // The last pane takes the rest of the visible height (clicks below the text land there).
                if i == paneEditors.count - 1 { h = max(h, stackScroll.contentSize.height - y) }
                place(e.scrollView, h)
            }
            stackDocument.frame = NSRect(x: 0, y: 0, width: w, height: max(y, stackScroll.contentSize.height))
        }
    }

    private var topPadding: CGFloat { bounds.width < 520 ? 10 : 30 }

    private func editorHeightChanged() {
        guard mode != .single, !isLayingOut else { return }
        needsLayout = true
    }

    // MARK: Focus

    private func focusedPaneIndex() -> Int? {
        guard let tv = window?.firstResponder as? NoteTextView else { return nil }
        if let i = paneEditors.firstIndex(where: { $0.textView === tv }) { return i }
        return titleEditor?.textView === tv ? 0 : nil
    }

    // MARK: Structural changes

    /// Editors and structure at one moment; undo/redo move between two of these.
    struct Arrangement {
        var columns: NoteColumns
        var title: NoteEditorController?
        var panes: [NoteEditorController]
    }

    private var current: Arrangement? {
        guard let model else { return nil }
        return Arrangement(columns: model.columns, title: titleEditor, panes: paneEditors)
    }

    /// The toolbar button: an empty pane at the far right.
    public func addEmptyPane() {
        guard canAddPane, let cur = current, let new = cur.columns.addingEmptyPane() else { NSSound.beep(); return }
        var a = Arrangement(columns: new, title: cur.title, panes: cur.panes)
        if a.title == nil { a.title = makeEditor() }
        a.panes.append(makeEditor())
        transition(to: a, focus: (new.count - 1, 0), from: cur, undoFocus: caretFocus(), action: "Add Column")
    }

    /// Where the caret is now, as (pane, offset in the pane text); title → pane 0 start.
    private func caretFocus() -> (Int, Int)? {
        guard let model, let tv = window?.firstResponder as? NoteTextView,
              let e = allEditors.first(where: { $0.textView === tv }) else { return nil }
        return position(in: e, model.columns)
    }

    private func position(in e: NoteEditorController, _ columns: NoteColumns) -> (Int, Int)? {
        let loc = e.selectedRange.location
        switch role(of: e) {
        case .whole:
            let p = columns.location(ofTextOffset: loc)
            return (0, p.pane == nil ? 0 : p.offset)
        case .title: return (0, 0)
        case .pane(let i): return (i, max(0, loc - 1))
        case nil: return nil
        }
    }

    private func transition(to target: Arrangement, focus: (Int, Int)?, from source: Arrangement, undoFocus: (Int, Int)?, action: String) {
        apply(target, focus: focus)
        let u = undoManagerForEditors
        u.registerUndo(withTarget: self) { host in
            host.transition(to: source, focus: undoFocus, from: target, undoFocus: focus, action: action)
        }
        u.setActionName(action)
    }

    /// Makes `a` current: model structure, editor texts (silently), roles, views, focus.
    private func apply(_ a: Arrangement, focus: (Int, Int)?) {
        guard let model else { return }
        let origins = allEditors.map { ($0, $0.scrollView.contentView.bounds.origin, $0.hidesFirstLine) }
        let removed = allEditors.filter { e in !(a.panes.contains { $0 === e } || a.title === e) }
        for e in removed { e.scrollView.removeFromSuperview() }
        model.replaceStructure(a.columns, origin: self)
        titleEditor = a.columns.count > 1 ? a.title : nil
        paneEditors = a.panes
        let count = a.columns.count
        func bindEditor(_ e: NoteEditorController, _ slice: ColumnSlice, _ role: Role) {
            if e.document == nil {
                configure(e, role: role, count: count)
                e.load(slice)
            } else {
                // Only a role change flips the lead-in (flipping it shows line 0 for a moment and
                // the clip view scrolls by its height).
                let pane: Bool = { if case .pane = role { return true }; return false }()
                if e.hidesFirstLine != pane { e.hidesFirstLine = false }
                e.isSingleLine = false
                e.setTextSilently(slice.text)
                configure(e, role: role, count: count)
                e.rebind(slice)
            }
        }
        if count == 1, let w = model.whole, let e = paneEditors.first {
            bindEditor(e, w, .whole)
        } else if let t = titleEditor, let ts = model.title {
            bindEditor(t, ts, .title)
            for (i, e) in paneEditors.enumerated() where i < model.panes.count { bindEditor(e, model.panes[i], .pane(i)) }
        }
        arrange(force: true)
        if mode == .sideBySide {
            // Panes that stayed panes keep their scroll position.
            for (e, o, wasPane) in origins where wasPane && e.hidesFirstLine && e.scrollView.superview != nil {
                e.scrollView.contentView.scroll(to: NSPoint(x: 0, y: o.y))
                e.scrollView.reflectScrolledClipView(e.scrollView.contentView)
            }
        }
        saveMergedCollapsed()
        if let (p, o) = focus { focusPane(p, offset: o) }
        onPaneCountChange?(count)
    }

    private func focusPane(_ p: Int, offset: Int) {
        guard let model else { return }
        if model.count == 1, let e = paneEditors.first {
            e.focus(selecting: NSRange(location: model.columns.textOffset(pane: 0, offset: offset), length: 0))
        } else if p < paneEditors.count {
            paneEditors[p].focus(selecting: NSRange(location: offset + 1, length: 0))
        }
    }

    // MARK: EditorColumnHandling

    public func canAddColumn(_ editor: NoteEditorController) -> Bool { canAddPane }

    public func canRemoveColumn(_ editor: NoteEditorController) -> Bool {
        guard paneCount > 1, let r = role(of: editor) else { return false }
        if case .pane = r { return true }
        return false
    }

    public func addColumn(_ editor: NoteEditorController) {
        guard let cur = current, let (p, o) = position(in: editor, cur.columns),
              let (new, caret) = cur.columns.splitting(pane: p, at: o) else { NSSound.beep(); return }
        var a = Arrangement(columns: new, title: cur.title, panes: cur.panes)
        if a.title == nil { a.title = makeEditor() }
        a.panes.insert(makeEditor(), at: min(p + 1, a.panes.count))
        transition(to: a, focus: caret, from: cur, undoFocus: (p, o), action: "Add Column")
    }

    public func removeColumn(_ editor: NoteEditorController) {
        guard let cur = current, case .pane(let k)? = role(of: editor),
              let (new, caret) = cur.columns.removingPane(k) else { NSSound.beep(); return }
        let before = position(in: editor, cur.columns)
        var a = Arrangement(columns: new, title: cur.title, panes: cur.panes)
        a.panes.remove(at: k)
        if new.count == 1 { a.title = nil }
        transition(to: a, focus: caret, from: cur, undoFocus: before, action: "Remove Column")
    }

    public func moveToAdjacentColumn(_ editor: NoteEditorController, forward: Bool) -> Bool {
        guard titleEditor != nil else { return false }
        let target: NoteEditorController?
        switch role(of: editor) {
        case .title: target = forward ? paneEditors.first : nil
        case .pane(let i):
            let j = i + (forward ? 1 : -1)
            target = j >= 0 && j < paneEditors.count ? paneEditors[j] : nil
        default: target = nil
        }
        guard let target else { NSSound.beep(); return true }
        target.focus(selecting: nil)
        return true
    }

    public func moveOut(of editor: NoteEditorController, up: Bool) -> Bool {
        guard let title = titleEditor else { return false }
        func toEnd(_ e: NoteEditorController) { e.focus(selecting: NSRange(location: (e.text as NSString).length, length: 0)) }
        func toStart(_ e: NoteEditorController) { e.focus(selecting: NSRange(location: e === title ? 0 : 1, length: 0)) }
        switch role(of: editor) {
        case .title:
            guard !up, let first = paneEditors.first else { return false }
            toStart(first); return true
        case .pane(let i):
            if up {
                if mode == .stacked, i > 0 { toEnd(paneEditors[i - 1]) } else { toEnd(title) }
                return true
            }
            guard mode == .stacked, i + 1 < paneEditors.count else { return false }
            toStart(paneEditors[i + 1]); return true
        default: return false
        }
    }

    /// Return / a pasted line break in the title: the text after the break becomes the first line
    /// of pane 1 (one undo step). Return at the end of the title with an empty pane 1 only moves there.
    public func editor(_ editor: NoteEditorController, wantsLineBreakIn range: NSRange, replacement: String) {
        guard editor === titleEditor, let pane = paneEditors.first else { return }
        let t = editor.text as NSString
        let combined = t.replacingCharacters(in: range, with: replacement) as NSString
        let br = TextLines.lineRange(in: combined, at: 0)
        let head = combined.substring(with: br.range)
        let tail = combined.substring(from: NSMaxRange(br.enclosingRange))
        let paneText = ColumnSlice.paneText(fromEditor: pane.text)
        let caretInTail = (replacement as NSString).length - (NSMaxRange(br.enclosingRange) - range.location)
        let u = undoManagerForEditors
        u.beginUndoGrouping()
        let titleRange = NSRange(location: range.location, length: t.length - range.location)
        let newTitlePart = (head as NSString).substring(from: min(range.location, (head as NSString).length))
        if titleRange.length > 0 || !newTitlePart.isEmpty { registeredReplace(editor, titleRange, newTitlePart) }
        var caret = 1
        if !(tail.isEmpty && paneText.isEmpty) {
            let insert = tail + (paneText.isEmpty ? "" : "\n")
            registeredReplace(pane, NSRange(location: 1, length: 0), insert)
            caret = 1 + max(0, caretInTail)
        }
        u.endUndoGrouping()
        u.setActionName("Typing")
        pane.focus(selecting: NSRange(location: caret, length: 0))
    }

    private func registeredReplace(_ e: NoteEditorController, _ r: NSRange, _ s: String) {
        let tv = e.textView
        guard let storage = tv.textStorage, tv.shouldChangeText(in: r, replacementString: s) else { return }
        storage.replaceCharacters(in: r, with: s)
        tv.didChangeText()
    }

    public func editorDidBecomeFirstResponder(_ editor: NoteEditorController) {
        lastFocused = editor
        onFocus?()
    }

    /// The editor that last had focus in this host (for menu commands from outside, e.g. a toolbar).
    public var focusedEditor: NoteEditorController? { lastFocused }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Hairline between panes: one device pixel, faint.
final class DividerView: NSView {
    var color: NSColor = .separatorColor
    static func hairline(in window: NSWindow?) -> CGFloat { 1 / max(window?.backingScaleFactor ?? 2, 1) }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
