import Foundation
import Testing
@testable import NibbleCore

@MainActor
struct StoreRenameTests {
    /// 2026-12-19 14:32:05 local time.
    static let fixedDate = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 14, minute: 32, second: 5))!

    /// A fixture whose new prefixes are `20261219-143205-<ids…>`.
    static func fixture(ids: [String] = ["7f3a", "0b1c", "9d2e", "4e5f"]) -> Fixture {
        let f = Fixture()
        var queue = ids
        f.store.now = { fixedDate }
        f.store.makeNoteID = { queue.isEmpty ? "ffff" : queue.removeFirst() }
        return f
    }

    @Test func renameOnTitleChangeKeepsPrefixContentURLAndMetadata() throws {
        let f = Self.fixture()
        let u = try f.store.createNote(inFolder: f.root, text: "Old\nbody")
        #expect(u.lastPathComponent == "20261219-143205-7f3a Old.md")
        let doc = f.store.document(for: u)
        f.store.setCollapsedLines([CollapsedLine(line: 1, text: "body")], for: u)
        f.store.setPinned(true, for: u)
        doc.setText("New title\nbody", from: nil)
        f.store.flush(doc)
        #expect(doc.url.lastPathComponent == "20261219-143205-7f3a New title.md")   // only the title part changed
        #expect(f.read(doc.url) == "New title\nbody")
        #expect(!f.exists("20261219-143205-7f3a Old.md"))
        #expect(f.store.collapsedLines(for: doc.url) == [CollapsedLine(line: 1, text: "body")])
        #expect(f.store.isPinned(doc.url))
        #expect(f.store.document(for: doc.url) === doc)
        // Clearing the first line falls back to "Untitled", still with the same prefix.
        doc.setText("\nbody", from: nil); f.store.flush(doc)
        #expect(doc.url.lastPathComponent == "20261219-143205-7f3a Untitled.md")
    }

    @Test func sameTitlesGetNoSuffixes() throws {
        let f = Self.fixture()
        _ = f.write("Same.md", "Same")
        let a = try f.store.createNote(inFolder: f.root, text: "Same")
        let b = try f.store.createNote(inFolder: f.root, text: "Same")
        #expect(a.lastPathComponent == "20261219-143205-7f3a Same.md")
        #expect(b.lastPathComponent == "20261219-143205-0b1c Same.md")
        let d = f.store.document(for: try f.store.createNote(inFolder: f.root, text: "Other"))
        d.setText("Same\nx", from: nil); f.store.flush(d)
        #expect(d.url.lastPathComponent == "20261219-143205-9d2e Same.md")
        #expect(f.names().filter { !$0.hasPrefix(".") }.count == 4)
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["Same", "Same", "Same", "Same"])
    }

    @Test func realPrefixCollisionFallsBackToNumberedName() throws {
        let f = Self.fixture(ids: ["aaaa", "aaaa"])
        let a = try f.store.createNote(inFolder: f.root, text: "Same")
        let b = try f.store.createNote(inFolder: f.root, text: "Same")
        #expect(a.lastPathComponent == "20261219-143205-aaaa Same.md")
        #expect(b.lastPathComponent == "20261219-143205-aaaa Same 2.md")
        // No churn: the numbered note stays put while its title is unchanged.
        let d = f.store.document(for: b)
        d.setText("Same\nmore", from: nil); f.store.flush(d)
        #expect(d.url.path == b.path)
    }

    @Test func oldNoteKeepsNameUntilItsTitleChanges() throws {
        let f = Self.fixture()
        // Named after its first line: opening and editing the body keep the name.
        let g = f.write("Groceries.md", "Groceries")
        let gd = f.store.document(for: g)
        gd.setText("Groceries\n- milk", from: nil); f.store.flush(gd)
        #expect(gd.url.path == g.path && f.read(g) == "Groceries\n- milk")
        // Old " 2" dedup names stay too, whether or not the unnumbered one still exists.
        _ = f.write("T.md", "T")
        let t2 = f.write("T 2.md", "T")
        let td = f.store.document(for: t2)
        td.setText("T\nmore", from: nil); f.store.flush(td)
        #expect(td.url.lastPathComponent == "T 2.md")
        let u3 = f.write("U 3.md", "U")
        let ud = f.store.document(for: u3)
        ud.setText("U\nmore", from: nil); f.store.flush(ud)
        #expect(ud.url.lastPathComponent == "U 3.md")
        // Name unrelated to the first line (added from outside): body edits keep it.
        let m = f.write("meeting-notes.md", "Meeting notes\nagenda")
        let md = f.store.document(for: m)
        md.setText("Meeting notes\nagenda\n- item", from: nil); f.store.flush(md)
        #expect(md.url.lastPathComponent == "meeting-notes.md")
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).first { $0.url.path == m.path }?.title == "Meeting notes")
        // Never opened: untouched.
        #expect(f.exists("T.md"))
    }

    @Test func oldNoteAdoptsPrefixOnTitleChange() throws {
        let f = Self.fixture()
        let u = f.write("Groceries.md", "Groceries\n- milk")
        let created = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2025, month: 3, day: 4, hour: 5, minute: 6, second: 7))!
        try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: u.path)
        f.store.setCollapsedLines([CollapsedLine(line: 1, text: "- milk")], for: u)
        f.store.setPinned(true, for: u)
        let d = f.store.document(for: u)
        d.setText("Shopping\n- milk", from: nil); f.store.flush(d)
        // The file's creation date, a new ID, then the new title.
        #expect(d.url.lastPathComponent == "20250304-050607-7f3a Shopping.md")
        #expect(!f.exists("Groceries.md"))
        #expect(f.read(d.url) == "Shopping\n- milk")
        #expect(f.store.isPinned(d.url))
        #expect(f.store.collapsedLines(for: d.url) == [CollapsedLine(line: 1, text: "- milk")])
        // From here on it behaves like any prefixed note.
        d.setText("Errands\n- milk", from: nil); f.store.flush(d)
        #expect(d.url.lastPathComponent == "20250304-050607-7f3a Errands.md")
    }

    @Test func externalNameAdoptsPrefixWhenFirstLineChanges() throws {
        let f = Self.fixture()
        let u = f.write("2024 plans.md", "# Plans\nbody")
        #expect(!NoteFileName.isPrefixed("2024 plans"))
        let d = f.store.document(for: u)
        d.setText("# Plans for 2025\nbody", from: nil); f.store.flush(d)
        let parts = NoteFileName.parse(d.url.deletingPathExtension().lastPathComponent)
        #expect(parts.prefix?.hasSuffix("-7f3a") == true && parts.title == "Plans for 2025")
    }

    @Test func caseOnlyRename() throws {
        let f = Self.fixture()
        let d = f.store.document(for: try f.store.createNote(inFolder: f.root, text: "hello"))
        d.setText("Hello", from: nil); f.store.flush(d)
        #expect(d.url.lastPathComponent == "20261219-143205-7f3a Hello.md")
        #expect(f.names().filter { !$0.hasPrefix(".") } == ["20261219-143205-7f3a Hello.md"])
        #expect(f.read(d.url) == "Hello")
        // An old note whose first line changes only in case adopts the prefix like any title change.
        let b = f.write("bye.md", "bye")
        let born = try #require(try b.resourceValues(forKeys: [.creationDateKey]).creationDate)
        let o = f.store.document(for: b)
        o.setText("Bye", from: nil); f.store.flush(o)
        #expect(o.url.lastPathComponent == NoteFileName.baseName(date: born, id: "0b1c", title: "Bye") + ".md")
    }

    @Test func foldersKeepReadableNames() throws {
        let f = Self.fixture()
        let p = try f.store.createFolder(inFolder: f.root, name: "Projects")
        #expect(p.lastPathComponent == "Projects")
        let r = try f.store.renameFolder(p, to: "Plans")
        #expect(r.lastPathComponent == "Plans")
        let n = try f.store.createNote(inFolder: r, text: "Inside")
        #expect(n.lastPathComponent == "20261219-143205-7f3a Inside.md")
        #expect(n.deletingLastPathComponent().lastPathComponent == "Plans")
    }

    @Test func moveKeepsPrefixedName() throws {
        let f = Self.fixture()
        let n = try f.store.createNote(inFolder: f.root, text: "N")
        let dest = try f.store.createFolder(inFolder: f.root, name: "Dest")
        let moved = try f.store.move(n, toFolder: dest)
        #expect(moved.lastPathComponent == "20261219-143205-7f3a N.md")
    }

    @Test func moveFolderUpdatesOpenDocsAndMetadata() throws {
        let f = Fixture()
        let n = f.write("A/n.md", "n")
        _ = try f.store.createFolder(inFolder: f.root, name: "B")
        let d = f.store.document(for: n)
        f.store.setCollapsedLines([CollapsedLine(line: 0, text: "n")], for: n)
        let moved = try f.store.move(f.root.appendingPathComponent("A"), toFolder: f.root.appendingPathComponent("B"))
        #expect(d.url.path == moved.appendingPathComponent("n.md").path)
        #expect(f.store.collapsedLines(for: d.url).count == 1)
        let r = try f.store.renameFolder(moved, to: "C")
        #expect(r.lastPathComponent == "C")
        #expect(f.read(d.url) == "n")
    }
}
