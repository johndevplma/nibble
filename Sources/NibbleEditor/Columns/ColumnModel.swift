import Foundation
import NibbleCore

/// One editable part of a note for an editor: the whole text (1-pane note), the title line, or a
/// pane. Pane slices carry a leading line break: pane editors hide their line 0
/// (`NoteEditorController.hidesFirstLine`), so the pane's first line is never treated as a title.
/// Several editors (main window, popover) observe the same slice, like a `NoteDocument`.
@MainActor public final class ColumnSlice: EditorDocument {
    public enum Kind: Equatable { case whole, title, pane(Int) }
    public let kind: Kind
    public private(set) var text: String
    weak var model: ColumnModel?
    private var observers: [UUID: (owner: SliceWeak, handler: (String) -> Void)] = [:]

    init(kind: Kind, text: String, model: ColumnModel) {
        self.kind = kind; self.text = text; self.model = model
    }

    public var isEditable: Bool { model?.document.isEditable ?? true }

    public func setText(_ t: String, from source: AnyObject?) {
        guard t != text else { return }
        text = t
        notify(except: source)
        model?.sliceChanged(self)
    }

    public func addObserver(_ owner: AnyObject, _ handler: @escaping (String) -> Void) -> UUID {
        let token = UUID()
        observers[token] = (SliceWeak(owner), handler)
        return token
    }

    public func removeObserver(_ token: UUID) { observers[token] = nil }

    /// Text from the model (disk reload, store edit): every editor applies it.
    func receive(_ t: String) {
        guard t != text else { return }
        text = t
        notify(except: nil)
    }

    private func notify(except source: AnyObject?) {
        for (token, o) in observers {
            guard let owner = o.owner.value else { observers[token] = nil; continue }
            if let source, owner === source { continue }
            o.handler(text)
        }
    }

    /// Pane text ↔ pane editor text (one hidden lead-in line).
    static func editorText(forPane p: String) -> String { "\n" + p }
    static func paneText(fromEditor t: String) -> String {
        let ns = t as NSString
        guard ns.length > 0 else { return "" }
        let first = TextLines.lineRange(in: ns, at: 0).enclosingRange
        return ns.substring(from: NSMaxRange(first))
    }
}

final class SliceWeak {
    weak var value: AnyObject?
    init(_ v: AnyObject) { value = v }
}

/// The column structure of one open note, shared by every editor showing it (one per document,
/// see `shared(for:)`). Editors write through the slices; the model serializes the whole note
/// into the document. Text from elsewhere (disk reload, store edits) is re-parsed; the model's
/// own writes never are, so typing a literal separator line or an unclosed fence doesn't
/// restructure the open note.
@MainActor public final class ColumnModel {
    public enum Change { case structure(origin: AnyObject?) }

    public let document: EditorDocument
    /// While a 1-pane note is typed in, this is made from its text only when something asks.
    public private(set) var columns: NoteColumns {
        get {
            if let c = parsedColumns { return c }
            let c = NoteColumns(single: whole?.text ?? document.text)
            parsedColumns = c
            return c
        }
        set { parsedColumns = newValue }
    }
    private var parsedColumns: NoteColumns?
    /// 1-pane note: the whole text. nil with 2+ panes.
    public private(set) var whole: ColumnSlice?
    /// 2+ panes: the title line and each pane. nil / empty for a 1-pane note.
    public private(set) var title: ColumnSlice?
    public private(set) var panes: [ColumnSlice] = []
    public var count: Int { whole != nil ? 1 : columns.count }

    private var token: UUID?
    private var listeners: [UUID: (owner: SliceWeak, handler: (Change) -> Void)] = [:]

    private static var registry: [ObjectIdentifier: SliceWeak] = [:]

    /// The model for `doc`, created on first use (parsed from its text).
    public static func shared(for doc: EditorDocument) -> ColumnModel {
        registry = registry.filter { $0.value.value != nil }
        if let m = registry[ObjectIdentifier(doc)]?.value as? ColumnModel, m.document === doc { return m }
        let m = ColumnModel(doc)
        registry[ObjectIdentifier(doc)] = SliceWeak(m)
        return m
    }

    init(_ doc: EditorDocument) {
        document = doc
        columns = NoteColumns.parse(doc.text)
        makeSlices()
        token = doc.addObserver(self) { [weak self] t in self?.documentChanged(t) }
    }

    deinit {
        if let t = token { let d = document; MainActor.assumeIsolated { d.removeObserver(t) } }
    }

    public func addListener(_ owner: AnyObject, _ handler: @escaping (Change) -> Void) -> UUID {
        let t = UUID()
        listeners[t] = (SliceWeak(owner), handler)
        return t
    }

    public func removeListener(_ token: UUID) { listeners[token] = nil }

    private func makeSlices() {
        if columns.count == 1 {
            whole = ColumnSlice(kind: .whole, text: columns.text, model: self)
            title = nil; panes = []
        } else {
            whole = nil
            title = ColumnSlice(kind: .title, text: columns.title, model: self)
            panes = columns.panes.enumerated().map { ColumnSlice(kind: .pane($0.offset), text: ColumnSlice.editorText(forPane: $0.element), model: self) }
        }
    }

    // MARK: Writes from editors

    func sliceChanged(_ s: ColumnSlice) {
        switch s.kind {
        case .whole:
            guard s === whole else { return }
            parsedColumns = nil
            document.setText(s.text, from: self)
            return
        case .title:
            guard s === title else { return }
            // The title editor never holds a line break; keep only line 0 if something slipped through.
            let ns = s.text as NSString
            let line = TextLines.lineRange(in: ns, at: 0).range
            columns.setTitle(ns.substring(with: line))
        case .pane(let i):
            guard i < panes.count, s === panes[i] else { return }
            columns.setPane(i, ColumnSlice.paneText(fromEditor: s.text))
        }
        write()
    }

    private func write() { document.setText(columns.text, from: self) }

    /// A structural change made by the editor host `origin` (add, split, remove, undo of those).
    /// New slices are made; other hosts are told to rebuild.
    public func replaceStructure(_ new: NoteColumns, origin: AnyObject?) {
        columns = new
        makeSlices()
        write()
        notify(.structure(origin: origin))
    }

    private func notify(_ c: Change) {
        for (t, l) in listeners {
            guard l.owner.value != nil else { listeners[t] = nil; continue }
            l.handler(c)
        }
    }

    // MARK: Text from outside

    private func documentChanged(_ text: String) {
        guard text != (whole?.text ?? columns.text) else { return }
        let new = NoteColumns.parse(text)
        guard new.count == count else {
            columns = new
            makeSlices()
            notify(.structure(origin: nil))
            return
        }
        columns = new.count == 1 ? NoteColumns(single: text) : new
        if let whole { whole.receive(columns.text) }
        title?.receive(columns.title)
        for (i, p) in panes.enumerated() { p.receive(ColumnSlice.editorText(forPane: columns.panes[i])) }
    }
}
