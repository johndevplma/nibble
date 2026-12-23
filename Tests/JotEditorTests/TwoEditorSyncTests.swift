import AppKit
import Testing
@testable import JotCore
@testable import JotEditor

/// The same note open in the main-window editor and the popover editor at once,
/// both bound to the single NoteDocument the store hands out.
@MainActor @Suite struct TwoEditorSync {
    let root: URL
    let store: NoteStore
    let noteURL: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("JotSync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Long debounce: anything on disk below got there via an explicit flush.
        store = NoteStore(defaults: UserDefaults(suiteName: "JotSync-\(UUID().uuidString)")!,
                          saveDelay: .seconds(600), renameDelay: .seconds(600), watchFileSystem: false)
        let ws = store.addWorkspace(url: root)
        noteURL = ws.url.appendingPathComponent("Shopping.md")
        try "Shopping\n- [ ] milk\n- eggs".write(to: noteURL, atomically: true, encoding: .utf8)
    }

    func disk(_ doc: NoteDocument? = nil) -> String { (try? String(contentsOf: doc?.url ?? noteURL, encoding: .utf8)) ?? "<missing>" }

    @Test func sameDocumentInstance() {
        #expect(store.document(for: noteURL) === store.document(for: noteURL))
    }

    @Test func editsInOneEditorAppearInTheOther() {
        let doc = store.document(for: noteURL)
        let (main, _) = makeEditor("", doc: doc)
        let (pop, _) = makeEditor("", doc: doc)
        main.caret((main.string as NSString).length)
        main.textView.insertNewline(nil)
        main.type("bread")
        #expect(pop.string == "Shopping\n- [ ] milk\n- eggs\n- bread")
        // And back the other way, with the popover's caret elsewhere.
        pop.caret(9)
        pop.toggleCheckbox(lineAt: 9)
        #expect(main.string == "Shopping\n- [x] milk\n- eggs\n- bread")
        #expect(doc.text == main.string)
    }

    @Test func noStaleOverwriteWhenBothEdit() {
        let doc = store.document(for: noteURL)
        let (main, _) = makeEditor("", doc: doc)
        let (pop, _) = makeEditor("", doc: doc)
        main.caret(8); main.type("!")          // title
        pop.caret((pop.string as NSString).length); pop.type(" and ham")
        main.caret((main.string as NSString).length); main.type(".")
        let expected = "Shopping!\n- [ ] milk\n- eggs and ham."
        #expect(main.string == expected)
        #expect(pop.string == expected)
        store.flush(doc)
        #expect(disk(doc) == expected)
    }

    @Test func flushOnCloseWritesImmediately() {
        let doc = store.document(for: noteURL)
        let (pop, _) = makeEditor("", doc: doc)
        pop.caret((pop.string as NSString).length)
        pop.type(" x")
        #expect(disk() == "Shopping\n- [ ] milk\n- eggs")   // debounce hasn't fired
        store.flush(doc)                                       // what popoverWillClose does
        #expect(disk() == "Shopping\n- [ ] milk\n- eggs x")
    }

    @Test func closeDocumentFlushes() {
        let doc = store.document(for: noteURL)
        let (pop, _) = makeEditor("", doc: doc)
        pop.caret(0); pop.type("My ")
        store.closeDocument(doc)
        #expect(disk(doc) == "My Shopping\n- [ ] milk\n- eggs")
    }

    @Test func externalReloadReachesBothEditors() throws {
        let doc = store.document(for: noteURL)
        let (main, _) = makeEditor("", doc: doc)
        let (pop, _) = makeEditor("", doc: doc)
        try "Shopping\n- [ ] milk\n- eggs\n- tea".write(to: noteURL, atomically: true, encoding: .utf8)
        store.checkForExternalChanges(workspaceID: doc.workspaceID)
        #expect(main.string.hasSuffix("- tea"))
        #expect(pop.string.hasSuffix("- tea"))
        #expect(!doc.isDirty)
    }

    @Test func titleEditInPopoverRenamesFileAndMainEditorFollows() {
        let doc = store.document(for: noteURL)
        let (main, _) = makeEditor("", doc: doc)
        let (pop, _) = makeEditor("", doc: doc)
        pop.caret(8); pop.type(" List")
        store.flush(doc)
        // An old-format note adopts the `<timestamp>-<id> <title>` name when its title changes.
        let base = doc.url.deletingPathExtension().lastPathComponent
        #expect(doc.url.pathExtension == "md")
        #expect(NoteFileName.parse(base) == NoteFileName.Parts(prefix: NoteFileName.parse(base).prefix, title: "Shopping List"))
        #expect(NoteFileName.isPrefixed(base))
        #expect(main.string.hasPrefix("Shopping List\n"))
        #expect(!FileManager.default.fileExists(atPath: noteURL.path))
    }
}
