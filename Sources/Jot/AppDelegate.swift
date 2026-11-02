import AppKit
import JotCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: AppModel
    private var mainWindow: NSWindow?
    private var statusController: StatusItemController?
    private var keyMonitor: Any?
    /// The main window closed while Jot was the active app: go menu-bar only once it isn't.
    private var accessoryPending = false

    override init() {
        // JOT_DEFAULTS_SUITE lets test runs use a throwaway preferences domain.
        let suite = ProcessInfo.processInfo.environment["JOT_DEFAULTS_SUITE"]
        let defaults = suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        // JOT_SAVE_DELAY (seconds) is a test hook for checking flush-on-quit/close with a long debounce.
        let env = ProcessInfo.processInfo.environment
        let delay = env["JOT_SAVE_DELAY"].flatMap(Double.init).map { Duration.milliseconds(Int($0 * 1000)) } ?? .milliseconds(400)
        model = AppModel(store: NoteStore(defaults: defaults, saveDelay: delay, renameDelay: max(delay, .seconds(1))),
                         settings: AppSettings(defaults: defaults))
        super.init()
        model.showMainWindow = { [weak self] in self?.showMainWindow() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.settings.applyTheme()
        // Test hook: JOT_APPEARANCE=dark|light forces the appearance for this run (not saved).
        switch ProcessInfo.processInfo.environment["JOT_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        // Test hook: JOT_FIXTURE_WORKSPACES=/path/a:/path/b adds fixture workspaces (used for runtime checks).
        if let list = ProcessInfo.processInfo.environment["JOT_FIXTURE_WORKSPACES"] {
            for p in list.split(separator: ":") { model.store.addWorkspace(url: URL(fileURLWithPath: String(p))) }
        }
        statusController = StatusItemController(model: model)
        installKeyMonitor()
        // Opened at login: stay in the menu bar (no window, no Dock icon) unless there's no
        // workspace yet and the first-run window is needed.
        if LoginItem.launchedAtLogin, !model.store.workspaces.isEmpty {
            NSApp.setActivationPolicy(.accessory)
        } else {
            showMainWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.store.flushAll()
    }

    func applicationWillResignActive(_ notification: Notification) {
        model.store.flushAll()
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard accessoryPending else { return }
        // Let the newly active app finish taking over the menu bar first; switching in the same
        // moment still makes the menu bar slide. If Jot is active again by then (popover, window),
        // stay pending and try on the next resign.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.accessoryDelay) { [self] in
            guard accessoryPending, !NSApp.isActive else { return }
            accessoryPending = false
            if mainWindow?.isVisible != true { NSApp.setActivationPolicy(.accessory) }
        }
    }

    static let accessoryDelay: TimeInterval = 0.6

    // MARK: Main window + activation policy (Dock icon only while it is open)

    func showMainWindow() {
        if mainWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Jot"
            w.identifier = FocusModeEscape.windowID
            w.toolbarStyle = .unified
            w.titleVisibility = .hidden      // the note title is on the paper; the toolbar stays quiet
            w.tabbingMode = .disallowed
            w.titlebarSeparatorStyle = .automatic
            w.isReleasedWhenClosed = false
            w.delegate = self
            let host = NSHostingController(rootView: MainWindowView(model: model))
            host.sizingOptions = []   // don't shrink the window to SwiftUI's fitting size
            host.sceneBridgingOptions = [.toolbars, .title]
            w.contentViewController = host
            // Three columns: sidebar 180 + list 220 + editor ≥ 320.
            let minSize = NSSize(width: 760, height: 420)
            w.setContentSize(NSSize(width: 1100, height: 700))
            w.contentMinSize = minSize
            if !w.setFrameUsingName("JotMainWindow") || w.frame.width < minSize.width || w.frame.height < minSize.height {
                w.setContentSize(NSSize(width: 1100, height: 700))
                w.center()
            }
            w.setFrameAutosaveName("JotMainWindow")
            mainWindow = w
        }
        statusController?.closePopover()
        accessoryPending = false
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        if let d = model.selectedDocument { model.store.flush(d) }
        // Menu-bar only once the main window is gone. Not while Jot is the active app: macOS then
        // pulls the menu bar away and slides it back in (like a full-screen transition) while it
        // hands it to the next app. Once another app is active the switch is invisible, so wait
        // for that (applicationDidResignActive); until then the Dock icon and menus stay.
        DispatchQueue.main.async { [self] in
            guard mainWindow?.isVisible != true else { return }
            if NSApp.isActive { accessoryPending = true } else { NSApp.setActivationPolicy(.accessory) }
        }
    }

    // MARK: ⌘1–⌘9 workspace switching (main window and popover)

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            guard mods == .command, let ch = event.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n) else { return event }
            let inMain = event.window === self.mainWindow
            let inPopover = self.statusController?.owns(event.window) == true
            guard inMain || inPopover else { return event }
            self.model.store.selectWorkspace(atIndex: n - 1)
            return nil
        }
    }
}
