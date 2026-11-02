import AppKit
import JotCore
import SwiftUI

/// Main window: sidebar (glass) · note list (PaperList) · editor / Trash (Paper).
struct MainWindowView: View {
    @Bindable var model: AppModel

    private var actions: MainActions { model.mainActions }

    var body: some View {
        Group {
            if model.store.workspaces.isEmpty {
                WelcomeView(model: model)
            } else {
                split
            }
        }
        .tint(model.accentColor)
        .alert("Something went wrong", isPresented: Binding(get: { actions.error != nil }, set: { if !$0 { actions.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(actions.error ?? "") }
        .onAppear { FocusModeEscape.install(model) }
    }

    private var split: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } content: {
            ZStack {
                if model.showingTrash, model.searchText.isEmpty { TrashListView(model: model) } else { NoteListView(model: model) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationSplitViewColumnWidth(min: 220, ideal: 290, max: 440)
                .toolbar {
                    ToolbarItemGroup {
                        Button { actions.newNote(model) } label: { Label("New Note", systemImage: "square.and.pencil") }
                            .help("New Note (⌘N)")
                        Button { actions.newFolder(model) } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                            .help("New Folder (⇧⌘N)")
                    }
                }
        } detail: {
            DetailView(model: model)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { actions.toggleFocusMode(model) } label: {
                            Label(model.focusMode ? "Exit Focus Mode" : "Enter Focus Mode",
                                  systemImage: model.focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                        .help(model.focusMode ? "Exit Focus Mode (⌃⌘F or Esc)" : "Enter Focus Mode (⌃⌘F)")
                    }
                }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search")
        .navigationTitle(windowTitle)
        .onChange(of: model.store.currentWorkspaceID) { _, _ in actions.workspaceChanged(model) }
        .onChange(of: model.store.trees) { _, _ in actions.treesChanged(model) }
        .onChange(of: model.focusMode) { _, on in
            // NavigationSplitView ignores .detailOnly for three columns on macOS: collapse the
            // underlying NSSplitViewController's sidebar and content items directly.
            FocusModeColumns.apply(on) { [model] in if model.focusMode { model.focusMode = false } }
        }
        .alert("Empty the Trash?", isPresented: Binding(get: { actions.confirmEmptyTrash },
                                                        set: { actions.confirmEmptyTrash = $0 })) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) { actions.emptyTrash(model) }
        } message: {
            Text("Everything in the Trash is deleted permanently. You can’t undo this.")
        }
    }

    private var windowTitle: String {
        if let d = model.selectedDocument, !model.showingTrash {
            let t = d.url.deletingPathExtension().lastPathComponent
            return t.isEmpty ? "Untitled" : t
        }
        return "Jot"
    }
}
