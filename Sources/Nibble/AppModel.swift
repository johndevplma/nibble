import AppKit
import NibbleCore
import NibbleEditor
import Observation
import SwiftUI

/// App-wide state: store, settings, login item, the popover's state and the open main windows.
/// Each surface (popover, every main window) has its own workspace; see `WorkspaceSurface`.
@MainActor @Observable
final class AppModel {
    let store: NoteStore
    let settings: AppSettings
    let loginItem = LoginItem()
    @ObservationIgnored let defaults: UserDefaults

    /// The popover's own workspace and open note.
    @ObservationIgnored private(set) var popover: PopoverState!
    /// Creates, restores and fronts the main windows.
    @ObservationIgnored private(set) var mainWindows: MainWindowController!

    /// Open main windows, in opening order.
    var windows: [WindowModel] = []
    /// The main window that was main most recently; menu commands act on it.
    var activeWindow: WindowModel?
    /// Column state of the surface whose editor last had focus (Format menu column commands).
    var focusedColumns = ColumnCommandState()

    init(store: NoteStore, settings: AppSettings, defaults: UserDefaults = .standard) {
        self.store = store
        self.settings = settings
        self.defaults = defaults
        popover = PopoverState(app: self)
        mainWindows = MainWindowController(app: self)
    }

    /// Accent for app-wide chrome (Settings): the active window's, else the popover's.
    var accentColor: Color { activeWindow?.accentColor ?? popover.accentColor }

    func windowModel(for window: NSWindow?) -> WindowModel? {
        guard let window else { return nil }
        return windows.first { $0.window === window }
    }

    /// The key (else main, else frontmost) main window, checked now; `activeWindow` otherwise.
    var frontmostWindow: WindowModel? {
        windowModel(for: NSApp.keyWindow) ?? windowModel(for: NSApp.mainWindow)
            ?? NSApp.orderedWindows.lazy.compactMap { self.windowModel(for: $0) }.first ?? activeWindow
    }

    /// The main window showing `doc`, if any (a note is open in at most one window).
    func window(showing doc: NoteDocument) -> WindowModel? {
        windows.first { $0.selectedDocument === doc }
    }

    // MARK: Routing

    /// Opens a note: fronts the window that already shows it; else shows it in `from` (unless
    /// `newWindow`); else opens a new window on the note's workspace.
    func openNote(_ url: URL, from: WindowModel?, newWindow: Bool = false) {
        mainWindows.restorePendingIfNeeded()
        let doc = store.document(for: url)
        if let w = window(showing: doc) {
            w.showingTrash = false
            mainWindows.focus(w)
            return
        }
        if let from, !newWindow {
            from.show(doc)
            return
        }
        mainWindows.openWindow(workspaceID: doc.workspaceID, document: doc)
    }

    /// Popover "Open in app": the note's window (or a new one), or any main window.
    func openInMainWindow(_ url: URL?) {
        if let url { openNote(url, from: nil) } else { showMainWindow() }
    }

    /// Fronts the active (or last) main window; restores or creates one if none is open.
    func showMainWindow() { mainWindows.showAny() }

    /// File > New Window: on the frontmost window's workspace (else the popover's).
    func newWindow() {
        mainWindows.restorePendingIfNeeded()
        mainWindows.openWindow(workspaceID: frontmostWindow?.currentWorkspaceID ?? popover.currentWorkspaceID, document: nil)
    }

    /// Menu commands: act on the active main window, opening one first if needed.
    func withActiveWindow(_ body: (WindowModel) -> Void) {
        if let w = frontmostWindow {
            mainWindows.focus(w)
            body(w)
            return
        }
        showMainWindow()
        if let w = activeWindow ?? windows.last { body(w) }
    }

    // MARK: Cross-surface bookkeeping

    /// The popover leaves a note (back, close, workspace switch): flush it, and drop an empty
    /// New Note nobody typed in, unless a main window is showing it.
    func leavePopoverNote(_ doc: NoteDocument) {
        store.flush(doc)
        if window(showing: doc) == nil { store.discardIfUntouched(doc) }
    }

