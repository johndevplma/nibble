import AppKit
import Testing
import NibbleCore
@testable import NibbleEditor

/// A note whose file isn't readable text can be looked at but not typed over.
@MainActor @Suite struct ReadOnlyNoteTests {
    @Test func editorFollowsTheDocument() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NibbleReadOnly-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let u = root.appendingPathComponent("n.md"), bytes = Data([0x43, 0x61, 0x66, 0xE9, 0x0A]) + Data("body".utf8)
        try bytes.write(to: u)
        let store = NoteStore(defaults: testDefaults(), saveDelay: .seconds(600), renameDelay: .seconds(600), watchFileSystem: false)
        let ws = store.addWorkspace(url: root)
        let doc = store.document(for: try #require(store.notes(in: .allNotes, workspace: ws.id).first).url)
        let v = ColumnEditorView(theme: .default, alwaysStacked: false, scrollPastEnd: false)
        v.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        v.bind(doc)
        let e = v.paneEditors[0]
        #expect(!e.textView.isEditable && e.storage.string.contains("body") && !v.canAddColumn(e))
        v.addEmptyPane()
        #expect(v.paneEditors.count == 1)
        store.flushAll()
        #expect(try Data(contentsOf: u) == bytes)

        // Fixed outside: editable. Broken again while open: locked again.
        try "Café\nbody".write(to: u, atomically: true, encoding: .utf8)
        store.checkForExternalChanges(workspaceID: ws.id)
        #expect(v.paneEditors[0].textView.isEditable && v.paneEditors[0].storage.string == "Café\nbody")
        try bytes.write(to: u)
        store.checkForExternalChanges(workspaceID: ws.id)
        #expect(!v.paneEditors[0].textView.isEditable)
    }

    /// Restyling a whole long note starts from clean attributes; what is collapsed must survive it.
    @Test func restylingALongNoteKeepsCollapsedItems() {
        let text = "Title\n- parent\n  - child\n" + String(repeating: "plain **bold** line\n", count: 600)
        let s = MarkdownStyler(theme: .default)
        let storage = NSTextStorage(string: text)
        let all = { NSRange(location: 0, length: storage.length) }
        s.style(storage, lineRange: all(), selection: NSRange(location: 0, length: 0))
        s.collapse(storage, parent: TextLines.lineRange(in: storage.string as NSString, at: 6))
        s.style(storage, lineRange: all(), selection: NSRange(location: 0, length: 0))
        #expect(s.collapsedLines(storage).count == 1 && s.foldedRuns(storage).count == 1)
    }
}
