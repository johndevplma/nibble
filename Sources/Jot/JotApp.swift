import AppKit
import JotCore
import SwiftUI

@main
struct JotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Settings {
            SettingsView(fonts: delegate.model.fonts)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Main Window") { delegate.showMainWindow() }
                    .keyboardShortcut("0", modifiers: [.command])
            }
            // No underline / rich-text font menu: only the three inline styles.
            CommandGroup(replacing: .textFormatting) {
                Button("Bold") { NSApp.sendAction(#selector(NoteTextViewActions.toggleBoldface(_:)), to: nil, from: nil) }
                    .keyboardShortcut("b")
                Button("Italic") { NSApp.sendAction(#selector(NoteTextViewActions.toggleItalics(_:)), to: nil, from: nil) }
                    .keyboardShortcut("i")
                Button("Strikethrough") { NSApp.sendAction(#selector(NoteTextViewActions.toggleStrikethrough(_:)), to: nil, from: nil) }
                    .keyboardShortcut("x", modifiers: [.command, .shift])
            }
        }
    }
}

/// Selector names implemented by NoteTextView (declared here for #selector).
@objc protocol NoteTextViewActions {
    func toggleBoldface(_ sender: Any?)
    func toggleItalics(_ sender: Any?)
    func toggleStrikethrough(_ sender: Any?)
}
