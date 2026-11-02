import AppKit
import JotCore
import SwiftUI

@main
struct JotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Settings {
            SettingsView(model: delegate.model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                MainWindowFileCommands(model: delegate.model, showMainWindow: delegate.showMainWindow)
            }
            CommandGroup(after: .sidebar) {
                FocusModeCommand(model: delegate.model, showMainWindow: delegate.showMainWindow)
                Menu("Sort Notes By") { NoteSortMenuItems(settings: delegate.model.settings) }
            }
            // Edit: ⌘V pastes with formatting (rich text → Markdown); ⇧⌘V pastes values only.
            // (The system "Paste and Match Style" ⌥⇧⌘V stays as an alias of the plain paste.)
            CommandGroup(after: .pasteboard) {
                Button("Paste as Plain Text") { NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil) }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            // No underline / rich-text font menu: only the three inline styles.
            CommandGroup(replacing: .textFormatting) {
                Button("Bold") { NSApp.sendAction(#selector(NoteTextViewActions.toggleBoldface(_:)), to: nil, from: nil) }
                    .keyboardShortcut("b")
                Button("Italic") { NSApp.sendAction(#selector(NoteTextViewActions.toggleItalics(_:)), to: nil, from: nil) }
                    .keyboardShortcut("i")
                Button("Strikethrough") { NSApp.sendAction(#selector(NoteTextViewActions.toggleStrikethrough(_:)), to: nil, from: nil) }
                    .keyboardShortcut("x", modifiers: [.command, .shift])
                Button("Link") { NSApp.sendAction(#selector(NoteTextViewActions.insertLink(_:)), to: nil, from: nil) }
                    .keyboardShortcut("k")
                Button("Checkbox") { NSApp.sendAction(#selector(NoteTextViewActions.toggleCheckboxLine(_:)), to: nil, from: nil) }
                    .keyboardShortcut("l")
                Divider()
                Button("Code Block") { NSApp.sendAction(#selector(NoteTextViewActions.insertCodeBlock(_:)), to: nil, from: nil) }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                Button("Quote") { NSApp.sendAction(#selector(NoteTextViewActions.toggleQuote(_:)), to: nil, from: nil) }
                    .keyboardShortcut("'", modifiers: [.command])
                Button("Copy Block") { NSApp.sendAction(#selector(NoteTextViewActions.copyBlock(_:)), to: nil, from: nil) }
                    .keyboardShortcut("c", modifiers: [.command, .option, .shift])
            }
        }
    }
}

/// File menu: New Note, New Folder, Open Main Window. (Views, so they observe the model.)
struct MainWindowFileCommands: View {
    let model: AppModel
    let showMainWindow: () -> Void

    var body: some View {
        let noWorkspace = model.store.currentWorkspace == nil
        Button("New Note") { showMainWindow(); model.mainActions.newNote(model) }
            .keyboardShortcut("n", modifiers: [.command])
            .disabled(noWorkspace)
        Button("New Folder") { showMainWindow(); model.mainActions.newFolder(model) }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(noWorkspace)
        Divider()
        Button("Open Main Window", action: showMainWindow)
            .keyboardShortcut("0", modifiers: [.command])
    }
}

/// View menu: Enter/Exit Focus Mode (⌃⌘F).
struct FocusModeCommand: View {
    let model: AppModel
    let showMainWindow: () -> Void

    var body: some View {
        Button(model.focusMode ? "Exit Focus Mode" : "Enter Focus Mode") {
            showMainWindow()
            model.mainActions.toggleFocusMode(model)
        }
        .keyboardShortcut("f", modifiers: [.command, .control])
        .disabled(model.store.workspaces.isEmpty)
    }
}

/// Selector names implemented by NoteTextView (declared here for #selector).
@objc protocol NoteTextViewActions {
    func toggleBoldface(_ sender: Any?)
    func toggleItalics(_ sender: Any?)
    func toggleStrikethrough(_ sender: Any?)
    func insertCodeBlock(_ sender: Any?)
    func toggleQuote(_ sender: Any?)
    func copyBlock(_ sender: Any?)
    func insertLink(_ sender: Any?)
    func toggleCheckboxLine(_ sender: Any?)
}
