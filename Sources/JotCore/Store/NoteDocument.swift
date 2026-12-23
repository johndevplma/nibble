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

    /// Text last read from or written to disk; used to ignore our own writes.
    @ObservationIgnored var syncedText: String
    /// File-name title (`TitleSanitizer.baseName`) of the text as last read from disk. A note whose
    /// name has no prefix (older versions, added from outside) is renamed only once its first line
    /// changes from this, so merely opening or editing its body keeps its name.
    @ObservationIgnored var diskTitle: String
    @ObservationIgnored weak var store: NoteStore?
    @ObservationIgnored private var observers: [UUID: (owner: WeakBox, handler: (String) -> Void)] = [:]

    init(url: URL, text: String, workspaceID: UUID, store: NoteStore) {
        self.url = url; self.text = text; self.syncedText = text
        self.diskTitle = TitleSanitizer.baseName(forText: text)
        self.workspaceID = workspaceID; self.store = store
    }

    public func setText(_ text: String, from source: AnyObject?) {
        guard text != self.text else { return }
        self.text = text
        isDirty = text != syncedText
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
        syncedText = t
        diskTitle = TitleSanitizer.baseName(forText: t)
        isDirty = false
        guard t != text else { return }
        text = t
        notify(t, except: nil)
    }

    func markSaved() { syncedText = text; isDirty = false }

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
