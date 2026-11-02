import AppKit
import JotCore
import JotEditor
import Observation
import SwiftUI

/// App-wide state shared by the main window and the popover. Everything goes through `store`.
@MainActor @Observable
final class AppModel {
    let store: NoteStore
    let settings: AppSettings
    let loginItem = LoginItem()

    /// Note open in the main window (identity survives renames; `url` updates).
    var selectedDocument: NoteDocument?
    var showingTrash = false
    var searchText = ""

    // MARK: Main window
    /// What the note list shows (sidebar selection when `showingTrash` is false).
    var listScope: NoteScope = .allNotes
    /// Sidebar and note list hidden; only the editor.
    var focusMode = false
    /// Main-window actions (shared with the menu commands).
    let mainActions = MainActions()

    /// Set by the app delegate; opens/focuses the main window.
    @ObservationIgnored var showMainWindow: () -> Void = {}

    init(store: NoteStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    /// The current workspace's accent; recolors window and popover when the workspace changes.
    var accent: WorkspaceAccent { store.currentWorkspace?.resolvedAccent ?? .ember }
    var accentColor: Color { accent.color }

    /// Editor theme for the main window (readable measure) or the popover (full width).
    func editorTheme(compact: Bool) -> EditorTheme {
        EditorTheme(font: settings.font, colors: Brand.editorColors(accent: accent),
                    maxTextWidth: compact ? 0 : CGFloat(settings.editorWidth),
                    titleScale: CGFloat(settings.titleSize.scale),
                    indentSpaces: settings.tabSize)
    }

    /// Opens a note in the main window editor.
    func open(_ url: URL) {
        showingTrash = false
        selectedDocument = store.document(for: url)
    }

    /// The popover leaves a note (back, close, workspace switch): flush it, and drop an empty
    /// New Note nobody typed in, unless the main window is showing it.
    func leavePopoverNote(_ doc: NoteDocument) {
        store.flush(doc)
        if selectedDocument !== doc { store.discardIfUntouched(doc) }
    }

    func openInMainWindow(_ url: URL?) {
        if let url { open(url) }
        showMainWindow()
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

    static let systemFamily = "System"
    /// Apple's system serif (New York) and monospace (SF Mono). System fonts aren't listed among
    /// the installed families, so they get their own picker entries.
    static let systemSerifFamily = "System Serif"
    static let systemMonoFamily = "System Mono"
    static let systemFamilies = [systemFamily, systemSerifFamily, systemMonoFamily]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        family = defaults.string(forKey: "fontFamily") ?? Self.systemFamily
        let s = defaults.double(forKey: "fontSize")
        size = s > 0 ? s : 15
        editorWidth = EditorWidth.load(from: defaults)
        theme = ThemePreference.load(from: defaults)
        titleSize = TitleSize.load(from: defaults)
        tabSize = TabSize.load(from: defaults)
        noteSort = NoteSort.load(from: defaults)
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
