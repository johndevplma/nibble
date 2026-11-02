import AppKit
import JotCore
import JotEditor
import Observation

/// App-wide state shared by the main window and the popover. Everything goes through `store`.
@MainActor @Observable
final class AppModel {
    let store: NoteStore
    let fonts: FontSettings

    /// Note open in the main window (identity survives renames; `url` updates).
    var selectedDocument: NoteDocument?
    var showingTrash = false
    var searchText = ""

    /// Set by the app delegate; opens/focuses the main window.
    @ObservationIgnored var showMainWindow: () -> Void = {}

    init(store: NoteStore, fonts: FontSettings) {
        self.store = store
        self.fonts = fonts
    }

    /// Opens a note in the main window editor.
    func open(_ url: URL) {
        showingTrash = false
        selectedDocument = store.document(for: url)
    }

    func openInMainWindow(_ url: URL?) {
        if let url { open(url) }
        showMainWindow()
    }
}

/// Settings holds exactly one thing: the editor font (family + size).
@MainActor @Observable
final class FontSettings {
    private let defaults: UserDefaults
    var family: String { didSet { save() } }
    var size: Double { didSet { save() } }

    static let systemFamily = "System"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        family = defaults.string(forKey: "fontFamily") ?? Self.systemFamily
        let s = defaults.double(forKey: "fontSize")
        size = s > 0 ? s : 14
    }

    private func save() {
        defaults.set(family, forKey: "fontFamily")
        defaults.set(size, forKey: "fontSize")
    }

    var font: NSFont {
        let sz = CGFloat(min(max(size, 9), 36))
        if family != Self.systemFamily, let f = NSFont(name: family, size: sz) ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: sz) {
            return f
        }
        return .systemFont(ofSize: sz)
    }

    var theme: EditorTheme { EditorTheme(font: font) }
}
