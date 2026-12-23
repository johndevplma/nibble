import AppKit
import NibbleCore
import SwiftUI

/// The sidebar's note section: the notes in the selected scope, or search results.
/// Always derived from `store.trees` (via `notes(in:)` / `searchNotes`), so watcher refreshes show up.
/// Its rows sit inside the sidebar `List`.
struct NoteListView: View {
    let model: WindowModel
    private var actions: MainActions { model.mainActions }
    private var store: NoteStore { model.store }

    private var query: String { model.searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searching: Bool { !query.isEmpty }

    var body: some View {
        let sort = model.settings.noteSort
        let notes = model.currentWorkspaceID.map { id in
            searching ? store.searchNotes(query, in: id, sort: sort) : store.notes(in: model.listScope, workspace: id, sort: sort)
        } ?? []
        let showFolder = searching || model.listScope == .allNotes
        // Pinned notes lead the list (not search results); labeled only when both groups show.
        let pinnedCount = searching ? 0 : notes.prefix { $0.pinned }.count
        let sectioned = pinnedCount > 0 && pinnedCount < notes.count
        header(count: notes.count)
            .sidebarContentRow()
        if notes.isEmpty {
            emptyState.sidebarContentRow()
        } else {
            ForEach(Array(notes.enumerated()), id: \.element.id) { i, n in
                VStack(spacing: 0) {
                    if sectioned, i == 0 { sectionLabel("Pinned") }
                    if sectioned, i == pinnedCount { sectionLabel("Notes").padding(.top, 8) }
                    NoteListRow(note: n, showFolder: showFolder, showPin: !sectioned && n.pinned,
                                dateField: sort.field, model: model)
                }
                .sidebarContentRow()
            }
        }
    }

    private var scopeTitle: String {
        if searching { return "Results" }
        switch model.listScope {
        case .allNotes: return "All Notes"
        case .folder(let u):
            if u.path == model.currentWorkspace?.url.path { return model.currentWorkspace?.name ?? u.lastPathComponent }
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
            Menu {
                NoteSortMenuItems(settings: model.settings)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.callout)
                    .foregroundStyle(Color.inkSecondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Sort notes by \(model.settings.noteSort.field.displayName)")
            .accessibilityLabel("Sort Notes")
        }
        .padding(.leading, SidebarContentMetrics.textLeading)
        .padding(.trailing, SidebarContentMetrics.trailing)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, SidebarContentMetrics.textLeading)
        .padding(.trailing, SidebarContentMetrics.trailing)
            .padding(.top, 2)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var emptyState: some View {
        if searching {
            SidebarEmptyState(symbol: "magnifyingglass", title: "No results for “\(query)”",
                       message: "Check the spelling or try another word. Search covers titles and note text in this workspace.")
        } else if case .folder(let u) = model.listScope, u.path != model.currentWorkspace?.url.path {
            SidebarEmptyState(symbol: "folder", title: "This folder is empty",
                       message: "New notes you create here are saved in “\(u.lastPathComponent)”.",
                       actionTitle: "New Note", accent: model.accentColor) { actions.newNote(model, in: u) }
        } else {
            SidebarEmptyState(symbol: "square.and.pencil", title: "No notes yet",
                       message: "Notes you write in this workspace appear here.",
                       actionTitle: "New Note", accent: model.accentColor) { actions.newNote(model) }
        }
    }
}

/// Empty notes / Trash section in the sidebar: a short centered block. The message reserves
/// its lines up front, since sidebar `List` rows keep the height they are first measured at.
struct SidebarEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var accent: Color = .accentColor
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Color.inkSecondary.opacity(0.7))
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.caption)
                .foregroundStyle(Color.inkSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(4, reservesSpace: true)
            if let actionTitle, let action {
                AccentButton(title: actionTitle, accent: accent, action: action)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
    }
}

enum SidebarContentMetrics {
    /// Leading padding inside a content row that lines its text up with the sidebar row icons.
    static let textLeading: CGFloat = 20
    /// Leading padding for a content row that starts with a 20pt icon frame (Trash items),
    /// lining it up with the sidebar row icons.
    static let iconLeading: CGFloat = 15
    static let trailing: CGFloat = 10
}

extension View {
    /// A content row in the sidebar `List` (notes, Trash items): no system background or
    /// separator; the row draws its own selection and hover. The negative insets cancel the
    /// sidebar's row margins so the row spans the same width as the All Notes / folder pills.
    func sidebarContentRow() -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: -15, bottom: 1, trailing: -6))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Sort field and direction pickers (list header menu and View → Sort Notes By).
struct NoteSortMenuItems: View {
    let settings: AppSettings

    var body: some View {
        let sort = settings.noteSort
        Picker("Sort By", selection: Binding(get: { sort.field },
                                             set: { settings.noteSort = $0 == sort.field ? sort : .defaultOrder(for: $0) })) {
            ForEach(NoteSort.Field.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.inline)
        Divider()
        Picker("Order", selection: Binding(get: { sort.ascending },
                                           set: { settings.noteSort = NoteSort(field: sort.field, ascending: $0) })) {
            Text(sort.directionNames.descending).tag(false)
            Text(sort.directionNames.ascending).tag(true)
        }
        .pickerStyle(.inline)
    }
}

/// One note: title, date + snippet, and (All Notes / search) the folder it lives in.
struct NoteListRow: View {
    let note: NoteSummary
    let showFolder: Bool
    /// Pin glyph before the title (when the list has no Pinned section to say so).
    let showPin: Bool
    /// Date Created sort shows the creation date; otherwise the date edited.
    let dateField: NoteSort.Field
    let model: WindowModel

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
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if showPin {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(secondary)
                            .accessibilityLabel("Pinned")
                    }
                    Text(SearchHighlight.text(note.title.isEmpty ? "Untitled" : note.title,
                                        note.title.isEmpty ? [] : note.titleMatches, selected: sel, accent: model.accentColor))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(primary)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(NoteDateFormat.string(for: dateField == .created ? note.created : note.modified))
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
                Label(note.folder.isEmpty ? (model.currentWorkspace?.name ?? "") : note.folder,
                      systemImage: "folder")
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .labelStyle(CompactLabelStyle())
            }
        }
        .padding(.leading, SidebarContentMetrics.textLeading)
        .padding(.trailing, SidebarContentMetrics.trailing)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(sel ? model.accentColor : (hovering ? Color.ink.opacity(0.05) : .clear))
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture {
            // ⌘- or ⌥-click opens the note in a new window.
            guard actions.renamingPath != note.url.path else { return }
            let mods = NSEvent.modifierFlags
            model.app.openNote(note.url, from: model, newWindow: mods.contains(.command) || mods.contains(.option))
        }
        .contextMenu {
            Button("Open in New Window") { model.app.openNote(note.url, from: model, newWindow: true) }
            Divider()
            Button(note.pinned ? "Unpin Note" : "Pin Note") { model.store.setPinned(!note.pinned, for: note.url) }
            Divider()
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
