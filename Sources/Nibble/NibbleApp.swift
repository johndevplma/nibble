import AppKit
import NibbleCore
import SwiftUI

@main
struct NibbleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Settings {
            SettingsView(model: delegate.model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                MainWindowFileCommands(model: delegate.model)
            }
            CommandGroup(after: .sidebar) {
                FocusModeCommand(model: delegate.model)
                Menu("Sort Notes By") { NoteSortMenuItems(settings: delegate.model.settings) }
            }
            // Edit: ⌘V pastes with formatting (rich text → Markdown); “Paste as Plain Text” pastes values only.
            // (The system "Paste and Match Style" ⌥⇧⌘V stays as an alias of the plain paste.)
            CommandGroup(after: .pasteboard) {
                CommandButton(.pastePlain, delegate.model.settings, sends: #selector(NSTextView.pasteAsPlainText(_:)))
            }
            // No underline / rich-text font menu: only the three inline styles.
            CommandGroup(replacing: .textFormatting) {
                CommandButton(.bold, delegate.model.settings, sends: #selector(NoteTextViewActions.toggleBoldface(_:)))
                CommandButton(.italic, delegate.model.settings, sends: #selector(NoteTextViewActions.toggleItalics(_:)))
                CommandButton(.strikethrough, delegate.model.settings, sends: #selector(NoteTextViewActions.toggleStrikethrough(_:)))
                CommandButton(.link, delegate.model.settings, sends: #selector(NoteTextViewActions.insertLink(_:)))
                CommandButton(.checkbox, delegate.model.settings, sends: #selector(NoteTextViewActions.toggleCheckboxLine(_:)))
                Divider()
                CommandButton(.codeBlock, delegate.model.settings, sends: #selector(NoteTextViewActions.insertCodeBlock(_:)))
                CommandButton(.quote, delegate.model.settings, sends: #selector(NoteTextViewActions.toggleQuote(_:)))
                CommandButton(.copyBlock, delegate.model.settings, sends: #selector(NoteTextViewActions.copyBlock(_:)))
                Divider()
                ColumnCommands(app: delegate.model)
            }
        }
    }
}

/// File menu: New Note, New Folder (in the active main window, opening one if needed),
/// New Window, Open Main Window. (Views, so they observe the model.)
struct MainWindowFileCommands: View {
    let model: AppModel

    var body: some View {
        let noWorkspace = model.store.workspaces.isEmpty
        CommandButton(.newNote, model.settings) { model.withActiveWindow { $0.mainActions.newNote($0) } }
            .disabled(noWorkspace)
        CommandButton(.newFolder, model.settings) { model.withActiveWindow { $0.mainActions.newFolder($0) } }
            .disabled(noWorkspace)
        Divider()
        CommandButton(.newWindow, model.settings) { model.newWindow() }
        CommandButton(.openMainWindow, model.settings) { model.showMainWindow() }
    }
}

/// View menu: Enter/Exit Focus Mode in the active main window.
struct FocusModeCommand: View {
    let model: AppModel

    var body: some View {
        let window = model.activeWindow
        CommandButton(.focusMode, model.settings, title: window?.focusMode == true ? "Exit Focus Mode" : "Enter Focus Mode") {
            model.withActiveWindow { $0.mainActions.toggleFocusMode($0) }
        }
        .disabled(window == nil || model.store.workspaces.isEmpty)
    }
}

/// Format menu: Add Column (split at the caret), Remove Column, and moving between columns.
/// Sent to the first responder (the focused pane's text view); enabled from the focused host's
/// pane count.
struct ColumnCommands: View {
    let app: AppModel

    var body: some View {
        let state = app.focusedColumns
        let n = state.focusedPaneCount
        CommandButton(.addColumn, app.settings) { if !NSApp.sendAction(#selector(NoteTextViewActions.addColumn(_:)), to: nil, from: nil) { state.perform(.add) } }
            .disabled(n == 0 || n >= NoteColumns.maxPanes)
        CommandButton(.removeColumn, app.settings) { if !NSApp.sendAction(#selector(NoteTextViewActions.removeColumn(_:)), to: nil, from: nil) { state.perform(.remove) } }
            .disabled(n < 2)
        CommandButton(.nextColumn, app.settings) { if !NSApp.sendAction(#selector(NoteTextViewActions.selectNextColumn(_:)), to: nil, from: nil) { state.perform(.next) } }
            .disabled(n < 2)
        CommandButton(.previousColumn, app.settings) { if !NSApp.sendAction(#selector(NoteTextViewActions.selectPreviousColumn(_:)), to: nil, from: nil) { state.perform(.previous) } }
            .disabled(n < 2)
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
    func addColumn(_ sender: Any?)
    func removeColumn(_ sender: Any?)
    func selectNextColumn(_ sender: Any?)
    func selectPreviousColumn(_ sender: Any?)
}
