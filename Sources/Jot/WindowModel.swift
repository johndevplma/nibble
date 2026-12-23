import AppKit
import JotCore
import JotEditor
import Observation
import SwiftUI

/// A surface that shows one workspace: the popover or one main window. Each keeps its own
/// workspace selection (resolved with `WorkspaceSelection`, so a removed workspace falls back to
/// the first one) and colors its chrome and editor with that workspace's accent.
@MainActor
protocol WorkspaceSurface: AnyObject {
    var app: AppModel { get }
    /// The stored selection (may name a removed workspace; use `currentWorkspaceID`).
    var workspaceID: UUID? { get }
    /// Editor hosts and pane counts of this surface (toolbar Add Column, Format menu).
    var columns: ColumnCommandState { get }
}

extension WorkspaceSurface {
    var store: NoteStore { app.store }
    var settings: AppSettings { app.settings }

    /// The workspace this surface shows: its selection while it exists, else the first one.
    var currentWorkspaceID: UUID? { WorkspaceSelection.resolve(workspaceID, in: store.workspaces) }
    var currentWorkspace: Workspace? { store.workspace(id: currentWorkspaceID) }

    /// This surface's workspace accent; recolors chrome and editor when the workspace changes.
    var accent: NSColor { currentWorkspace?.accentNSColor ?? WorkspaceAccent.standard.nsColor }
    var accentColor: Color { Color(nsColor: accent) }
    var accentName: String { currentWorkspace?.accentName ?? WorkspaceAccent.standard.displayName }

    /// Editor theme for a main window (readable measure) or the popover (full width).
    func editorTheme(compact: Bool) -> EditorTheme {
        EditorTheme(font: settings.font, colors: Brand.editorColors(accent: accent),
                    maxTextWidth: compact ? 0 : CGFloat(settings.editorWidth),
                    titleScale: CGFloat(settings.titleSize.scale),
                    indentSpaces: settings.tabSize)
    }
}

/// One main window: its workspace, open note, list scope, Trash view, search, focus mode and
/// columns. App-wide things (store, settings, login item) live on `app`.
@MainActor @Observable
final class WindowModel: WorkspaceSurface, Identifiable {
    let id: UUID
    unowned let app: AppModel

    var workspaceID: UUID? { didSet { if workspaceID != oldValue { app.mainWindows.saveSoon() } } }
    /// Note open in this window (identity survives renames; `url` updates).
    var selectedDocument: NoteDocument? { didSet { if selectedDocument !== oldValue { app.mainWindows.saveSoon() } } }
    var showingTrash = false
    var searchText = ""
    /// What the note list shows (sidebar selection when `showingTrash` is false).
    var listScope: NoteScope = .allNotes
    /// Sidebar and note list hidden; only the editor.
    var focusMode = false
    /// File actions of this window (toolbar, sidebar, list, menu commands).
    let mainActions = MainActions()
    let columns = ColumnCommandState()
    @ObservationIgnored let focusColumns = FocusModeColumns()
    @ObservationIgnored weak var window: NSWindow?

    init(app: AppModel, id: UUID = UUID(), workspaceID: UUID?, document: NoteDocument? = nil) {
        self.app = app
        self.id = id
        self.workspaceID = workspaceID
        self.selectedDocument = document
    }

    /// Opens a note here, or fronts the window that already shows it.
    func open(_ url: URL) { app.openNote(url, from: self) }

    /// Shows `doc` in this window (routing already decided it belongs here).
    func show(_ doc: NoteDocument) {
        showingTrash = false
        if doc.workspaceID != currentWorkspaceID, store.workspace(id: doc.workspaceID) != nil { workspaceID = doc.workspaceID }
        selectedDocument = doc
    }

    func selectWorkspace(_ id: UUID) { workspaceID = id }

    /// ⌘1–⌘9 in this window.
    func selectWorkspace(atIndex i: Int) {
        if let id = store.workspaceID(atIndex: i) { workspaceID = id }
    }

    /// Window title: the open note's first line, else the workspace name.
    var title: String {
        if let d = selectedDocument, !showingTrash { return TitleSanitizer.displayTitle(forText: d.text) }
        return currentWorkspace?.name ?? "Nibble"
    }
}
