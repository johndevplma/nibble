import AppKit
import JotCore
import SwiftUI

/// What the sidebar can select. Folders are keyed by path (URL equality is fussy about trailing slashes).
enum SidebarItem: Hashable {
    case allNotes
    case folder(String)
    case trash
}

/// True when `path` is `root` or inside it.
func isPath(_ path: String, inside root: String) -> Bool {
    path == root || path.hasPrefix(root + "/")
}

/// Main-window file actions. Menu commands, toolbar, sidebar and note list all go through here.
@MainActor @Observable
final class MainActions {
    var error: String?
    /// Bumped after trash mutations; the trash manifest isn't observable.
    var trashVersion = 0
    /// Path of the folder (sidebar) or note (list) being renamed in place.
    var renamingPath: String?
    /// Workspace waiting for the "Remove from Jot" confirmation.
    var workspaceToRemove: Workspace?
    /// "Empty Trash…" asked; waiting for the confirmation.
    var confirmEmptyTrash = false
    /// Folders the user collapsed in the sidebar (by path); everything else is expanded.
    var collapsedFolders: Set<String> = []

    private func run(_ body: () throws -> Void) {
        do { try body() } catch { self.error = error.localizedDescription }
    }

    // MARK: Scope

    /// The folder new items go into: the selected folder, else the workspace's top level.
    func targetFolder(_ model: AppModel) -> URL? {
        guard let ws = model.store.currentWorkspace else { return nil }
        if !model.showingTrash, case .folder(let u) = model.listScope, isPath(u.path, inside: ws.url.path) { return u }
        return ws.url
    }

    func isSelected(_ model: AppModel, _ item: SidebarItem) -> Bool {
        switch item {
        case .trash: return model.showingTrash
        case .allNotes: return !model.showingTrash && model.listScope == .allNotes
        case .folder(let p):
            if model.showingTrash { return false }
            if case .folder(let u) = model.listScope { return u.path == p }
            return false
        }
    }

    func select(_ model: AppModel, _ item: SidebarItem) {
        switch item {
        case .trash: model.showingTrash = true
        case .allNotes: model.showingTrash = false; model.listScope = .allNotes
        case .folder(let p): model.showingTrash = false; model.listScope = .folder(URL(fileURLWithPath: p))
        }
    }

    /// After a folder moved or was renamed: keep the sidebar selection on it.
    private func relocateScope(_ model: AppModel, from old: URL, to new: URL) {
        if case .folder(let u) = model.listScope, isPath(u.path, inside: old.path) {
            model.listScope = .folder(URL(fileURLWithPath: new.path + u.path.dropFirst(old.path.count)))
        }
        collapsedFolders = Set(collapsedFolders.map { isPath($0, inside: old.path) ? new.path + $0.dropFirst(old.path.count) : $0 })
    }

    // MARK: Create

    func newNote(_ model: AppModel, in folder: URL? = nil) {
        guard let f = folder ?? targetFolder(model) else { return }
        model.searchText = ""
        model.showingTrash = false
        run { model.open(try model.store.createNote(inFolder: f)) }
    }

    /// Creates "New Folder" in the target folder, selects it and starts renaming it in place.
    func newFolder(_ model: AppModel, in parent: URL? = nil) {
        guard let p = parent ?? targetFolder(model) else { return }
        model.focusMode = false
        run {
            let u = try model.store.createFolder(inFolder: p, name: "New Folder")
            collapsedFolders.remove(p.path)
            model.showingTrash = false
            model.listScope = .folder(u)
            renamingPath = u.path
        }
    }

    // MARK: Rename (in place)

    func commitFolderRename(_ model: AppModel, _ url: URL, to name: String) {
        renamingPath = nil
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != url.lastPathComponent else { return }
        run {
            let new = try model.store.renameFolder(url, to: n)
            relocateScope(model, from: url, to: new)
        }
    }

    /// Renaming a note rewrites its first line; the file name follows (flush renames now).
    func commitNoteRename(_ model: AppModel, _ url: URL, to name: String) {
        renamingPath = nil
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let doc = model.store.document(for: url)
        let text = NoteTitleEdit.replacingTitle(in: doc.text, with: n)
        if text != doc.text {
            doc.setText(text, from: nil)
        }
        if model.selectedDocument === doc { model.store.flush(doc) } else { model.store.closeDocument(doc) }
    }

    func cancelRename() { renamingPath = nil }

    // MARK: Move / trash

    func move(_ model: AppModel, _ url: URL, to folder: URL) {
        run {
            let new = try model.store.move(url, toFolder: folder)
            relocateScope(model, from: url, to: new)
        }
    }

    func trash(_ model: AppModel, _ url: URL) {
        run {
            try model.store.trash(url)
            if let d = model.selectedDocument, d.url.path.contains("/.trash/") || isPath(d.url.path, inside: url.path) {
                model.selectedDocument = nil
            }
            if case .folder(let u) = model.listScope, isPath(u.path, inside: url.path) { model.listScope = .allNotes }
            trashVersion += 1
        }
    }

    func restore(_ model: AppModel, _ item: TrashItem) {
        guard let ws = model.store.currentWorkspace else { return }
        run { try model.store.restore(item, workspaceID: ws.id); trashVersion += 1 }
    }

    func emptyTrash(_ model: AppModel) {
        guard let ws = model.store.currentWorkspace else { return }
        run { try model.store.emptyTrash(workspaceID: ws.id); trashVersion += 1 }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Workspaces

    func addWorkspace(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose a folder for your notes. Jot saves each note there as a Markdown file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ws = model.store.addWorkspace(url: url)
        model.store.currentWorkspaceID = ws.id
    }

    func removeWorkspace(_ model: AppModel, _ ws: Workspace) {
        if let d = model.selectedDocument, isPath(d.url.path, inside: ws.url.path) {
            model.store.flush(d)
            model.selectedDocument = nil
        }
        model.store.removeWorkspace(id: ws.id)
    }

    /// Workspace switch: don't keep editing a note from another workspace; reset the list scope.
    func workspaceChanged(_ model: AppModel) {
        let id = model.store.currentWorkspaceID
        if let d = model.selectedDocument, d.workspaceID != id {
            model.store.flush(d)
            model.selectedDocument = nil
        }
        model.showingTrash = false
        model.listScope = .allNotes
        model.searchText = ""
        renamingPath = nil
        collapsedFolders = []
    }

    /// The tree changed (watcher, our own actions): drop a scope whose folder is gone.
    func treesChanged(_ model: AppModel) {
        guard case .folder(let u) = model.listScope, let ws = model.store.currentWorkspace else { return }
        if u.path == ws.url.path { return }
        if !Self.folderExists(u.path, in: model.store.trees[ws.id] ?? []) { model.listScope = .allNotes }
    }

    static func folderExists(_ path: String, in nodes: [TreeNode]) -> Bool {
        for case .folder(let f) in nodes {
            if f.url.path == path { return true }
            if path.hasPrefix(f.url.path + "/"), folderExists(path, in: f.children) { return true }
        }
        return false
    }

    // MARK: Focus mode

    func toggleFocusMode(_ model: AppModel) {
        guard model.focusMode || !model.store.workspaces.isEmpty else { return }
        model.focusMode.toggle()
    }
}
