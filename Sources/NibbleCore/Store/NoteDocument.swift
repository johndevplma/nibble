import Foundation
import Observation

/// One open note. The store hands out a single instance per file, so every editor shares it.
@MainActor @Observable
public final class NoteDocument: Identifiable {
    public let id = UUID()
    public internal(set) var url: URL
    public private(set) var text: String
    public private(set) var isDirty = false
    public let workspaceID: UUID
    /// Why the note can't be edited: its file couldn't be read as text, so what is shown is not
    /// what is on disk and must never be written back. Nil for a normal note.
    public private(set) var readOnlyReason: String?
    public var isEditable: Bool { readOnlyReason == nil }
    /// Why the last save failed; nil once a save works. The text is kept and saving is retried.
    public internal(set) var saveError: String?
    /// Title and preview line for lists. Changes only when they do, so typing in the body doesn't
    /// rebuild every list.
    public private(set) var preview: NotePreview
    /// The searchable body, made on demand and dropped when the text changes.
    @ObservationIgnored private var cachedSearchBody: SearchBody?
    var searchBody: SearchBody {
        if let b = cachedSearchBody { return b }
        let b = SearchBody(text); cachedSearchBody = b; return b
    }

    /// Text last read from or written to disk; used to ignore our own writes.
    @ObservationIgnored var syncedText: String
    /// File-name title (`TitleSanitizer.baseName`) of the text as last read from disk. A note whose
    /// name has no prefix (older versions, added from outside) is renamed only once its first line
    /// changes from this, so merely opening or editing its body keeps its name.
    @ObservationIgnored var diskTitle: String
    @ObservationIgnored weak var store: NoteStore?
    @ObservationIgnored private var observers: [UUID: (owner: WeakBox, handler: (String) -> Void)] = [:]

    init(url: URL, text: String, workspaceID: UUID, store: NoteStore, readOnlyReason: String? = nil) {
        self.url = url; self.text = text; self.syncedText = text
        self.readOnlyReason = readOnlyReason
        self.preview = NotePreview(text)
        self.diskTitle = TitleSanitizer.baseName(forText: text)
        self.workspaceID = workspaceID; self.store = store
    }

    public func setText(_ text: String, from source: AnyObject?) {
        guard isEditable else { return }
        // Text from an editor is a bridged NSString; comparing and scanning those is slow.
        var text = text
        text.makeContiguousUTF8()
        guard text != self.text else { return }
        self.text = text
        textChanged()
        let dirty = text != syncedText
        if dirty != isDirty { isDirty = dirty }
        notify(text, except: source)
        store?.scheduleSaveAndRename(self)
    }

    public func addObserver(_ owner: AnyObject, _ handler: @escaping (String) -> Void) -> UUID {
        let token = UUID()
        observers[token] = (WeakBox(owner), handler)
        return token
    }

    public func removeObserver(_ token: UUID) { observers[token] = nil }

    var hasObservers: Bool {
        observers = observers.filter { $0.value.owner.value != nil }
        return !observers.isEmpty
    }

    /// Text came from disk: replace without marking dirty and tell every observer.
    func applyDiskText(_ t: String) {
        let wasReadOnly = !isEditable
        readOnlyReason = nil
        replace(with: t, notifyAlways: wasReadOnly)
    }

    /// The file on disk stopped being readable text: show what there is, but don't touch it.
    func becomeReadOnly(showing t: String, reason: String) {
        readOnlyReason = reason
        replace(with: t, notifyAlways: true)
    }

    private func replace(with t: String, notifyAlways: Bool) {
        syncedText = t
        diskTitle = TitleSanitizer.baseName(forText: t)
        isDirty = false
        saveError = nil
        guard t != text || notifyAlways else { return }
        text = t
        textChanged()
        notify(t, except: nil)
    }

    private func textChanged() {
        cachedSearchBody = nil
        let p = NotePreview(text)
        if p != preview { preview = p }
    }

    func markSaved() {
        syncedText = text; isDirty = false
        if saveError != nil { saveError = nil }
    }

    private func notify(_ t: String, except source: AnyObject?) {
        for (token, o) in observers {
            guard let owner = o.owner.value else { observers[token] = nil; continue }
            if let source, owner === source { continue }
            o.handler(t)
        }
    }
}

final class WeakBox {
    weak var value: AnyObject?
    init(_ v: AnyObject) { value = v }
}
