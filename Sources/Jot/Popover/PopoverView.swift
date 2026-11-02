import AppKit
import JotCore
import SwiftUI

struct PopoverView: View {
    let model: AppModel
    @Bindable var state: PopoverState
    let openInApp: (URL?) -> Void
    let openSettings: () -> Void

    private var store: NoteStore { model.store }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let doc = state.document {
                noteBar(doc)
                Divider()
                NoteEditorHost(model: model, document: doc, isPopover: true, focusOnLoad: true)
            } else {
                noteList
            }
        }
        .frame(width: 380, height: 540)
        .onChange(of: state.document?.url) { _, url in
            // The note was trashed from the main window: leave it.
            if let url, url.path.contains("/.trash/") { state.document = nil }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(Array(store.workspaces.enumerated()), id: \.element.id) { i, ws in
                    Button {
                        store.currentWorkspaceID = ws.id
                        state.document = nil
                    } label: {
                        Text(i < 9 ? "\(ws.name)   ⌘\(i + 1)" : ws.name)
                    }
                }
            } label: {
                Label(store.currentWorkspace?.name ?? "No Workspace", systemImage: "folder")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Spacer()
            Button { openInApp(nil) } label: { Image(systemName: "macwindow") }
                .buttonStyle(.borderless).help("Open app")
            Menu {
                Button("Open App") { openInApp(nil) }
                Button("Settings…") { openSettings() }
                Divider()
                Button("Quit Jot") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .onChange(of: store.currentWorkspaceID) { _, _ in
            if let d = state.document, d.workspaceID != store.currentWorkspaceID { store.flush(d); state.document = nil }
        }
    }

    private func noteBar(_ doc: NoteDocument) -> some View {
        HStack(spacing: 6) {
            Button {
                store.flush(doc)
                state.document = nil
            } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless).help("Back to notes")
            Text(doc.url.deletingPathExtension().lastPathComponent)
                .font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Open in app") { openInApp(doc.url) }
                .controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    @ViewBuilder private var noteList: some View {
        if let ws = store.currentWorkspace {
            let tree = store.trees[ws.id] ?? []
            if tree.isEmpty {
                ContentUnavailableView("No notes", systemImage: "note.text", description: Text("Create notes in the main window."))
            } else {
                List(tree, children: \.children) { node in
                    switch node {
                    case .folder(let f):
                        Label(f.name, systemImage: "folder")
                    case .note(let n):
                        Button {
                            state.document = store.document(for: n.url)
                        } label: {
                            Label(n.title, systemImage: "doc.text").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.sidebar)
            }
        } else {
            ContentUnavailableView {
                Label("No workspace", systemImage: "folder.badge.plus")
            } description: {
                Text("Add a workspace folder in the main window.")
            } actions: {
                Button("Open App") { openInApp(nil) }
            }
        }
    }
}
