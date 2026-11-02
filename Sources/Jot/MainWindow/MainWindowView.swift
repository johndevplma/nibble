import AppKit
import JotCore
import SwiftUI

/// Main window: sidebar (workspaces, tree, search, Trash) + detail (editor or trash list).
struct MainWindowView: View {
    @Bindable var model: AppModel
    @ViewState private var actions = MainActions()

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model, actions: actions)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 420)
        } detail: {
            DetailView(model: model, actions: actions)
        }
        .toolbar {
            ToolbarItemGroup {
                Button { actions.newNote(model, in: nil) } label: { Label("New Note", systemImage: "square.and.pencil") }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(model.store.currentWorkspace == nil)
                Button { actions.beginNewFolder(model, in: nil) } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(model.store.currentWorkspace == nil)
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { actions.error != nil }, set: { if !$0 { actions.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(actions.error ?? "") }
        .onChange(of: model.store.currentWorkspaceID) { _, id in
            // ⌘1–⌘9 / switcher: don't keep editing a note from another workspace.
            if let d = model.selectedDocument, d.workspaceID != id {
                model.store.flush(d)
                model.selectedDocument = nil
            }
            model.showingTrash = false
        }
        .onChange(of: actions.prompt?.title) { _, title in
            // AppKit sheet: SwiftUI alert text fields didn't take focus or keep the prefilled name.
            guard title != nil, let p = actions.prompt else { return }
            NamePromptSheet.run(title: p.title, confirm: p.confirm, initial: actions.promptText) { name in
                if let name { actions.promptText = name; actions.commitPrompt(model) } else { actions.prompt = nil }
            }
        }
    }
}

// MARK: - Name prompt

@MainActor
enum NamePromptSheet {
    static func run(title: String, confirm: String, initial: String, completion: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let handler: (NSApplication.ModalResponse) -> Void = { r in
            completion(r == .alertFirstButtonReturn ? field.stringValue : nil)
        }
        if let w = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: w, completionHandler: handler)
            DispatchQueue.main.async { alert.window.makeFirstResponder(field); field.selectText(nil) }
        } else {
            handler(alert.runModal())
        }
    }
}

// MARK: - Actions

struct NamePrompt {
    enum Kind { case newFolder(URL), renameFolder(URL), renameNote(URL) }
    var kind: Kind
    var title: String
    var confirm: String
}

@MainActor @Observable
final class MainActions {
    var error: String?
    var prompt: NamePrompt?
    var promptText = ""
    /// Bumped after trash mutations; the trash manifest isn't observable.
    var trashVersion = 0
    /// Folder the user last selected/clicked; new items go here.
    var targetFolder: URL?

    private func run(_ body: () throws -> Void) {
        do { try body() } catch { self.error = error.localizedDescription }
    }

    func folderForNew(_ model: AppModel, _ folder: URL?) -> URL? {
        guard let ws = model.store.currentWorkspace else { return nil }
        if let f = folder ?? targetFolder, f.path.hasPrefix(ws.url.path) { return f }
        return ws.url
    }

    func newNote(_ model: AppModel, in folder: URL?) {
        guard let f = folderForNew(model, folder) else { return }
        run { model.open(try model.store.createNote(inFolder: f)) }
    }

    func beginNewFolder(_ model: AppModel, in folder: URL?) {
        guard let f = folderForNew(model, folder) else { return }
        promptText = "New Folder"
        prompt = .init(kind: .newFolder(f), title: "New Folder", confirm: "Create")
    }

    func beginRename(_ node: TreeNode) {
        switch node {
        case .folder(let f):
            promptText = f.name
            prompt = .init(kind: .renameFolder(f.url), title: "Rename Folder", confirm: "Rename")
        case .note(let n):
            promptText = n.title
            prompt = .init(kind: .renameNote(n.url), title: "Rename Note", confirm: "Rename")
        }
    }

    func commitPrompt(_ model: AppModel) {
        guard let p = prompt else { return }
        prompt = nil
        let name = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        run {
            switch p.kind {
            case .newFolder(let parent): _ = try model.store.createFolder(inFolder: parent, name: name)
            case .renameFolder(let url): _ = try model.store.renameFolder(url, to: name)
            case .renameNote(let url):
                // The file name follows the first line: replace it.
                let doc = model.store.document(for: url)
                var lines = doc.text.components(separatedBy: "\n")
                if lines.isEmpty { lines = [name] } else { lines[0] = name }
                doc.setText(lines.joined(separator: "\n"), from: nil)
                model.store.flush(doc)
            }
        }
    }

    func move(_ model: AppModel, _ url: URL, to folder: URL) {
        run { _ = try model.store.move(url, toFolder: folder) }
    }

