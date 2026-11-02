import AppKit
import JotCore
import SwiftUI

/// Right column on paper: the editor, the Trash, or an empty state.
struct DetailView: View {
    let model: AppModel

    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            if !model.showingTrash, let doc = model.selectedDocument {
                NoteEditorHost(model: model, document: doc, focusOnLoad: true)
            } else if model.showingTrash {
                PaperEmptyState(symbol: "trash", title: "Trash",
                                message: "Restore puts an item back where it was. Empty Trash deletes everything in it for good.")
                    .id("trash")
            } else {
                PaperEmptyState(symbol: "doc.text", title: "Select a note",
                                message: "Choose a note from the list, or press ⌘N to start a new one.")
                    .id("select")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Trash in the list column (PaperList): a quiet list with Restore per item and Empty Trash… (confirmed).
struct TrashListView: View {
    let model: AppModel
    private var actions: MainActions { model.mainActions }

    var body: some View {
        let _ = actions.trashVersion
        let _ = model.store.trees   // re-read the manifest whenever the watcher refreshes the workspace
        let items = model.store.currentWorkspace.map { model.store.trashItems(workspaceID: $0.id) } ?? []
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Trash")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Spacer(minLength: 4)
                Button("Empty Trash…", role: .destructive) { actions.confirmEmptyTrash = true }
                    .controlSize(.small)
                    .disabled(items.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 8)
            if items.isEmpty {
                PaperEmptyState(symbol: "trash", title: "Trash is empty",
                                message: "Notes and folders you delete stay here until you empty the Trash.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            TrashRow(item: item) { actions.restore(model, item) }
                            if item.id != items.last?.id {
                                Divider().padding(.leading, 38)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.paperList.ignoresSafeArea())
    }
}

struct TrashRow: View {
    let item: TrashItem
    let restore: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.isFolder ? "folder" : "doc.text")
                .foregroundStyle(Color.inkSecondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1).truncationMode(.tail)
                Text("Deleted \(NoteDateFormat.string(for: item.trashedAt))")
                    .font(.callout)
                    .foregroundStyle(Color.inkSecondary)
                    .lineLimit(1)
                Label(location, systemImage: "folder")
                    .labelStyle(CompactLabelStyle())
                    .font(.caption)
                    .foregroundStyle(Color.inkSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Button("Restore", action: restore)
                .controlSize(.small)
                .help("Put it back in \(location)")
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
    }

    private var displayName: String {
        item.isFolder ? item.name : (item.name as NSString).deletingPathExtension
    }

    private var location: String {
        let parent = (item.originalRelativePath as NSString).deletingLastPathComponent
        return parent.isEmpty ? "Top level" : parent
    }
}

/// First run: no workspace yet. Full window, paper surface.
struct WelcomeView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Choose a folder for your notes")
                .font(.title.weight(.semibold))
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            Text("Jot saves every note as a plain Markdown file in a folder you pick. Your notes stay on your disk, readable by any app.")
                .font(.body)
                .foregroundStyle(Color.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            AccentButton(title: "Choose Folder…", accent: model.accentColor, large: true) {
                model.mainActions.addWorkspace(model)
            }
            .padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.paper.ignoresSafeArea())
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}
