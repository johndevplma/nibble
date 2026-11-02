import AppKit
import JotCore
import SwiftUI

/// What the popover is showing. Separate from the main window's selection.
@MainActor @Observable
final class PopoverState {
    var document: NoteDocument?
}

/// Menu bar status item + popover. The popover lists notes and edits note text with the
/// same editor as the main window.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    let state = PopoverState()

    init(model: AppModel) {
        self.model = model
        super.init()
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Jot")
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 380, height: 540)
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PopoverView(
            model: model, state: state,
            openInApp: { [weak self] url in self?.openInApp(url) },
            openSettings: { [weak self] in self?.openSettings() }))
    }

    @objc func togglePopover(_ sender: Any?) {
        if popover.isShown { closePopover() } else { showPopover() }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        // Activate so the popover's window becomes key and receives typing/shortcuts even in .accessory mode.
        NSApp.activate()
        popover.appearance = NSApp.appearance   // follow an app-level appearance override if one is set
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func closePopover() {
        if popover.isShown { popover.performClose(nil) }
    }

    func owns(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window === popover.contentViewController?.view.window
    }

    // Flush pending saves whenever the popover goes away (including click-away).
    func popoverWillClose(_ notification: Notification) { flush() }
    func popoverDidClose(_ notification: Notification) { flush() }

    private func flush() {
        if let d = state.document { model.store.flush(d) }
    }

    private func openInApp(_ url: URL?) {
        flush()
        closePopover()
        model.openInMainWindow(url)
    }

    private func openSettings() {
        closePopover()
        model.showMainWindow()
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }
}
