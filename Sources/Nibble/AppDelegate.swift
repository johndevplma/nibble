import AppKit
import NibbleCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    private var statusController: StatusItemController?
    private var keyMonitor: Any?
    /// The last main window closed while Nibble was the active app: go menu-bar only once it isn't.
    private var accessoryPending = false

    override init() {
        // NIBBLE_DEFAULTS_SUITE lets test runs use a throwaway preferences domain.
        let suite = ProcessInfo.processInfo.environment["NIBBLE_DEFAULTS_SUITE"]
        let defaults = suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        // Only the real app: test builds (own suite or BUNDLE_ID) must not pick up the user's workspaces.
        if suite == nil, Bundle.main.bundleIdentifier == LegacySettings.currentDomain {
            LegacySettings.importIfNeeded(into: defaults)
        }
        // NIBBLE_SAVE_DELAY (seconds) is a test hook for checking flush-on-quit/close with a long debounce.
        let env = ProcessInfo.processInfo.environment
        let delay = env["NIBBLE_SAVE_DELAY"].flatMap(Double.init).map { Duration.milliseconds(Int($0 * 1000)) } ?? .milliseconds(400)
        model = AppModel(store: NoteStore(defaults: defaults, saveDelay: delay, renameDelay: max(delay, .seconds(1))),
                         settings: AppSettings(defaults: defaults), defaults: defaults)
        super.init()
        model.mainWindows.willShowWindow = { [weak self] in self?.willShowWindow() }
        model.mainWindows.didCloseWindow = { [weak self] in self?.didCloseWindow() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.settings.applyTheme()
        // Test hook: NIBBLE_APPEARANCE=dark|light forces the appearance for this run (not saved).
        switch ProcessInfo.processInfo.environment["NIBBLE_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        // Test hook: NIBBLE_FIXTURE_WORKSPACES=/path/a:/path/b adds fixture workspaces (used for runtime checks).
        if let list = ProcessInfo.processInfo.environment["NIBBLE_FIXTURE_WORKSPACES"] {
            for p in list.split(separator: ":") { model.store.addWorkspace(url: URL(fileURLWithPath: String(p))) }
        }
        statusController = StatusItemController(model: model)
        installKeyMonitor()
        // Opened at login: stay in the menu bar (no window, no Dock icon) unless there's no
        // workspace yet and the first-run window is needed. The saved windows come back with
        // the first window request then; otherwise they are restored now.
        if LoginItem.launchedAtLogin, !model.store.workspaces.isEmpty {
            NSApp.setActivationPolicy(.accessory)
            model.mainWindows.deferRestore()
        } else {
            model.mainWindows.restoreAtLaunch()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    /// Quitting with text that couldn't be saved would lose it: ask first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.store.flushAll()
        let unsaved = model.store.unsavedDocuments
        guard let first = unsaved.first else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = unsaved.count == 1 ? "“\(first.preview.title)” couldn’t be saved." : "\(unsaved.count) notes couldn’t be saved."
        alert.informativeText = [first.saveError, "If you quit now, your latest changes will be lost."].compactMap { $0 }.joined(separator: "\n\n")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.mainWindows.saveForTermination()
        model.store.flushAll()
    }

    func applicationWillResignActive(_ notification: Notification) {
        model.store.flushAll()
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard accessoryPending else { return }
        // Let the newly active app finish taking over the menu bar first; switching in the same
        // moment still makes the menu bar slide. If Nibble is active again by then (popover, window),
        // stay pending and try on the next resign.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.accessoryDelay) { [self] in
            guard accessoryPending, !NSApp.isActive else { return }
            accessoryPending = false
            if !model.mainWindows.anyVisible { NSApp.setActivationPolicy(.accessory) }
        }
    }

    static let accessoryDelay: TimeInterval = 0.6

    // MARK: Main windows + activation policy (Dock icon only while one is open)

    func showMainWindow() { model.showMainWindow() }

    /// A main window is about to be shown.
    private func willShowWindow() {
        statusController?.closePopover()
        accessoryPending = false
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    private func didCloseWindow() {
        // Menu-bar only once the last main window is gone. Not while Nibble is the active app: macOS
        // then pulls the menu bar away and slides it back in (like a full-screen transition) while
        // it hands it to the next app. Once another app is active the switch is invisible, so wait
        // for that (applicationDidResignActive); until then the Dock icon and menus stay.
        DispatchQueue.main.async { [self] in
            guard !model.mainWindows.anyVisible else { return }
            if NSApp.isActive { accessoryPending = true } else { NSApp.setActivationPolicy(.accessory) }
        }
    }

    // MARK: ⌘1–⌘9 workspace switching (main windows and popover, each its own)

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            guard mods == .command, let ch = event.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n) else { return event }
            // Each surface switches only its own workspace.
            if let w = self.model.windowModel(for: event.window) {
                w.selectWorkspace(atIndex: n - 1)
                return nil
            }
            guard self.statusController?.owns(event.window) == true else { return event }
            self.model.popover.selectWorkspace(atIndex: n - 1)
            return nil
        }
    }
}
