import Foundation
import Observation

/// Single source of truth for workspaces, the note tree, open documents, trash and metadata.
@MainActor @Observable
public final class NoteStore {
    public private(set) var workspaces: [Workspace] = []
    /// The workspace with this id, if it still exists. Each surface (popover, every main window)
    /// keeps its own workspace selection; the store has no "current" workspace.
    public func workspace(id: UUID?) -> Workspace? { id.flatMap { id in workspaces.first { $0.id == id } } }

    /// The single selection older versions kept for both window and popover; read once to seed
    /// each surface's own selection on upgrade (nil when unset or no longer a workspace).
    public var legacyCurrentWorkspaceID: UUID? {
        defaults.string(forKey: Keys.current).flatMap(UUID.init(uuidString:)).flatMap { workspace(id: $0)?.id }
    }
    public private(set) var trees: [UUID: [TreeNode]] = [:]
    /// Bumped when a pin changes (workspace state isn't observed), so lists re-sort.
    private var pinChanges = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private let renameDelay: Duration
    @ObservationIgnored private var documents: [String: NoteDocument] = [:]   // keyed by path
    @ObservationIgnored private var saveTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var renameTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var states: [UUID: WorkspaceState] = [:]
    @ObservationIgnored private var watcher: FileWatcher?
    /// Paths made by `newNoteDocument` that may be discarded while still empty.
    @ObservationIgnored private var freshNotes: Set<String> = []
    @ObservationIgnored private let fm = FileManager.default
    /// Clock and ID source for new file-name prefixes (replaceable in tests).
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored var makeNoteID: () -> String = { NoteFileName.randomID() }

    private enum Keys {
        static let workspaces = "jot.workspaces"
        static let current = "jot.currentWorkspaceID"
    }

    public init(defaults: UserDefaults = .standard, saveDelay: Duration = .milliseconds(400),
                renameDelay: Duration = .seconds(1), watchFileSystem: Bool = true) {
        self.defaults = defaults; self.saveDelay = saveDelay; self.renameDelay = renameDelay
        if let d = defaults.data(forKey: Keys.workspaces),
           let ws = try? JSONDecoder().decode([Workspace].self, from: d) { workspaces = ws }
        assignMissingAccents()
        if watchFileSystem {
            watcher = FileWatcher { [weak self] in self?.checkAllForExternalChanges() }
        }
        for w in workspaces { refresh(workspaceID: w.id) }
        rewatch()
    }

    // MARK: Workspaces

    @discardableResult
    public func addWorkspace(url: URL) -> Workspace {
        let u = Self.norm(url)
        if let existing = workspaces.first(where: { $0.url.path == u.path }) { return existing }
        let w = Workspace(url: u, accent: WorkspaceAccent.next(after: workspaces.compactMap(\.accent)))
        workspaces.append(w)
        persistWorkspaces()
        refresh(workspaceID: w.id)
        rewatch()
        return w
    }

    /// Forgets the workspace. Never touches its files.
    public func removeWorkspace(id: UUID) {
        for d in documents.values where d.workspaceID == id { flush(d) }
        documents = documents.filter { $0.value.workspaceID != id }
        workspaces.removeAll { $0.id == id }
        trees[id] = nil; states[id] = nil
        persistWorkspaces()
        rewatch()
    }

    public func moveWorkspace(fromOffsets: IndexSet, toOffset: Int) {
        let moving = fromOffsets.map { workspaces[$0] }
        var rest = workspaces.enumerated().filter { !fromOffsets.contains($0.offset) }.map(\.element)
        let dest = toOffset - fromOffsets.filter { $0 < toOffset }.count
        rest.insert(contentsOf: moving, at: max(0, min(dest, rest.count)))
        workspaces = rest
        persistWorkspaces()
    }

    /// ⌘1–⌘9: the workspace at this position, if there is one.
    public func workspaceID(atIndex i: Int) -> UUID? {
        workspaces.indices.contains(i) ? workspaces[i].id : nil
    }

    /// Picks a palette color (clearing any custom color).
    public func setAccent(_ accent: WorkspaceAccent, forWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[i].accent != accent || workspaces[i].customColor != nil else { return }
        workspaces[i].accent = accent
        workspaces[i].customColor = nil
        persistWorkspaces()
    }

