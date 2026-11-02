import AppKit
import JotCore
import JotEditor
import SwiftUI

/// Hosts the one editor (`NoteEditorController`) in SwiftUI. Used by both the main window
/// and the popover; `isPopover` turns off scroll-past-end and collapse persistence.
struct NoteEditorHost: NSViewRepresentable {
    let model: AppModel
    let document: NoteDocument?
    var isPopover = false
    var focusOnLoad = false

    func makeCoordinator() -> Coordinator { Coordinator(model: model, isPopover: isPopover) }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.controller.scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let c = context.coordinator
        c.controller.theme = model.editorTheme(compact: isPopover)
        c.bind(document, focus: focusOnLoad)
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
        coordinator.bind(nil, focus: false)
    }

    @MainActor final class Coordinator {
        let model: AppModel
        let controller: NoteEditorController
        let isPopover: Bool
        private(set) weak var document: NoteDocument?

        init(model: AppModel, isPopover: Bool) {
            self.model = model
            self.isPopover = isPopover
            controller = NoteEditorController(theme: model.editorTheme(compact: isPopover), scrollPastEnd: !isPopover)
        }

        func bind(_ doc: NoteDocument?, focus: Bool) {
            guard doc !== document else { return }
            // Note switch: flush whatever the previous note had pending.
            if let old = document { model.store.flush(old) }
            document = doc
            let saved = doc.map { model.store.collapsedLines(for: $0.url) } ?? []
            controller.load(doc, collapsed: saved)
            if isPopover {
                controller.onCollapsedChange = nil  // view-only collapsing
            } else {
                controller.onCollapsedChange = { [weak self, weak doc] lines in
                    guard let self, let doc else { return }
                    self.model.store.setCollapsedLines(lines, for: doc.url)
                }
            }
            if focus, doc != nil {
                DispatchQueue.main.async { [controller] in
                    controller.textView.window?.makeFirstResponder(controller.textView)
                }
            }
        }
    }
}
