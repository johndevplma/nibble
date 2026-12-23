import AppKit
import NibbleCore
import NibbleEditor
import SwiftUI

/// Hosts a note's editors (`ColumnEditorView`: one editor, or a title + 2–4 panes) in SwiftUI.
/// Used by both the main window and the popover; `isPopover` turns off scroll-past-end and
/// collapse persistence, and always stacks panes.
struct NoteEditorHost: NSViewRepresentable {
    /// The popover or a main window: its workspace accent themes the editor.
    let model: any WorkspaceSurface
    let document: NoteDocument?
    var isPopover = false
    var focusOnLoad = false

    func makeCoordinator() -> Coordinator { Coordinator(model: model, isPopover: isPopover) }

    func makeNSView(context: Context) -> ColumnEditorView {
        context.coordinator.view
    }

    func updateNSView(_ view: ColumnEditorView, context: Context) {
        let c = context.coordinator
        view.theme = model.editorTheme(compact: isPopover)
        c.bind(document, focus: focusOnLoad)
    }

    static func dismantleNSView(_ view: ColumnEditorView, coordinator: Coordinator) {
        coordinator.bind(nil, focus: false)
        coordinator.model.columns.unregister(view)
    }

    @MainActor final class Coordinator {
        let model: any WorkspaceSurface
        let view: ColumnEditorView
        let isPopover: Bool
        private(set) weak var document: NoteDocument?

        init(model: any WorkspaceSurface, isPopover: Bool) {
            self.model = model
            self.isPopover = isPopover
            view = ColumnEditorView(theme: model.editorTheme(compact: isPopover), alwaysStacked: isPopover, scrollPastEnd: !isPopover)
            view.onPaneCountChange = { [weak model, weak view] _ in
                guard let model, let view else { return }
                model.columns.update(view)
            }
            view.onFocus = { [weak model, weak view] in
                guard let model, let view else { return }
                model.columns.focused(view)
                model.app.focusedColumns = model.columns
            }
            if !isPopover { model.columns.mainEditor = view }
        }

        func bind(_ doc: NoteDocument?, focus: Bool) {
            guard doc !== document else { return }
            // Note switch: flush whatever the previous note had pending.
            if let old = document { model.store.flush(old) }
            document = doc
            let store = model.store
            view.loadCollapsed = { [weak doc] in doc.map { store.collapsedLines(for: $0.url) } ?? [] }
            if isPopover {
                view.saveCollapsed = nil   // view-only collapsing
            } else {
                view.saveCollapsed = { [weak doc] lines in if let doc { store.setCollapsedLines(lines, for: doc.url) } }
            }
            view.bind(doc)
            if focus, doc != nil {
                DispatchQueue.main.async { [view] in view.focusEditor() }
            }
        }
    }
}

/// One surface's editor hosts (a main window's, or the popover's) and their pane counts, for the
/// toolbar button; `AppModel.focusedColumns` points at the one whose editor last had focus (Format menu).
@MainActor @Observable
final class ColumnCommandState {
    @ObservationIgnored weak var mainEditor: ColumnEditorView? { didSet { refresh() } }
    @ObservationIgnored weak var focusedEditor: ColumnEditorView?
    /// Pane count in the main window (0 = no note).
    private(set) var mainPaneCount = 0
    /// Pane count of the editor that last had focus (main window or popover).
    private(set) var focusedPaneCount = 0

    func update(_ v: ColumnEditorView) { refresh() }

    func focused(_ v: ColumnEditorView) {
        focusedEditor = v
        refresh()
    }

    enum Command { case add, remove, next, previous }

    /// A menu command no text view took (no key window, e.g. the app is in the background):
    /// act on the editor that last had focus.
    func perform(_ c: Command) {
        guard let host = focusedEditor ?? mainEditor, let e = host.focusedEditor ?? host.paneEditors.first else { return }
        switch c {
        case .add: if host.canAddColumn(e) { host.addColumn(e) }
        case .remove: if host.canRemoveColumn(e) { host.removeColumn(e) }
        case .next: _ = host.moveToAdjacentColumn(e, forward: true)
        case .previous: _ = host.moveToAdjacentColumn(e, forward: false)
        }
    }

    func unregister(_ v: ColumnEditorView) {
        if focusedEditor === v { focusedEditor = nil }
        refresh()
    }

    private func refresh() {
        let m = mainEditor.map { $0.model == nil ? 0 : $0.paneCount } ?? 0
        let f = (focusedEditor ?? mainEditor).map { $0.model == nil ? 0 : $0.paneCount } ?? 0
        if m != mainPaneCount { mainPaneCount = m }
        if f != focusedPaneCount { focusedPaneCount = f }
    }
}
