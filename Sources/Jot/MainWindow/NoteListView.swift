import AppKit
import JotCore
import SwiftUI

/// Middle column on PaperList: the notes in the selected scope, or search results.
/// Always derived from `store.trees` (via `notes(in:)` / `searchNotes`), so watcher refreshes show up.
struct NoteListView: View {
    let model: AppModel
    private var actions: MainActions { model.mainActions }
    private var store: NoteStore { model.store }

    private var query: String { model.searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searching: Bool { !query.isEmpty }

    var body: some View {
        let notes = searching ? store.searchNotes(query) : store.notes(in: model.listScope)
        let showFolder = searching || model.listScope == .allNotes
        VStack(spacing: 0) {
            header(count: notes.count)
            if notes.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(notes) { n in
                            NoteListRow(note: n, showFolder: showFolder, model: model)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.paperList.ignoresSafeArea())
    }

    private var scopeTitle: String {
        if searching { return "Results" }
        switch model.listScope {
        case .allNotes: return "All Notes"
        case .folder(let u):
            if u.path == store.currentWorkspace?.url.path { return store.currentWorkspace?.name ?? u.lastPathComponent }
            return u.lastPathComponent
        }
    }

    private func header(count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(scopeTitle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Text(count == 1 ? "1 note" : "\(count) notes")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(Color.inkSecondary)
                .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var emptyState: some View {
        if searching {
            PaperEmptyState(symbol: "magnifyingglass", title: "No results for “\(query)”",
                       message: "Check the spelling or try another word. Search covers titles and note text in this workspace.")
        } else if case .folder(let u) = model.listScope, u.path != store.currentWorkspace?.url.path {
            PaperEmptyState(symbol: "folder", title: "This folder is empty",
                       message: "New notes you create here are saved in “\(u.lastPathComponent)”.",
                       actionTitle: "New Note", accent: model.accentColor) { actions.newNote(model, in: u) }
        } else {
            PaperEmptyState(symbol: "square.and.pencil", title: "No notes yet",
                       message: "Notes you write in this workspace appear here, newest first.",
                       actionTitle: "New Note", accent: model.accentColor) { actions.newNote(model) }
        }
    }
}

/// One note: title, date + snippet, and (All Notes / search) the folder it lives in.
struct NoteListRow: View {
    let note: NoteSummary
    let showFolder: Bool
    let model: AppModel

    @State private var hovering = false
    private var actions: MainActions { model.mainActions }

    private var selected: Bool {
        !model.showingTrash && model.selectedDocument?.url.path == note.url.path
    }

    var body: some View {
        let sel = selected
        let primary: Color = sel ? .onAccent : .ink
        let secondary: Color = sel ? .onAccent.opacity(0.82) : .inkSecondary
        VStack(alignment: .leading, spacing: 3) {
            if actions.renamingPath == note.url.path {
                InlineRenameField(initial: note.title, font: .body.weight(.semibold),
                                  commit: { actions.commitNoteRename(model, note.url, to: $0) },
                                  cancel: { actions.cancelRename() })
            } else {
                Text(SearchHighlight.text(note.title.isEmpty ? "Untitled" : note.title,
                                    note.title.isEmpty ? [] : note.titleMatches, selected: sel, accent: model.accentColor))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(primary)
                    .lineLimit(1).truncationMode(.tail)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(NoteDateFormat.string(for: note.modified))
                    .foregroundStyle(primary.opacity(sel ? 0.95 : 0.8))
                    .monospacedDigit()
                    .fixedSize()
                Text(note.snippet.isEmpty
                     ? AttributedString("No additional text")
                     : SearchHighlight.text(note.snippet, note.snippetMatches, selected: sel, accent: model.accentColor))
                    .foregroundStyle(secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            .font(.callout)
            if showFolder {
                Label(note.folder.isEmpty ? (model.store.currentWorkspace?.name ?? "") : note.folder,
                      systemImage: "folder")
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .labelStyle(CompactLabelStyle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(sel ? model.accentColor : (hovering ? Color.ink.opacity(0.05) : .clear))
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { if actions.renamingPath != note.url.path { model.open(note.url) } }
        .contextMenu {
            Button("Rename") { actions.renamingPath = note.url.path }
            MoveToMenu(item: note.url, model: model)
            Button("Show in Finder") { actions.revealInFinder(note.url) }
            Divider()
            Button("Move to Trash") { actions.trash(model, note.url) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(sel ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.open(note.url) }
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.imageScale(.small); configuration.title }
    }
}

/// Search match highlighting: an accent-tinted wash (on a selected row: a light wash + underline).
enum SearchHighlight {
    static func text(_ s: String, _ ranges: [NSRange], selected: Bool, accent: Color) -> AttributedString {
        var a = AttributedString(s)
        guard !ranges.isEmpty else { return a }
        for r in ranges {
            guard let sr = Range(r, in: s), let ar = Range(sr, in: a) else { continue }
            if selected {
                a[ar].backgroundColor = Color.onAccent.opacity(0.22)
                a[ar].underlineStyle = .single
            } else {
                a[ar].backgroundColor = accent.opacity(0.36)
                a[ar].foregroundColor = Color.ink
            }
        }
        return a
    }
}