    /// A custom color for the workspace (the palette color stays as the fallback).
    public func setCustomColor(_ color: HexColor, forWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }), workspaces[i].customColor != color.hex else { return }
        workspaces[i].customColor = color.hex
        persistWorkspaces()
    }

    /// Workspaces saved before accents existed get the next unused colors, in list order.
    private func assignMissingAccents() {
        guard workspaces.contains(where: { $0.accent == nil }) else { return }
        for i in workspaces.indices where workspaces[i].accent == nil {
            workspaces[i].accent = WorkspaceAccent.next(after: workspaces.compactMap(\.accent))
        }
        persistWorkspaces()
    }

    private func persistWorkspaces() {
        if let d = try? JSONEncoder().encode(workspaces) { defaults.set(d, forKey: Keys.workspaces) }
    }

    private func rewatch() { watcher?.watch(workspaces.map(\.url)) }

    func workspace(containing url: URL) -> Workspace? {
        let p = Self.norm(url).path
        return workspaces.first { p == $0.url.path || p.hasPrefix($0.url.path + "/") }
    }

    private func relativePath(_ url: URL, in ws: Workspace) -> String {
        String(Self.norm(url).path.dropFirst(ws.url.path.count + 1))
    }

    // MARK: Tree

    public func refresh(workspaceID: UUID) {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return }
        let t = listing(ws.url)
        if trees[workspaceID] != t { trees[workspaceID] = t }
    }

    private func listing(_ folder: URL) -> [TreeNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .creationDateKey]
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles]) else { return [] }
        var folders: [FolderItem] = [], notes: [NoteItem] = []
        for raw in items where !raw.lastPathComponent.hasPrefix(".") {
            // Keep paths in the workspace's own spelling (FileManager may return /private/var vs /var).
            let u = folder.appendingPathComponent(raw.lastPathComponent)
            let v = try? raw.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true {
                folders.append(FolderItem(url: u, name: u.lastPathComponent, children: listing(u)))
            } else if u.pathExtension.lowercased() == "md" {
                let modified = v?.contentModificationDate ?? .distantPast
                // The title is the first line on disk, never the file name (cached by mtime).
                let title = TitleSanitizer.displayTitle(forText: cachedFileText(u, modified: modified))
                notes.append(NoteItem(url: u, title: title, modified: modified, created: v?.creationDate ?? modified))
            }
        }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        notes.sort { $0.modified != $1.modified ? $0.modified > $1.modified
                     : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return folders.map(TreeNode.folder) + notes.map(TreeNode.note)
    }

    private func refresh(containing url: URL) {
        if let ws = workspace(containing: url) { refresh(workspaceID: ws.id) }
    }

    // MARK: Documents

    public func document(for url: URL) -> NoteDocument {
        let u = Self.norm(url)
        if let d = documents[u.path] { return d }
        let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        let ws = workspace(containing: u)?.id ?? UUID()
        let d = NoteDocument(url: u, text: text, workspaceID: ws, store: self)
        documents[u.path] = d
        return d
    }

    var openDocuments: [NoteDocument] { Array(documents.values) }

    /// In-memory text of an open note (may be ahead of the file).
    func openDocumentText(_ url: URL) -> String? { documents[url.path]?.text }

    /// File text for list snippets and search, re-read only when the modification date changes.
    @ObservationIgnored private var fileTextCache: [String: (modified: Date, text: String)] = [:]

    func cachedFileText(_ url: URL, modified: Date) -> String {
        if let c = fileTextCache[url.path], c.modified == modified { return c.text }
        let t = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        fileTextCache[url.path] = (modified, t)
        return t
    }

    func scheduleSaveAndRename(_ doc: NoteDocument) {
        saveTasks[doc.id]?.cancel()
        saveTasks[doc.id] = Task { @MainActor [weak self, weak doc, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled, let self, let doc else { return }
            self.save(doc)
        }
        renameTasks[doc.id]?.cancel()
        renameTasks[doc.id] = Task { @MainActor [weak self, weak doc, renameDelay] in
            try? await Task.sleep(for: renameDelay)
            guard !Task.isCancelled, let self, let doc else { return }
            self.flush(doc)
        }
    }

    /// Synchronous save plus any pending title rename.
    public func flush(_ doc: NoteDocument) {
        save(doc)
        if renameTasks.removeValue(forKey: doc.id) != nil { renameToTitle(doc) }
    }

    public func flushAll() { for d in documents.values { flush(d) } }

    /// Flushes; drops the document if no editor still observes it.
    public func closeDocument(_ doc: NoteDocument) {
        flush(doc)
        if !doc.hasObservers, documents[doc.url.path] === doc { documents[doc.url.path] = nil }
    }

    private func save(_ doc: NoteDocument) {
        saveTasks.removeValue(forKey: doc.id)?.cancel()
        guard doc.isDirty else { return }
        do {
            try fm.createDirectory(at: doc.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // An atomic write replaces the file, which would reset its creation date (Date Created sort).
            let created = try? doc.url.resourceValues(forKeys: [.creationDateKey]).creationDate
            try doc.text.write(to: doc.url, atomically: true, encoding: .utf8)
            if let created {
                var v = URLResourceValues(); v.creationDate = created
                var u = doc.url; try? u.setResourceValues(v)
            }
            doc.markSaved()
            refresh(containing: doc.url)
        } catch {
            // Keep isDirty so the text stays in memory and a later flush retries.
        }
    }

    /// Makes the title part of the file name follow the first line. A prefixed name keeps its
    /// prefix. An unprefixed one (older versions, added from outside) is left alone until its first
    /// line changes; then it adopts the prefixed format (file creation date, new ID).
    func renameToTitle(_ doc: NoteDocument) {
        renameTasks.removeValue(forKey: doc.id)?.cancel()
        let folder = doc.url.deletingLastPathComponent()
        let title = TitleSanitizer.baseName(forText: doc.text)
        let current = doc.url.deletingPathExtension().lastPathComponent
        let desired: String
        if let prefix = NoteFileName.parse(current).prefix {
            desired = NoteFileName.baseName(prefix: prefix, title: title)
            if current == desired { return }
        } else {
            // Still named after its first line ("Title", or "Title 2" from older dedup) or first
            // line unchanged since read from disk: keep the name.
            if current == title || title == doc.diskTitle { return }
            if current.hasPrefix(title + " "), Int(current.dropFirst(title.count + 1)) != nil { return }
            let created = (try? doc.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now()
            desired = NoteFileName.baseName(date: created, id: makeNoteID(), title: title)
        }
        guard fm.fileExists(atPath: doc.url.path) else { return }
        // Prefixes make names unique; the numbered fallback only guards a real collision.
        let target = uniqueURL(in: folder, base: desired, ext: "md", excluding: doc.url)
        guard target.path != doc.url.path else { return }
        do { try moveItem(doc.url, to: target) } catch { return }
        relocate(from: doc.url, to: target)
        refresh(containing: target)
    }

    // MARK: File operations

    public func createNote(inFolder folder: URL, text: String = "") throws -> URL {
        let f = Self.norm(folder)
        try fm.createDirectory(at: f, withIntermediateDirectories: true)
        let u = uniqueURL(in: f, base: newNoteBaseName(title: TitleSanitizer.baseName(forText: text)),
                          ext: "md", excluding: nil)
        try text.write(to: u, atomically: true, encoding: .utf8)
        refresh(containing: u)
        return u
    }

    /// `yyyyMMdd-HHmmss-<id> <title>` for a note made now.
    private func newNoteBaseName(title: String) -> String {
        NoteFileName.baseName(date: now(), id: makeNoteID(), title: title)
    }

    /// Popover New Note: an empty note at the top level of the workspace, as the shared document.
    /// Its file name follows the first line once typed (debounced, or on flush).
    public func newNoteDocument(inWorkspace id: UUID) throws -> NoteDocument {
        guard let ws = workspaces.first(where: { $0.id == id }) else { throw StoreError.notFound(URL(fileURLWithPath: "/")) }
        let doc = document(for: try createNote(inFolder: ws.url))
        freshNotes.insert(doc.url.path)
        return doc
    }

    /// Removes a note made by `newNoteDocument` if nothing was ever written to it (backing out of
    /// New Note). Returns true when the note was removed. Any other note is left alone.
    @discardableResult
    public func discardIfUntouched(_ doc: NoteDocument) -> Bool {
        guard freshNotes.remove(doc.url.path) != nil else { return false }
        guard doc.text.isEmpty, !doc.isDirty,
              let attrs = try? fm.attributesOfItem(atPath: doc.url.path), (attrs[.size] as? Int) == 0 else { return false }
        try? fm.removeItem(at: doc.url)
        if documents[doc.url.path] === doc { documents[doc.url.path] = nil }
        refresh(containing: doc.url)
        return true
    }

    public func createFolder(inFolder folder: URL, name: String) throws -> URL {
        let f = Self.norm(folder)
        let u = uniqueURL(in: f, base: TitleSanitizer.baseName(forTitle: name), ext: nil, excluding: nil)
        try fm.createDirectory(at: u, withIntermediateDirectories: true)
        refresh(containing: u)
        return u
    }

    public func renameFolder(_ url: URL, to name: String) throws -> URL {
        let u = Self.norm(url)
        flushDocuments(under: u)
        let target = uniqueURL(in: u.deletingLastPathComponent(), base: TitleSanitizer.baseName(forTitle: name),
                               ext: nil, excluding: u)
        guard target.path != u.path else { return u }
        try moveItem(u, to: target)
        relocate(from: u, to: target)
        refresh(containing: target)
        return target
    }

    public func move(_ url: URL, toFolder folder: URL) throws -> URL {
        let u = Self.norm(url), f = Self.norm(folder)
        if f.path == u.deletingLastPathComponent().path { return u }
        guard f.path != u.path, !f.path.hasPrefix(u.path + "/") else { return u }   // into itself
        flushDocuments(under: u)
        let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let base = isDir ? u.lastPathComponent : u.deletingPathExtension().lastPathComponent
        let target = uniqueURL(in: f, base: base, ext: isDir ? nil : u.pathExtension, excluding: nil)
        try fm.createDirectory(at: f, withIntermediateDirectories: true)
        try moveItem(u, to: target)
        relocate(from: u, to: target)
        refresh(containing: u); refresh(containing: target)
        return target
    }

    // MARK: Trash

    public func trash(_ url: URL) throws {
        let u = Self.norm(url)
        guard let ws = workspace(containing: u), u.path != ws.url.path else { throw StoreError.notInWorkspace(u) }
        guard fm.fileExists(atPath: u.path) else { throw StoreError.notFound(u) }
        flushDocuments(under: u)
        let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let item = TrashItem(id: UUID(), name: u.lastPathComponent, originalRelativePath: relativePath(u, in: ws),
                             trashedAt: Date(), isFolder: isDir)
        let bucket = ws.url.appendingPathComponent(".trash/\(item.id.uuidString)")
        try fm.createDirectory(at: bucket, withIntermediateDirectories: true)
        let dest = bucket.appendingPathComponent(item.name)
        try fm.moveItem(at: u, to: dest)
        var m = TrashManifest.load(ws.url); m.items.append(item); try m.save(ws.url)
        relocate(from: u, to: dest)   // metadata rides along under the trash path
        refresh(workspaceID: ws.id)
    }

    public func trashItems(workspaceID: UUID) -> [TrashItem] {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return [] }
        return TrashManifest.load(ws.url).items.sorted { $0.trashedAt > $1.trashedAt }
    }

    @discardableResult
    public func restore(_ item: TrashItem, workspaceID: UUID) throws -> URL {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { throw StoreError.notFound(URL(fileURLWithPath: "/")) }
        let src = ws.url.appendingPathComponent(".trash/\(item.id.uuidString)/\(item.name)")
        guard fm.fileExists(atPath: src.path) else { throw StoreError.notFound(src) }
        let orig = ws.url.appendingPathComponent(item.originalRelativePath)
        let parent = orig.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let base = item.isFolder ? orig.lastPathComponent : orig.deletingPathExtension().lastPathComponent
        let dest = uniqueURL(in: parent, base: base, ext: item.isFolder ? nil : orig.pathExtension, excluding: nil)
        try fm.moveItem(at: src, to: dest)
        try? fm.removeItem(at: src.deletingLastPathComponent())   // empty bucket folder only
        var m = TrashManifest.load(ws.url); m.items.removeAll { $0.id == item.id }; try m.save(ws.url)
        relocate(from: src, to: dest)
        refresh(workspaceID: ws.id)
        return dest
    }

    /// The only place that deletes permanently.
    public func emptyTrash(workspaceID: UUID) throws {
        guard let ws = workspaces.first(where: { $0.id == workspaceID }) else { return }
        let trashDir = ws.url.appendingPathComponent(".trash")
        for d in documents.values where d.url.path.hasPrefix(trashDir.path + "/") { documents[d.url.path] = nil }
        if fm.fileExists(atPath: trashDir.path) { try fm.removeItem(at: trashDir) }
        var s = state(ws); _ = s.move(from: ".trash", to: ".trash"); states[ws.id] = s; s.save(ws.url)
    }

    // MARK: Search

    public func search(_ query: String, in workspaceID: UUID) -> [SearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let ws = workspace(id: workspaceID) else { return [] }
        var out: [SearchResult] = []
        func walk(_ nodes: [TreeNode]) {
            for n in nodes {
                switch n {
                case .folder(let f): walk(f.children)
                case .note(let note):
                    let text = documents[note.url.path]?.text ?? cachedFileText(note.url, modified: note.modified)
                    let title = TitleSanitizer.displayTitle(forText: text)
                    let inTitle = title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive])
                    guard inTitle || r != nil else { continue }
                    out.append(SearchResult(url: note.url, title: title, snippet: Self.snippet(text, r)))
                }
            }
        }
        walk(listing(ws.url))
        return out
    }

    private static func snippet(_ text: String, _ r: Range<String.Index>?) -> String {
        guard let r else { return String(TitleSanitizer.firstLine(of: text).prefix(120)) }
        let lineStart = text[..<r.lowerBound].lastIndex(where: \.isNewline).map(text.index(after:)) ?? text.startIndex
        let lineEnd = text[r.upperBound...].firstIndex(where: \.isNewline) ?? text.endIndex
        let start = text.index(r.lowerBound, offsetBy: -40, limitedBy: lineStart) ?? lineStart
        let line = text[start..<lineEnd].trimmingCharacters(in: .whitespaces)
        return (start > lineStart ? "…" : "") + String(line.prefix(120))
    }

    // MARK: Collapse metadata

    public func collapsedLines(for url: URL) -> [CollapsedLine] {
        guard let ws = workspace(containing: url) else { return [] }
        return state(ws).notes[relativePath(url, in: ws)]?.collapsed ?? []
    }

    public func setCollapsedLines(_ lines: [CollapsedLine], for url: URL) {
        guard let ws = workspace(containing: url) else { return }
        var s = state(ws)
        s.update(relativePath(url, in: ws)) { $0.collapsed = lines }
        states[ws.id] = s
        s.save(ws.url)
    }

    // MARK: Pins

    public func isPinned(_ url: URL) -> Bool {
        _ = pinChanges
        guard let ws = workspace(containing: url) else { return false }
        return state(ws).notes[relativePath(url, in: ws)]?.pinned == true
    }

    /// Pinned notes sit at the top of the note list. Kept in `.jot/state.json` with the collapse
    /// state, so a pin follows the note through renames, moves and the trash.
    public func setPinned(_ pinned: Bool, for url: URL) {
        guard let ws = workspace(containing: url) else { return }
        var s = state(ws)
        s.update(relativePath(url, in: ws)) { $0.pinned = pinned ? true : nil }
        states[ws.id] = s
        s.save(ws.url)
        pinChanges += 1
    }

    private func state(_ ws: Workspace) -> WorkspaceState {
        if let s = states[ws.id] { return s }
        let s = WorkspaceState.load(ws.url); states[ws.id] = s; return s
    }

    // MARK: External changes

    public func checkForExternalChanges(workspaceID: UUID) {
        refresh(workspaceID: workspaceID)
        for d in documents.values where d.workspaceID == workspaceID { reconcile(d) }
    }

    func checkAllForExternalChanges() { for w in workspaces { checkForExternalChanges(workspaceID: w.id) } }

    private func reconcile(_ doc: NoteDocument) {
        // A missing file (deleted/renamed outside) keeps the in-memory text; nothing is lost.
        guard let disk = try? String(contentsOf: doc.url, encoding: .utf8) else { return }
        guard disk != doc.syncedText else { return }   // our own write, or unchanged
        if !doc.isDirty || disk == doc.text { doc.applyDiskText(disk); return }
        // Both changed: keep in-app version in the note, disk version as a conflict copy (a new
        // note, so it gets its own prefix).
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HHmmss"
        let titlePart = NoteFileName.parse(doc.url.deletingPathExtension().lastPathComponent).title
        let base = newNoteBaseName(title: titlePart + " (conflict \(f.string(from: now())))")
        let copy = uniqueURL(in: doc.url.deletingLastPathComponent(), base: base, ext: "md", excluding: nil)
        do { try disk.write(to: copy, atomically: true, encoding: .utf8) } catch { return }
        doc.syncedText = disk
        save(doc)
        refresh(containing: copy)
    }

    // MARK: Helpers

    private func flushDocuments(under u: URL) {
        for d in documents.values where d.url.path == u.path || d.url.path.hasPrefix(u.path + "/") { flush(d) }
    }

    /// Moves open documents and collapse metadata from `old` (file or folder) to `new`.
    private func relocate(from old: URL, to new: URL) {
        for d in Array(documents.values) where d.url.path == old.path || d.url.path.hasPrefix(old.path + "/") {
            documents[d.url.path] = nil
            d.url = URL(fileURLWithPath: new.path + d.url.path.dropFirst(old.path.count))
            documents[d.url.path] = d
        }
        guard let fromWS = workspace(containing: old), let toWS = workspace(containing: new) else { return }
        var s = state(fromWS)
        let moved = s.move(from: relativePath(old, in: fromWS), to: relativePath(new, in: toWS))
        if fromWS.id == toWS.id {
            s.notes.merge(moved) { $1 }; states[fromWS.id] = s; s.save(fromWS.url)
        } else {
            states[fromWS.id] = s; s.save(fromWS.url)
            var t = state(toWS); t.notes.merge(moved) { $1 }; states[toWS.id] = t; t.save(toWS.url)
        }
    }

    /// Moves an item; case-only renames go through a temp name so case-insensitive volumes comply.
    private func moveItem(_ from: URL, to: URL) throws {
        if from.path.lowercased() == to.path.lowercased() && from.path != to.path {
            let tmp = from.deletingLastPathComponent().appendingPathComponent(".jot-rename-\(UUID().uuidString)")
            try fm.moveItem(at: from, to: tmp)
            do { try fm.moveItem(at: tmp, to: to) } catch { try? fm.moveItem(at: tmp, to: from); throw error }
        } else {
            try fm.moveItem(at: from, to: to)
        }
    }

    /// `base.ext`, then `base 2.ext`, `base 3.ext`… skipping names taken by anything other than `excluding`.
    private func uniqueURL(in folder: URL, base: String, ext: String?, excluding: URL?) -> URL {
        func make(_ b: String) -> URL {
            let n = ext.map { "\(b).\($0)" } ?? b
            return folder.appendingPathComponent(n, isDirectory: ext == nil)
        }
        var i = 1
        while true {
            let c = make(i == 1 ? base : "\(base) \(i)")
            let taken: Bool
            if let excluding { taken = otherFileExists(c, notSameAs: excluding) }
            else { taken = fm.fileExists(atPath: c.path) }
            if !taken { return URL(fileURLWithPath: c.path) }
            i += 1
        }
    }

    private func otherFileExists(_ c: URL, notSameAs me: URL) -> Bool {
        guard fm.fileExists(atPath: c.path) else { return false }
        if c.path == me.path { return false }
        let a = try? c.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let b = try? me.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        if let a, let b, a.isEqual(b) { return false }   // same file, different case
        return true
    }

    static func norm(_ url: URL) -> URL {
        let s = url.standardizedFileURL
        if FileManager.default.fileExists(atPath: s.path) { return URL(fileURLWithPath: s.resolvingSymlinksInPath().path) }
        let parent = s.deletingLastPathComponent()
        if parent.path == s.path { return s }
        return URL(fileURLWithPath: norm(parent).appendingPathComponent(s.lastPathComponent).path)
    }
}
