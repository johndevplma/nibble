import AppKit
import NibbleCore
import SwiftUI

/// Creates, fronts, tracks and restores the main windows (any number, each with its own
/// `WindowModel`). The set of open windows is saved to `nibble.mainWindows` (workspace, note,
/// frame) whenever it changes and at quit, and restored at launch.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    unowned let app: AppModel

    /// Before a window is shown: close the popover, Dock icon on, activate (set by the app delegate).
    var willShowWindow: () -> Void = {}
    /// After a main window closed (the app delegate goes menu-bar only once none is visible).
    var didCloseWindow: () -> Void = {}

    static let defaultsKey = "nibble.mainWindows"
    /// Frame of the single main window before multiple windows (seeds the first window).
    static let legacyAutosaveName = "NibbleMainWindow"
    static let windowID = NSUserInterfaceItemIdentifier("NibbleMainWindow")

    struct Saved: Codable, Equatable {
        var id: UUID
        var workspaceID: UUID?
        var notePath: String?
        var frame: String?
    }

    /// Saved windows not restored yet (launched at login: restored on the first request for a window).
    private var pendingRestore: [Saved]?
    private var terminating = false
    private var saveScheduled = false

    init(app: AppModel) {
        self.app = app
        super.init()
    }

    var anyVisible: Bool { app.windows.contains { $0.window?.isVisible == true } }

    // MARK: Launch

    /// Normal launch: reopen the saved windows (or one window if none were saved).
    func restoreAtLaunch() {
        pendingRestore = loadSaved()
        showAny()
    }

    /// Launched at login: no window now; the saved ones come back with the first window request.
    func deferRestore() {
        pendingRestore = loadSaved()
    }

    // MARK: Showing

    /// Fronts the active (or last) window; else restores the saved windows; else opens one.
    func showAny() {
        if let w = app.frontmostWindow ?? app.windows.last {
            focus(w)
            return
        }
        if let saved = pendingRestore, !saved.isEmpty {
            pendingRestore = nil
            restore(saved)
            return
        }
        pendingRestore = nil
        let ws = app.store.legacyCurrentWorkspaceID ?? app.popover.currentWorkspaceID
        openWindow(workspaceID: ws, document: nil, legacyFrame: true)
    }

    /// Launched at login and no window yet: bring the saved windows back before opening another
    /// (so opening a note from the popover doesn't drop them).
    func restorePendingIfNeeded() {
        guard app.windows.isEmpty, let saved = pendingRestore, !saved.isEmpty else { return }
        pendingRestore = nil
        restore(saved)
    }

    func focus(_ w: WindowModel) {
        willShowWindow()
        w.window?.makeKeyAndOrderFront(nil)
        app.activeWindow = w
    }

    /// Opens a new window on `workspaceID` (resolved: a missing workspace falls back to the first),
    /// optionally showing `document`.
    @discardableResult
    func openWindow(workspaceID: UUID?, document: NoteDocument?, id: UUID = UUID(), frame: NSRect? = nil,
                    legacyFrame: Bool = false) -> WindowModel {
        // A window with nothing to show yet is fine (welcome screen); an id that doesn't resolve
        // is kept only if there are no workspaces at all.
        let wm = WindowModel(app: app, id: id, workspaceID: WorkspaceSelection.resolve(workspaceID, in: app.store.workspaces) ?? workspaceID,
                             document: document)
        let w = makeWindow(for: wm)
        place(w, frame: frame, legacyFrame: legacyFrame)
        app.windows.append(wm)
        pendingRestore = nil
        focus(wm)
        saveSoon()
        return wm
    }

    private func makeWindow(for wm: WindowModel) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Nibble"
        w.identifier = Self.windowID
        w.toolbarStyle = .unified
        w.titleVisibility = .hidden      // the note title is on the paper; the toolbar stays quiet
        w.tabbingMode = .disallowed
        w.titlebarSeparatorStyle = .automatic
        w.isReleasedWhenClosed = false
        w.delegate = self
        wm.window = w
        let host = NSHostingController(rootView: MainWindowView(model: wm))
        host.sizingOptions = []   // don't shrink the window to SwiftUI's fitting size
        host.sceneBridgingOptions = [.toolbars, .title]
        w.contentViewController = host
        // Three columns: sidebar 180 + list 220 + editor ≥ 320.
        w.contentMinSize = Self.minSize
        return w
    }

    private static let minSize = NSSize(width: 760, height: 420)
    private static let defaultSize = NSSize(width: 1100, height: 700)

    /// A saved frame (if it is still on a screen), else the old single window's frame (first
    /// window), else cascaded from the active window, else centered.
    private func place(_ w: NSWindow, frame: NSRect?, legacyFrame: Bool) {
        let minSize = Self.minSize
        func fits(_ r: NSRect) -> Bool {
            r.width >= minSize.width && r.height >= minSize.height
                && NSScreen.screens.contains { $0.visibleFrame.intersects(r) }
        }
        if let frame, fits(frame) {
            w.setFrame(frame, display: false)
            return
        }
        if legacyFrame, w.setFrameUsingName(Self.legacyAutosaveName), fits(w.frame) { return }
        w.setContentSize(Self.defaultSize)
        if let ref = (app.activeWindow ?? app.windows.last)?.window, ref.isVisible {
            w.setFrame(NSRect(origin: ref.frame.origin, size: ref.frame.size), display: false)
            w.setFrameTopLeftPoint(NSPoint(x: ref.frame.minX + 24, y: ref.frame.maxY - 24))
            if !fits(w.frame) { w.center() }
        } else {
            w.center()
        }
    }

    private func restore(_ saved: [Saved]) {
        // Saved front to back: open back to front so the frontmost ends up in front.
        for s in saved.reversed() {
            let path = s.notePath.flatMap { FileManager.default.fileExists(atPath: $0) && !$0.contains("/.trash/") ? $0 : nil }
            let doc = path.map { app.store.document(for: URL(fileURLWithPath: $0)) }
            if let doc, app.window(showing: doc) != nil { continue }   // never twice
            // A note keeps its own workspace; a missing note leaves the window on its workspace.
            openWindow(workspaceID: doc?.workspaceID ?? s.workspaceID, document: doc, id: s.id,
                       frame: s.frame.map(NSRectFromString))
        }
    }

    // MARK: Persistence

    private func loadSaved() -> [Saved] {
        guard let d = app.defaults.data(forKey: Self.defaultsKey),
              let s = try? JSONDecoder().decode([Saved].self, from: d) else { return [] }
        return s
    }

    /// Coalesces changes (selection, workspace, frame) into one save on the next turn.
    func saveSoon() {
        guard !saveScheduled, !terminating else { return }
        saveScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            saveScheduled = false
            save()
        }
    }

    func save() {
        // Launched at login and no window opened yet: keep what was saved.
        if pendingRestore != nil, app.windows.isEmpty { return }
        let order = NSApp.orderedWindows
        let sorted = app.windows.sorted { a, b in
            (a.window.flatMap { order.firstIndex(of: $0) } ?? .max) < (b.window.flatMap { order.firstIndex(of: $0) } ?? .max)
        }
        let saved = sorted.map { w in
            Saved(id: w.id, workspaceID: w.currentWorkspaceID, notePath: w.selectedDocument?.url.path,
                  frame: w.window.map { NSStringFromRect($0.frame) })
        }
        if let d = try? JSONEncoder().encode(saved) { app.defaults.set(d, forKey: Self.defaultsKey) }
    }

    /// Quit: save the open windows as they are (closing them during termination doesn't count).
    func saveForTermination() {
        save()
        terminating = true
    }

    // MARK: NSWindowDelegate

    func windowDidBecomeMain(_ notification: Notification) {
        guard let wm = app.windowModel(for: notification.object as? NSWindow) else { return }
        app.activeWindow = wm
        app.focusedColumns = wm.columns
        saveSoon()
    }

    func windowDidBecomeKey(_ notification: Notification) { windowDidBecomeMain(notification) }

    func windowDidMove(_ notification: Notification) { saveSoon() }
    func windowDidEndLiveResize(_ notification: Notification) { saveSoon() }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, let wm = app.windowModel(for: w) else { return }
        if let d = wm.selectedDocument { app.store.flush(d) }
        if terminating { return }
        app.windows.removeAll { $0 === wm }
        if app.activeWindow === wm {
            // The next main window in front order takes over the menu commands.
            app.activeWindow = NSApp.orderedWindows.lazy.compactMap { [app] in app.windowModel(for: $0) }.first ?? app.windows.last
        }
        if app.focusedColumns === wm.columns { app.focusedColumns = app.activeWindow?.columns ?? ColumnCommandState() }
        save()
        // Break the window → hosting view → model cycle once AppKit is done with the window.
        DispatchQueue.main.async { w.contentViewController = nil }
        didCloseWindow()
    }
}
