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
    /// Wait before trying a failed save again (shorter in tests).
    @ObservationIgnored var retryDelay: Duration = .seconds(5)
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
        static let workspaces = "nibble.workspaces"
        static let current = "nibble.currentWorkspaceID"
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
        documents = documents.filter { $0.value.workspaceID != id || $0.value.isDirty }   // a failed save keeps retrying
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

    private func listing(_ root: URL) -> [TreeNode] {
        var found: [(url: URL, modified: Date)] = []
        let folder = scan(root, &found)
        loadFiles(found, under: root)
        return tree(folder)
    }

    /// A folder as found on disk, before note titles are known.
    private struct Scan {
        var url: URL
        var folders: [Scan] = []
        var notes: [(url: URL, modified: Date, created: Date)] = []
    }

    /// Real folders and regular `.md` files only. Symbolic links are left out: they can lead
    /// outside the workspace, where saving and renaming a note must not reach. So are pipes and
    /// devices, which could block the app when read.
    private func scan(_ folder: URL, _ found: inout [(url: URL, modified: Date)]) -> Scan {
        var out = Scan(url: folder)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .creationDateKey]
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                      options: [.skipsHiddenFiles]) else { return out }
        for raw in items where !raw.lastPathComponent.hasPrefix(".") {
            // Keep paths in the workspace's own spelling (FileManager may return /private/var vs /var).
            let v = try? raw.resourceValues(forKeys: keys)
            if v?.isDirectory == true {
                out.folders.append(scan(folder.appendingPathComponent(raw.lastPathComponent, isDirectory: true), &found))
            } else if v?.isRegularFile == true, raw.pathExtension.lowercased() == "md" {
                let u = folder.appendingPathComponent(raw.lastPathComponent, isDirectory: false)
                let modified = v?.contentModificationDate ?? .distantPast
                out.notes.append((u, modified, v?.creationDate ?? modified))
                found.append((u, modified))
            }
        }
        return out
    }

    private func tree(_ s: Scan) -> [TreeNode] {
        // The title is the first line on disk, never the file name (cached by mtime).
        let folders = s.folders.map { FolderItem(url: $0.url, name: $0.url.lastPathComponent, children: tree($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let notes = s.notes.map { NoteItem(url: $0.url, title: cachedFile($0.url, modified: $0.modified).preview.title,
                                           modified: $0.modified, created: $0.created) }
        return folders.map(TreeNode.folder) + Self.sortedNotes(notes).map(TreeNode.note)
    }

    private static func sortedNotes(_ notes: [NoteItem]) -> [NoteItem] {
        notes.sorted { $0.modified != $1.modified ? $0.modified > $1.modified
                       : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Our own save changed one note: update just its row instead of walking the workspace.
    private func refreshAfterSaving(_ url: URL) {
        guard let ws = workspace(containing: url), var nodes = trees[ws.id],
              let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey]),
              let modified = v.contentModificationDate, update(url, modified: modified, in: &nodes) else {
            refresh(containing: url)
            return
        }
        trees[ws.id] = nodes
    }

    private func update(_ url: URL, modified: Date, in nodes: inout [TreeNode]) -> Bool {
        let path = url.path
        for i in nodes.indices {
            switch nodes[i] {
            case .folder(var f):
                guard path.hasPrefix(f.url.path + "/") else { continue }
                guard update(url, modified: modified, in: &f.children) else { return false }
                nodes[i] = .folder(f)
                return true
            case .note(var n):
                guard n.url.path == path else { continue }
                n.modified = modified
                n.title = cachedFile(url, modified: modified).preview.title
                nodes[i] = .note(n)
                let folders = nodes.filter { if case .folder = $0 { return true }; return false }
                let notes = nodes.compactMap { if case .note(let n) = $0 { return n }; return nil }
                nodes = folders + Self.sortedNotes(notes).map(TreeNode.note)
                return true
            }
        }
        return false
    }

    private func refresh(containing url: URL) {
        if let ws = workspace(containing: url) { refresh(workspaceID: ws.id) }
    }

    // MARK: Documents

    public func document(for url: URL) -> NoteDocument {
        let u = Self.norm(url)
        if let d = documents[u.path] { return d }
        let home = workspace(containing: u), ws = home?.id ?? UUID()
        let d: NoteDocument
        switch NoteFile.read(u) {
        case .text(let t) where home == nil:
            // A link in a workspace can point at any file; typing must not change that file.
            d = NoteDocument(url: u, text: t, workspaceID: ws, store: self, readOnlyReason: Self.outsideReason)
        case .missing: d = NoteDocument(url: u, text: "", workspaceID: ws, store: self)
        case .text(let t): d = NoteDocument(url: u, text: t, workspaceID: ws, store: self)
        case .notText(let data):
            d = NoteDocument(url: u, text: String(decoding: data, as: UTF8.self), workspaceID: ws, store: self,
                             readOnlyReason: Self.notTextReason)
        case .unreadable(let why):
            d = NoteDocument(url: u, text: "", workspaceID: ws, store: self, readOnlyReason: Self.unreadableReason(why))
        }
        documents[u.path] = d
        return d
    }

    static let outsideReason = "This file is outside your workspaces, so it can’t be edited here."
    static let notTextReason = "This file isn’t UTF-8 text, so it can’t be edited here. Convert it to UTF-8 to edit it in Nibble."
    static func unreadableReason(_ why: String) -> String { "This note can’t be opened, so it can’t be edited. \(why)" }

    var openDocuments: [NoteDocument] { Array(documents.values) }

    /// Notes whose text isn't on disk because saving failed. Quitting now would lose it.
    public var unsavedDocuments: [NoteDocument] { documents.values.filter(\.isDirty) }

    /// The open note at `path`, if any (its text may be ahead of the file).
    func openDocument(atPath path: String) -> NoteDocument? { documents[path] }

    /// What lists and search need from each file, re-read only when its modification date changes.
    @ObservationIgnored private var fileCache: [String: CachedFile] = [:]

    func cachedFile(_ url: URL, modified: Date) -> CachedFile {
        if let c = fileCache[url.path], c.modified == modified { return c }
        let c = CachedFile(url: url, modified: modified)
        fileCache[url.path] = c
        return c
    }

    /// Reads the new and changed files among `files` (in parallel) and forgets files under `root`
    /// that are gone.
    private func loadFiles(_ files: [(url: URL, modified: Date)], under root: URL) {
        let stale = files.filter { fileCache[$0.url.path]?.modified != $0.modified }
        for c in concurrentMap(stale, { CachedFile(url: $0.url, modified: $0.modified) }) { fileCache[c.path] = c }
        let prefix = root.path + "/"
        let paths = Set(files.map(\.url.path))
        // Another workspace may be inside this one, or around it; both list the same files.
        fileCache = fileCache.filter { !$0.key.hasPrefix(prefix) || paths.contains($0.key) }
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
        guard !doc.isDirty else { return }   // not saved: rename once it is
        if renameTasks.removeValue(forKey: doc.id) != nil { renameToTitle(doc) }
    }

    public func flushAll() { for d in documents.values { flush(d) } }

    /// Flushes; drops the document if no editor still observes it (and its text is on disk).
    public func closeDocument(_ doc: NoteDocument) {
        flush(doc)
        if !doc.isDirty, !doc.hasObservers, documents[doc.url.path] === doc { documents[doc.url.path] = nil }
    }

    private func save(_ doc: NoteDocument) {
        saveTasks.removeValue(forKey: doc.id)?.cancel()
        guard doc.isDirty, doc.isEditable else { return }
        do {
            // Something else may have written the file since we last read it (another app, a sync
            // service) without the watcher having told us yet: keep that version as a copy.
            if let ws = workspaces.first(where: { doc.url.path.hasPrefix($0.url.path + "/") }),
               !Self.norm(doc.url).path.hasPrefix(ws.url.path + "/") {
                throw SaveProblem(errorDescription: "The file was replaced by a link to somewhere outside the workspace.")
            }
            switch NoteFile.read(doc.url) {
            case .missing: break
            case .text(let disk):
                if disk != doc.syncedText, disk != doc.text { try keepConflictCopy(Data(disk.utf8), of: doc) }
            case .notText(let data): try keepConflictCopy(data, of: doc)
            case .unreadable(let why): throw SaveProblem(errorDescription: why)
            }
            try fm.createDirectory(at: doc.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try NoteFile.write(doc.text, to: doc.url)
            doc.markSaved()
            refreshAfterSaving(doc.url)
        } catch {
            // Still dirty: the text stays in memory, the editor says so, and saving is retried.
            doc.saveError = error.localizedDescription
            saveTasks[doc.id] = Task { @MainActor [weak self, retryDelay] in
                try? await Task.sleep(for: retryDelay)
                guard !Task.isCancelled, let self else { return }
                self.flush(doc)
            }
        }
    }

    private struct SaveProblem: LocalizedError { var errorDescription: String? }

    /// Saves the version on disk next to the note as a new note (so it gets its own prefix).
    private func keepConflictCopy(_ data: Data, of doc: NoteDocument) throws {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HHmmss"
        let titlePart = NoteFileName.parse(doc.url.deletingPathExtension().lastPathComponent).title
        let base = newNoteBaseName(title: titlePart + " (conflict \(f.string(from: now())))")
        let copy = uniqueURL(in: doc.url.deletingLastPathComponent(), base: base, ext: "md", excluding: nil)
        try data.write(to: copy, options: .atomic)
        refresh(containing: copy)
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
        // The manifest first: an item in the trash that isn't listed couldn't be restored.
        let before = TrashManifest.load(ws.url)
        var m = before; m.items.append(item); try m.save(ws.url)
        let bucket = ws.url.appendingPathComponent(".trash/\(item.id.uuidString)")
        let dest = bucket.appendingPathComponent(item.name)
        do {
            try fm.createDirectory(at: bucket, withIntermediateDirectories: true)
            try fm.moveItem(at: u, to: dest)
        } catch {
            try? before.save(ws.url)
            throw error
        }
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
        // The manifest is a file in the workspace, which may be shared or downloaded: its paths
        // must stay inside, both as written and after following links.
        let bucket = ws.url.appendingPathComponent(".trash/\(item.id.uuidString)")
        let src = bucket.appendingPathComponent(item.name)
        let steps = item.originalRelativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let orig = ws.url.appendingPathComponent(item.originalRelativePath)
        let parent = orig.deletingLastPathComponent()
        let realParent = Self.norm(parent).path
        guard WorkspaceFolder.isPlainName(item.name), steps.allSatisfy(WorkspaceFolder.isPlainName),
              Self.norm(bucket).path == bucket.path,
              realParent == ws.url.path || realParent.hasPrefix(ws.url.path + "/") else { throw StoreError.unsafePath(orig) }
        guard fm.fileExists(atPath: src.path) else { throw StoreError.notFound(src) }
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
                    let text = documents[note.url.path]?.text ?? NoteFile.displayText(note.url)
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

    /// Workspace-relative paths of the pinned notes.
    func pinnedPaths(in ws: Workspace) -> Set<String> {
        _ = pinChanges
        return Set(state(ws).notes.filter { $0.value.pinned == true }.keys)
    }

    /// Pinned notes sit at the top of the note list. Kept in `.nibble/state.json` with the collapse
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
        let disk: String
        switch NoteFile.read(doc.url) {
        case .text(let t): disk = t
        case .missing, .unreadable: return
        case .notText(let data):
            // With unsaved typing, `save` keeps the disk version as a copy first.
            if doc.isDirty { save(doc) } else {
                let shown = String(decoding: data, as: UTF8.self)
                if doc.isEditable || shown != doc.text { doc.becomeReadOnly(showing: shown, reason: Self.notTextReason) }
            }
            return
        }
        guard disk != doc.syncedText || !doc.isEditable else { return }   // our own write, or unchanged
        if !doc.isDirty || disk == doc.text { doc.applyDiskText(disk); return }
        // Both changed: `save` keeps the in-app version in the note and the disk version as a
        // conflict copy.
        save(doc)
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
            let tmp = from.deletingLastPathComponent().appendingPathComponent(".nibble-rename-\(UUID().uuidString)")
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
