import Foundation
import Testing
@testable import JotCore

@MainActor @Suite struct AccentAssignmentTests {
    @Test func nextPicksFirstUnusedThenWrapsAround() {
        #expect(WorkspaceAccent.next(after: []) == .ember)
        #expect(WorkspaceAccent.next(after: [.ember, .forest]) == .blue)
        let all = WorkspaceAccent.allCases
        #expect(WorkspaceAccent.next(after: all) == .ember)                 // all used once → wrap
        #expect(WorkspaceAccent.next(after: all + [.ember]) == .blue)       // least used next
        #expect(WorkspaceAccent.next(after: all + all) == .ember)
    }

    @Test func newWorkspacesGetNextUnusedColors() {
        let f = Fixture()
        #expect(f.ws.accent == .ember)
        var made: [WorkspaceAccent?] = []
        for i in 0..<9 {
            let u = f.root.deletingLastPathComponent().appendingPathComponent("JotAccent-\(UUID().uuidString)-\(i)")
            try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            made.append(f.store.addWorkspace(url: u).accent)
        }
        #expect(made == [.blue, .forest, .plum, .graphite, .rose, .teal, .ochre, .midnight, .ember])
    }

    @Test func accentPersistsAndIsNotWrittenIntoTheFolder() {
        let f = Fixture()
        f.store.setAccent(.plum, forWorkspace: f.ws.id)
        let reloaded = NoteStore(defaults: f.defaults, watchFileSystem: false)
        #expect(reloaded.workspaces.first?.accent == .plum)
        // Nothing about the accent lands in the workspace folder.
        #expect(f.names().isEmpty)
    }

    @Test func decodesOldWorkspacesWithoutAccentAndAssignsColors() throws {
        let suite = "JotAccentTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        let a = UUID(), b = UUID(), c = UUID()
        // Exactly the shape the previous version saved: id + url only (one with a stale value).
        let json = """
        [{"id":"\(a)","url":"file:///tmp/jot-old-a/"},{"id":"\(b)","url":"file:///tmp/jot-old-b/","accent":"forest"},
         {"id":"\(c)","url":"file:///tmp/jot-old-c/","accent":"chartreuse"}]
        """
        d.set(Data(json.utf8), forKey: "jot.workspaces")
        let store = NoteStore(defaults: d, watchFileSystem: false)
        #expect(store.workspaces.map(\.id) == [a, b, c])
        #expect(store.workspaces.map(\.accent) == [.ember, .forest, .blue])
        // Assigned colors are written back.
        let again = NoteStore(defaults: d, watchFileSystem: false)
        #expect(again.workspaces.map(\.accent) == [.ember, .forest, .blue])
        d.removePersistentDomain(forName: suite)
    }

    @Test func assetNames() {
        #expect(WorkspaceAccent.ember.assetName == "AccentEmber")
        #expect(WorkspaceAccent.allCases.count == Set(WorkspaceAccent.allCases.map(\.displayName)).count)
    }
}

@Suite struct TitleSizeTests {
    @Test func loadSaveAndDefault() {
        let suite = "JotTitleTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        #expect(TitleSize.load(from: d) == .medium)
        TitleSize.small.save(to: d)
        #expect(TitleSize.load(from: d) == .small)
        d.set("huge", forKey: TitleSize.defaultsKey)
        #expect(TitleSize.load(from: d) == .medium)
        #expect(TitleSize.allCases.map(\.scale) == [1.3, 1.5, 1.7])
        d.removePersistentDomain(forName: suite)
    }
}

@Suite struct ThemePreferenceTests {
    @Test func loadSaveAndDefaults() {
        let suite = "JotThemeTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        #expect(ThemePreference.load(from: d) == .auto)
        ThemePreference.dark.save(to: d)
        #expect(ThemePreference.load(from: d) == .dark)
        d.set("sepia", forKey: ThemePreference.defaultsKey)
        #expect(ThemePreference.load(from: d) == .auto)
        #expect(EditorWidth.load(from: d) == EditorWidth.standard)
        d.set(5000.0, forKey: EditorWidth.defaultsKey)
        #expect(EditorWidth.load(from: d) == EditorWidth.range.upperBound)
        d.removePersistentDomain(forName: suite)
    }
}

@MainActor @Suite struct PopoverNewNoteTests {
    @Test func createsInRootAndFlushesWithTitleRename() throws {
        let f = Fixture()
        _ = f.write("Projects/Plan.md", "Plan")
        let doc = try f.store.newNoteDocument(inWorkspace: f.ws.id)
        #expect(doc.url.deletingLastPathComponent().path == f.root.path)
        #expect(doc.url.lastPathComponent == "Untitled.md")
        #expect(f.store.trees[f.ws.id]?.contains { $0.url.path == doc.url.path } == true)
        #expect(doc === f.store.document(for: doc.url))      // the one shared NoteDocument
        doc.setText("Groceries\n- milk", from: nil)
        f.store.flush(doc)                                     // popover close / back
        #expect(doc.url.lastPathComponent == "Groceries.md")
        #expect(f.read(doc.url) == "Groceries\n- milk")
        #expect(!f.exists("Untitled.md"))
    }

    @Test func secondNewNoteGetsUniqueName() throws {
        let f = Fixture()
        let a = try f.store.newNoteDocument(inWorkspace: f.ws.id)
        let b = try f.store.newNoteDocument(inWorkspace: f.ws.id)
        #expect(a.url != b.url)
        #expect(b.url.lastPathComponent == "Untitled 2.md")
    }
}

@MainActor @Suite struct DiscardNewNoteTests {
    @Test func untouchedNewNoteIsRemovedTypedOneStays() throws {
        let f = Fixture()
        let empty = try f.store.newNoteDocument(inWorkspace: f.ws.id)
        #expect(f.store.discardIfUntouched(empty))
        #expect(!FileManager.default.fileExists(atPath: empty.url.path))
        #expect(f.store.trees[f.ws.id]?.isEmpty == true)

        let typed = try f.store.newNoteDocument(inWorkspace: f.ws.id)
        typed.setText("Kept", from: nil)
        f.store.flush(typed)
        #expect(!f.store.discardIfUntouched(typed))
        #expect(f.read(typed.url) == "Kept")
    }

    @Test func neverRemovesOtherNotes() {
        let f = Fixture()
        let u = f.write("Empty.md", "")
        #expect(!f.store.discardIfUntouched(f.store.document(for: u)))
        #expect(f.exists("Empty.md"))
    }
}