    func trash(_ model: AppModel, _ url: URL) {
        run {
            try model.store.trash(url)
            if let d = model.selectedDocument, d.url.path.contains("/.trash/") || d.url.path == url.path
                || d.url.path.hasPrefix(url.path + "/") {
                model.selectedDocument = nil
            }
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

    func addWorkspace(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Add Workspace"
        panel.message = "Choose a folder to use as a Jot workspace."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ws = model.store.addWorkspace(url: url)
        model.store.currentWorkspaceID = ws.id
    }

    func removeWorkspace(_ model: AppModel, _ ws: Workspace) {
        if let d = model.selectedDocument, d.url.path.hasPrefix(ws.url.path + "/") { model.selectedDocument = nil }
        model.store.removeWorkspace(id: ws.id)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Bindable var model: AppModel
    let actions: MainActions

    private var store: NoteStore { model.store }

    var body: some View {
        if store.workspaces.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Text("No workspace yet").font(.headline)
                Text("A workspace is a folder of Markdown notes on your disk.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Add Workspace…") { actions.addWorkspace(model) }.controlSize(.large)
                Spacer()
            }
            .padding()
        } else {
            VStack(spacing: 0) {
                WorkspaceSwitcher(model: model, actions: actions).padding(8)
                List {
                    if !model.searchText.isEmpty {
                        searchResults
                    } else if let ws = store.currentWorkspace {
                        Section {
                            let nodes = store.trees[ws.id] ?? []
                            if nodes.isEmpty {
                                Text("Empty workspace").foregroundStyle(.secondary)
                            }
                            ForEach(nodes) { TreeRow(node: $0, model: model, actions: actions) }
                        } header: {
                            Text(ws.name)
                                .contextMenu { FolderMenu(folder: ws.url, model: model, actions: actions) }
                        }
                        Section {
                            Button { model.showingTrash = true } label: {
                                Label("Trash", systemImage: "trash")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(model.showingTrash ? Color.accentColor.opacity(0.25) : Color.clear)
                        }
                    }
                }
                .listStyle(.sidebar)
                .contextMenu {
                    if let ws = store.currentWorkspace { FolderMenu(folder: ws.url, model: model, actions: actions) }
                }
            }
            .searchable(text: $model.searchText, placement: .sidebar, prompt: "Search notes")
        }
    }

    @ViewBuilder private var searchResults: some View {
        let results = store.search(model.searchText)
        if results.isEmpty {
            Text("No matches").foregroundStyle(.secondary)
        }
        ForEach(results) { r in
            Button { model.open(r.url) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title.isEmpty ? "Untitled" : r.title).lineLimit(1)
                    Text(r.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(model.selectedDocument?.url.path == r.url.path ? Color.accentColor.opacity(0.25) : Color.clear)
        }
    }
}

struct WorkspaceSwitcher: View {
    let model: AppModel
    let actions: MainActions

    var body: some View {
        let store = model.store
        Menu {
            ForEach(Array(store.workspaces.enumerated()), id: \.element.id) { i, ws in
                Button {
                    store.currentWorkspaceID = ws.id
                } label: {
                    if ws.id == store.currentWorkspaceID { Image(systemName: "checkmark") }
                    Text(i < 9 ? "\(ws.name)    ⌘\(i + 1)" : ws.name)
                }
            }
            Divider()
            Button("Add Workspace…") { actions.addWorkspace(model) }
            if let cur = store.currentWorkspace, let idx = store.workspaces.firstIndex(of: cur) {
                if store.workspaces.count > 1 {
                    Button("Move Up") { store.moveWorkspace(fromOffsets: [idx], toOffset: idx - 1) }.disabled(idx == 0)
                    Button("Move Down") { store.moveWorkspace(fromOffsets: [idx], toOffset: idx + 2) }
                        .disabled(idx == store.workspaces.count - 1)
                }
                Divider()
                Button("Remove “\(cur.name)” from Jot (files stay on disk)") { actions.removeWorkspace(model, cur) }
            }
        } label: {
            Label(store.currentWorkspace?.name ?? "Choose Workspace", systemImage: "folder")
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Switch workspace (⌘1–⌘9)")
    }
}

struct TreeRow: View {
    let node: TreeNode
    let model: AppModel
    let actions: MainActions
    @ViewState private var expanded = true

    var body: some View {
        switch node {
        case .folder(let f):
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(f.children) { TreeRow(node: $0, model: model, actions: actions) }
            } label: {
                Label(f.name, systemImage: "folder")
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { actions.targetFolder = f.url }
                    .listRowBackground(actions.targetFolder?.path == f.url.path && model.selectedDocument == nil
                                       ? Color.accentColor.opacity(0.12) : Color.clear)
                    .contextMenu { menu }
            }
        case .note(let n):
            let selected = model.selectedDocument?.url.path == n.url.path && !model.showingTrash
            Button {
                actions.targetFolder = n.url.deletingLastPathComponent()
                model.open(n.url)
            } label: {
                Label(n.title.isEmpty ? "Untitled" : n.title, systemImage: "doc.text")
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(selected ? Color.accentColor.opacity(0.25) : Color.clear)
            .contextMenu { menu }
        }
    }

    @ViewBuilder private var menu: some View {
        let parent: URL = { if case .folder(let f) = node { return f.url }; return node.url.deletingLastPathComponent() }()
        FolderMenu(folder: parent, model: model, actions: actions)
        Divider()
        Button("Rename…") { actions.beginRename(node) }
        MoveToMenu(item: node.url, model: model, actions: actions)
        Divider()
        Button("Move to Trash", role: .destructive) { actions.trash(model, node.url) }
    }
}

struct FolderMenu: View {
    let folder: URL
    let model: AppModel
    let actions: MainActions
    var body: some View {
        Button("New Note") { actions.newNote(model, in: folder) }
        Button("New Folder…") { actions.beginNewFolder(model, in: folder) }
    }
}

struct MoveToMenu: View {
    let item: URL
    let model: AppModel
    let actions: MainActions

    var body: some View {
        Menu("Move to…") {
            if let ws = model.store.currentWorkspace {
                let current = item.deletingLastPathComponent().path
                ForEach(destinations(ws), id: \.url) { d in
                    Button(d.label) { actions.move(model, item, to: d.url) }
                        .disabled(d.url.path == current)
                }
            }
        }
    }

    private func destinations(_ ws: Workspace) -> [(label: String, url: URL)] {
        var out: [(String, URL)] = [(ws.name + " (top level)", ws.url)]
        func walk(_ nodes: [TreeNode], _ depth: Int) {
            for case .folder(let f) in nodes {
                if f.url.path == item.path || f.url.path.hasPrefix(item.path + "/") { continue }
                out.append((String(repeating: "    ", count: depth) + f.name, f.url))
                walk(f.children, depth + 1)
            }
        }
        walk(model.store.trees[ws.id] ?? [], 1)
        return out
    }
}

// MARK: - Detail

struct DetailView: View {
    let model: AppModel
    let actions: MainActions

    var body: some View {
        if model.store.workspaces.isEmpty {
            ContentUnavailableView {
                Label("No Workspace", systemImage: "folder.badge.questionmark")
            } description: {
                Text("Pick a folder on disk to keep your notes in.")
            } actions: {
                Button("Add Workspace…") { actions.addWorkspace(model) }.controlSize(.large)
            }
        } else if model.showingTrash {
            TrashView(model: model, actions: actions)
        } else if let doc = model.selectedDocument {
            NoteEditorHost(model: model, document: doc, focusOnLoad: true)
        } else {
            ContentUnavailableView("Select or create a note", systemImage: "doc.text",
                                   description: Text("Press ⌘N to create a new note."))
        }
    }
}

struct TrashView: View {
    let model: AppModel
    let actions: MainActions
    @ViewState private var confirmEmpty = false

    var body: some View {
        let _ = actions.trashVersion
        let _ = model.store.trees   // re-read the trash manifest whenever the watcher refreshes the workspace
        let items = model.store.currentWorkspace.map { model.store.trashItems(workspaceID: $0.id) } ?? []
        VStack(spacing: 0) {
            HStack {
                Text("Trash").font(.title2.bold())
                Spacer()
                Button("Empty Trash…", role: .destructive) { confirmEmpty = true }.disabled(items.isEmpty)
            }
            .padding()
            Divider()
            if items.isEmpty {
                ContentUnavailableView("Trash is empty", systemImage: "trash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(items) {
                    TableColumn("Name") { i in
                        Label(i.name, systemImage: i.isFolder ? "folder" : "doc.text").lineLimit(1)
                    }
                    TableColumn("Original Location") { i in
                        Text(i.originalRelativePath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    TableColumn("Trashed") { i in
                        Text(i.trashedAt.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    }.width(min: 120, ideal: 150)
                    TableColumn("") { i in
                        Button("Restore") { actions.restore(model, i) }
                    }.width(80)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .alert("Permanently delete all items in the Trash?", isPresented: $confirmEmpty) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) { actions.emptyTrash(model) }
        } message: { Text("This can't be undone.") }
    }
}

/// The CLT-only toolchain lacks the SwiftUIMacros plugin, so `@State` (a macro in this SDK) fails; use the wrapper type.
typealias ViewState = SwiftUI.State