    /// Whether any surface (a main window or the popover) has `doc` open.
    func isOpenAnywhere(_ doc: NoteDocument) -> Bool {
        window(showing: doc) != nil || popover.document === doc
    }

    /// After a trash: close trashed notes in every window (the popover leaves them on its own).
    func closeTrashedNotes(inside trashed: URL) {
        for w in windows {
            if let d = w.selectedDocument, d.url.path.contains("/.trash/") || isPath(d.url.path, inside: trashed.path) {
                w.selectedDocument = nil
            }
        }
    }

    /// Removes a workspace from Nibble. Only the surfaces showing it fall back to another one.
    func removeWorkspace(_ ws: Workspace) {
        for w in windows {
            if let d = w.selectedDocument, isPath(d.url.path, inside: ws.url.path) {
                store.flush(d)
                w.selectedDocument = nil
            }
        }
        if let d = popover.document, isPath(d.url.path, inside: ws.url.path) {
            leavePopoverNote(d)
            popover.document = nil
        }
        store.removeWorkspace(id: ws.id)
    }
}

/// Settings: editor font (family + size), editor width and the global theme. Everything applies live.
@MainActor @Observable
final class AppSettings {
    private let defaults: UserDefaults
    var family: String { didSet { defaults.set(family, forKey: "fontFamily") } }
    var size: Double { didSet { defaults.set(size, forKey: "fontSize") } }
    var editorWidth: Double { didSet { defaults.set(editorWidth, forKey: EditorWidth.defaultsKey) } }
    var theme: ThemePreference { didSet { theme.save(to: defaults); applyTheme() } }
    var titleSize: TitleSize { didSet { titleSize.save(to: defaults) } }
    var tabSize: Int { didSet { defaults.set(tabSize, forKey: TabSize.defaultsKey) } }
    var noteSort: NoteSort { didSet { noteSort.save(to: defaults) } }
    var shortcuts: ShortcutMap { didSet { shortcuts.save(to: defaults); NoteTextView.shortcuts = shortcuts; MenuShortcuts.apply(shortcuts) } }

    /// Ships inside the app (Resources/Fonts), so it needn't be installed.
    static let defaultFamily = "JetBrainsMono Nerd Font"
    static let systemFamily = "System"
    /// Apple's system serif (New York) and monospace (SF Mono). System fonts aren't listed among
    /// the installed families, so they get their own picker entries.
    static let systemSerifFamily = "System Serif"
    static let systemMonoFamily = "System Mono"
    static let systemFamilies = [systemFamily, systemSerifFamily, systemMonoFamily]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        family = defaults.string(forKey: "fontFamily") ?? Self.defaultFamily
        let s = defaults.double(forKey: "fontSize")
        size = s > 0 ? s : 15
        editorWidth = EditorWidth.load(from: defaults)
        theme = ThemePreference.load(from: defaults)
        titleSize = TitleSize.load(from: defaults)
        tabSize = TabSize.load(from: defaults)
        noteSort = NoteSort.load(from: defaults)
        shortcuts = ShortcutMap.load(from: defaults)
        NoteTextView.shortcuts = shortcuts
    }

    /// App-wide: the main window, popover and Settings all inherit NSApp.appearance.
    func applyTheme() { NSApp.appearance = theme.appearance }

    var font: NSFont {
        let sz = CGFloat(min(max(size, 9), 36))
        switch family {
        case Self.systemFamily:
            return .systemFont(ofSize: sz)
        case Self.systemSerifFamily:
            let d = NSFont.systemFont(ofSize: sz).fontDescriptor.withDesign(.serif)
            return d.flatMap { NSFont(descriptor: $0, size: sz) } ?? .systemFont(ofSize: sz)
        case Self.systemMonoFamily:
            return .monospacedSystemFont(ofSize: sz, weight: .regular)
        default:
            return NSFont(name: family, size: sz) ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: sz)
                ?? .systemFont(ofSize: sz)
        }
    }
}
