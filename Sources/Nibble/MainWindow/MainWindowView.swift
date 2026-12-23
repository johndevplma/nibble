import AppKit
import NibbleCore
import SwiftUI

/// A main window: one sidebar (glass: workspace, folders, notes) · editor / Trash (Paper).
struct MainWindowView: View {
    @Bindable var model: WindowModel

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
        .onAppear { FocusModeEscape.install(model.app) }
    }

    private var split: some View {
        NavigationSplitView {
            SidebarView(model: model)
                // Opens at its minimum width; drag to widen.
                .navigationSplitViewColumnWidth(min: 240, ideal: 240, max: 440)
                .toolbar {
                    ToolbarItemGroup {
                        Button { actions.newNote(model) } label: { Label("New Note", systemImage: "square.and.pencil") }
                            .help(model.app.settings.help("New Note", .newNote))
                        Button { actions.newFolder(model) } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                            .help(model.app.settings.help("New Folder", .newFolder))
                    }
                }
        } detail: {
            DetailView(model: model)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        let n = model.columns.mainPaneCount
                        Button { model.columns.mainEditor?.addEmptyPane() } label: {
                            Label("Add Column", systemImage: "rectangle.split.3x1")
                        }
                        .help(n >= NoteColumns.maxPanes ? "A note can have up to \(NoteColumns.maxPanes) columns" : "Add an empty column on the right")
                        .accessibilityLabel("Add Column")
                        .disabled(n == 0 || n >= NoteColumns.maxPanes || model.showingTrash || model.selectedDocument?.isEditable == false)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { actions.toggleFocusMode(model) } label: {
                            Label(model.focusMode ? "Exit Focus Mode" : "Enter Focus Mode",
                                  systemImage: model.focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                        .help(model.focusMode ? "Exit Focus Mode (\(model.app.settings.shortcuts[.focusMode].map { "\($0.display) or " } ?? "")Esc)"
                              : model.app.settings.help("Enter Focus Mode", .focusMode))
                    }
                }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search")
        .modifier(WindowTitle(model: model))
        .onChange(of: model.currentWorkspaceID) { _, _ in actions.workspaceChanged(model) }
        .onChange(of: model.store.trees) { _, _ in actions.treesChanged(model) }
        .onChange(of: model.focusMode) { _, on in
            // Collapse the underlying NSSplitViewController's sidebar item directly (animated, and
            // restored to its previous width on exit).
            model.focusColumns.apply(on, in: model.window) { [model] in if model.focusMode { model.focusMode = false } }
        }
        .alert("Empty the Trash?", isPresented: Binding(get: { actions.confirmEmptyTrash },
                                                        set: { actions.confirmEmptyTrash = $0 })) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) { actions.emptyTrash(model) }
        } message: {
            Text("Everything in the Trash is deleted permanently. You can’t undo this.")
        }
    }

}

/// Window title: the note's first line, else the workspace name. Its own modifier, so typing
/// re-evaluates only this, not the whole window.
private struct WindowTitle: ViewModifier {
    let model: WindowModel
    func body(content: Content) -> some View { content.navigationTitle(model.title) }
}
