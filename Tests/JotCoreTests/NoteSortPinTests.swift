import Foundation
import Testing
@testable import JotCore

@MainActor @Suite struct NoteSortPinTests {
    func date(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + s) }
    func stamp(_ u: URL, created: TimeInterval, modified: TimeInterval) {
        try! FileManager.default.setAttributes([.creationDate: date(created), .modificationDate: date(modified)], ofItemAtPath: u.path)
    }

    /// B: created first, edited last. C: created last, edited first. a: in between (lowercase, for title order).
    func fixture() -> Fixture {
        let f = Fixture()
        stamp(f.write("B.md", "B\n"), created: 10, modified: 300)
        stamp(f.write("a.md", "a\n"), created: 20, modified: 200)
        stamp(f.write("Work/C.md", "C\n"), created: 30, modified: 100)
        f.store.refresh(workspaceID: f.ws.id)
        return f
    }

    @Test func sortsByEachFieldBothWays() {
        let f = fixture()
        func titles(_ field: NoteSort.Field, _ asc: Bool) -> [String] {
            f.store.notes(in: .allNotes, workspace: f.ws.id, sort: NoteSort(field: field, ascending: asc)).map(\.title)
        }
        #expect(titles(.edited, false) == ["B", "a", "C"])
        #expect(titles(.edited, true) == ["C", "a", "B"])
        #expect(titles(.created, false) == ["C", "a", "B"])
        #expect(titles(.created, true) == ["B", "a", "C"])
        #expect(titles(.title, true) == ["a", "B", "C"])     // case-insensitive
        #expect(titles(.title, false) == ["C", "B", "a"])
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["B", "a", "C"])   // default: edited, newest first
        #expect(f.store.searchNotes("a", in: f.ws.id, sort: NoteSort(field: .title, ascending: true)).map(\.title) == ["a"])
    }

    @Test func pinnedNotesLeadInSortOrderButNotInSearchOrRecents() {
        let f = fixture()
        f.store.setPinned(true, for: f.root.appendingPathComponent("Work/C.md"))
        f.store.setPinned(true, for: f.root.appendingPathComponent("a.md"))
        let byTitle = NoteSort(field: .title, ascending: false)
        let list = f.store.notes(in: .allNotes, workspace: f.ws.id, sort: byTitle)
        #expect(list.map(\.title) == ["C", "a", "B"])
        #expect(list.map(\.pinned) == [true, true, false])
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["a", "C", "B"])
        #expect(f.store.notes(in: .folder(f.root), workspace: f.ws.id).map(\.title) == ["a", "B"])
        #expect(f.store.recentNotes(in: f.ws.id).map(\.title) == ["B", "a", "C"])
        f.store.setPinned(false, for: f.root.appendingPathComponent("a.md"))
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["C", "B", "a"])
    }

    @Test func pinsPersistAndFollowRenameMoveAndTrash() throws {
        let f = fixture()
        let a = f.root.appendingPathComponent("a.md")
        f.store.setPinned(true, for: a)
        f.store.setCollapsedLines([CollapsedLine(line: 1, text: "x")], for: a)
        f.store.setCollapsedLines([], for: a)                                    // clearing folds keeps the pin
        #expect(f.store.isPinned(a))
        let moved = try f.store.move(a, toFolder: f.root.appendingPathComponent("Work"))
        #expect(f.store.isPinned(moved) && !f.store.isPinned(a))
        try f.store.trash(moved)
        let item = f.store.trashItems(workspaceID: f.ws.id)[0]
        let back = try f.store.restore(item, workspaceID: f.ws.id)
        #expect(f.store.isPinned(back))
        // A fresh store reads the pin back from .jot/state.json.
        let again = NoteStore(defaults: f.defaults, watchFileSystem: false)
        #expect(again.isPinned(back))
        #expect(!again.isPinned(f.root.appendingPathComponent("B.md")))
    }

    @Test func stateWrittenBeforePinsStillLoads() throws {
        let f = Fixture()
        let a = f.write("A.md", "A\n")
        let json = #"{"notes":{"A.md":{"collapsed":[{"line":1,"text":"x"}]}}}"#
        _ = f.write(".jot/state.json", json)
        let s = NoteStore(defaults: f.defaults, watchFileSystem: false)
        #expect(s.collapsedLines(for: a) == [CollapsedLine(line: 1, text: "x")])
        #expect(!s.isPinned(a))
    }

    @Test func savingKeepsTheCreationDate() async throws {
        let f = Fixture()
        let u = f.write("A.md", "A\n")
        stamp(u, created: 0, modified: 0)
        let doc = f.store.document(for: u)
        doc.setText("A\nmore", from: nil)
        f.store.flush(doc)
        #expect(f.read(u) == "A\nmore")
        let created = try u.resourceValues(forKeys: [.creationDateKey]).creationDate
        #expect(created == date(0))
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).first?.created == date(0))
    }

    @Test func sortSettingLoadsAndSaves() {
        let d = UserDefaults(suiteName: "JotSortTests-\(UUID().uuidString)")!
        #expect(NoteSort.load(from: d) == .standard)
        NoteSort(field: .title, ascending: false).save(to: d)
        #expect(NoteSort.load(from: d) == NoteSort(field: .title, ascending: false))
        d.set("bogus", forKey: NoteSort.fieldKey)
        #expect(NoteSort.load(from: d) == .standard)
        #expect(NoteSort.defaultOrder(for: .title).ascending && !NoteSort.defaultOrder(for: .created).ascending)
    }
}
