import AppKit

/// What a multi-pane host (several editors side by side that make up one note) provides to each
/// of its editors. `NoteEditorController.columnHandler` is weak; nil = a plain single editor, and
/// every column command, key and menu item is inert.
@MainActor public protocol EditorColumnHandling: AnyObject {
    /// Format ▸ Add Column (⌥⌘\): enabled state.
    func canAddColumn(_ editor: NoteEditorController) -> Bool
    /// Format ▸ Remove Column: enabled state.
    func canRemoveColumn(_ editor: NoteEditorController) -> Bool
    /// Splits the pane at the caret of `editor`.
    func addColumn(_ editor: NoteEditorController)
    /// Removes the pane of `editor` (joins it into its neighbour).
    func removeColumn(_ editor: NoteEditorController)
    /// ⌃⌥→ (`forward`) / ⌃⌥←: moves the caret to the next / previous column. True = handled.
    func moveToAdjacentColumn(_ editor: NoteEditorController, forward: Bool) -> Bool
    /// Up arrow on the first visible line (`up`) / Down arrow on the last visible line.
    /// True = handled (the editor then does nothing); false = the editor's own behavior follows.
    func moveOut(of editor: NoteEditorController, up: Bool) -> Bool
    /// A user edit replacing `range` with `replacement` was refused because the editor is
    /// `isSingleLine` and `replacement` contains a line break (Return, paste, typing a newline…).
    /// `range` is in the editor's text at the time of the refusal. For Return it is called
    /// synchronously from the key handler (replacement "\n", range = the selection); for every
    /// other path (paste, insertText, drop…) on a later main-queue turn. Never from inside the
    /// refused edit, so the host may edit the editor right away.
    func editor(_ editor: NoteEditorController, wantsLineBreakIn range: NSRange, replacement: String)
    /// The editor's text view became first responder.
    func editorDidBecomeFirstResponder(_ editor: NoteEditorController)
}
