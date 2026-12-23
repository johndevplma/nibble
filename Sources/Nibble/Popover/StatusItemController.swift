import AppKit
import NibbleCore
import SwiftUI

/// What the popover is showing: its own workspace (persisted) and open note, independent of
/// the main windows.
@MainActor @Observable
final class PopoverState: WorkspaceSurface {
    unowned let app: AppModel
    var document: NoteDocument?
    var workspaceID: UUID? {
        didSet { app.defaults.set(workspaceID?.uuidString, forKey: Self.defaultsKey) }
    }
    let columns = ColumnCommandState()

    static let defaultsKey = "nibble.popoverWorkspaceID"

    init(app: AppModel) {
        self.app = app
        // Upgrade: start on the old app-wide selection.
        workspaceID = app.defaults.string(forKey: Self.defaultsKey).flatMap(UUID.init(uuidString:))
            ?? app.store.legacyCurrentWorkspaceID
    }

    func selectWorkspace(_ id: UUID) { workspaceID = id }

    /// ⌘1–⌘9 in the popover.
    func selectWorkspace(atIndex i: Int) {
        if let id = store.workspaceID(atIndex: i) { workspaceID = id }
    }
}

/// Menu bar status item + popover. The popover lists notes and edits note text with the
/// same editor as the main window.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var appearanceObservation: NSKeyValueObservation?
    let state: PopoverState

    init(model: AppModel) {
        self.model = model
        state = model.popover
        super.init()
        if let button = statusItem.button {
            button.image = Self.glyph()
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
        // The status bar button's appearance follows the menu bar, not the app, so the popover
        // would not inherit Settings → Theme. Mirror the app's effective appearance, live.
        popover.appearance = NSApp.effectiveAppearance
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] app, _ in
            MainActor.assumeIsolated { self?.popover.appearance = app.effectiveAppearance }
        }
        // Close when Nibble stops being the active app (Cmd-Tab, clicking another app). The transient
        // behavior alone missed this after a menu had been open in the popover.
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePopover() }
        }
        installTestHook()
    }
    private var resignObserver: NSObjectProtocol?

    /// Test hook for runtime checks (only with NIBBLE_DEFAULTS_SUITE): the distributed notification
    /// `nibble.test.togglePopover` with the suite name as object toggles the popover, since
    /// background UI automation can't click a status item.
    private func installTestHook() {
        guard let suite = ProcessInfo.processInfo.environment["NIBBLE_DEFAULTS_SUITE"] else { return }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("nibble.test.togglePopover"),
                                                            object: suite, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePopover(nil) }
        }
        // `nibble.test.popoverWindow`: the same popover content in an ordinary window, so background
        // UI automation (which cannot see popover windows) can look at and drive it.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("nibble.test.popoverWindow"),
                                                            object: suite, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showTestWindow() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("nibble.test.settings"),
                                                            object: suite, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openSettings() }
        }
        // `nibble.test.removeLastWorkspace`: removes the last workspace like the switcher's "Remove…"
        // (background automation can't open that SwiftUI menu).
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("nibble.test.removeLastWorkspace"),
                                                            object: suite, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let ws = self.model.store.workspaces.last else { return }
                self.model.removeWorkspace(ws)
            }
        }
        // `nibble.test.closeMainWindows`: closes every main window like its close button.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("nibble.test.closeMainWindows"),
                                                            object: suite, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.windows.forEach { $0.window?.performClose(nil) } }
        }
        // `nibble.test.backdrop`: a plain window right under the shown popover; capturing it shows the
        // popover composited on top (automation can't capture the popover window itself).
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("nibble.test.backdrop"),
                                                            object: suite, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showBackdrop() }
        }
    }

    private var backdrop: NSWindow?

    private func showBackdrop() {
        guard let pw = popover.contentViewController?.view.window, popover.isShown else { return }
        let frame = pw.frame.insetBy(dx: -24, dy: -24)
        if backdrop == nil {
            let w = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "Backdrop (test)"
            w.isReleasedWhenClosed = false
            w.backgroundColor = .systemGray
            backdrop = w
        }
        backdrop?.setFrame(frame, display: true)
        backdrop?.orderFront(nil)
        pw.orderFront(nil)
    }

    private var testWindow: NSWindow?

    private func showTestWindow() {
        if testWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 540),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Popover (test)"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: PopoverView(
                model: model, state: state,
                openInApp: { [weak self] url in self?.openInApp(url) },
                openSettings: { [weak self] in self?.openSettings() }))
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flush() }
            }
            w.center()
            testWindow = w
        }
        testWindow?.makeKeyAndOrderFront(nil)
    }

    /// The template glyph from the asset catalog; the SF Symbol when running without it (`swift run`).
    private static func glyph() -> NSImage? {
        if let img = NSImage(named: "StatusGlyph") {
            img.isTemplate = true
            img.accessibilityDescription = "Nibble"
            return img
        }
        return NSImage(systemSymbolName: "note.text", accessibilityDescription: "Nibble")
    }

    @objc func togglePopover(_ sender: Any?) {
        if popover.isShown { closePopover() } else { showPopover() }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        // Activate so the popover's window becomes key and receives typing/shortcuts even in .accessory mode.
        NSApp.activate()
        popover.appearance = NSApp.effectiveAppearance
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
    func popoverDidClose(_ notification: Notification) {
        flush()
        // An untouched New Note doesn't outlive the popover.
        if let d = state.document, d.text.isEmpty {
            model.leavePopoverNote(d)
            if !FileManager.default.fileExists(atPath: d.url.path) { state.document = nil }
        }
    }

    private func flush() {
        if let d = state.document { model.store.flush(d) }
    }

    private func openInApp(_ url: URL?) {
        flush()
        closePopover()
        model.openInMainWindow(url)
    }

    /// Opens the SwiftUI Settings scene by performing the app menu's own "Settings…" item
    /// (`showSettingsWindow:` sent directly is ignored by SwiftUI on macOS 14+). Works without the
    /// main window, also in .accessory mode.
    private func openSettings() {
        closePopover()
        NSApp.activate()
        let appMenu = NSApp.mainMenu?.items.first?.submenu
        if let item = appMenu?.items.first(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command }),
           let index = appMenu?.index(of: item) {
            appMenu?.performActionForItem(at: index)
        }
    }
}
