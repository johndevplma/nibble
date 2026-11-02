import Foundation
import Testing
@testable import JotCore

@MainActor
struct StoreRenameTests {
    @Test func renameOnTitleChangeKeepsContentURLAndMetadata() throws {
        let f = Fixture()
        let u = try f.store.createNote(inFolder: f.root, text: "Old\nbody")
        #expect(u.lastPathComponent == "Old.md")
        let doc = f.store.document(for: u)
        f.store.setCollapsedLines([CollapsedLine(line: 1, text: "body")], for: u)
        doc.setText("New title\nbody", from: nil)
        f.store.flush(doc)
        #expect(doc.url.lastPathComponent == "New title.md")
        #expect(f.read(doc.url) == "New title\nbody")
        #expect(!f.exists("Old.md"))
        #expect(f.store.collapsedLines(for: doc.url) == [CollapsedLine(line: 1, text: "body")])
        #expect(f.store.document(for: doc.url) === doc)
    }

    @Test func clashesGetSuffixes() throws {
        let f = Fixture()
        _ = f.write("Same.md", "Same")
        let a = try f.store.createNote(inFolder: f.root, text: "Same")
        let b = try f.store.createNote(inFolder: f.root, text: "Same")
        #expect(a.lastPathComponent == "Same 2.md")
        #expect(b.lastPathComponent == "Same 3.md")
        let d = f.store.document(for: f.write("Other.md", "Other"))
        d.setText("Same\nx", from: nil); f.store.flush(d)
        #expect(d.url.lastPathComponent == "Same 4.md")
    }

    @Test func noRenameWhenTitleUnchanged() throws {
        let f = Fixture()
        _ = f.write("T.md", "T")
        let u = f.write("T 2.md", "T")
        let d = f.store.document(for: u)
        d.setText("T\nmore", from: nil); f.store.flush(d)
        #expect(d.url.lastPathComponent == "T 2.md")
        #expect(f.read(u) == "T\nmore")
        let v = f.write("Plain.md", "Plain")
        let e = f.store.document(for: v)
        e.setText("Plain\nedit", from: nil); f.store.flush(e)
        #expect(e.url.path == v.path)
    }

    @Test func caseOnlyRename() throws {
        let f = Fixture()
        let d = f.store.document(for: f.write("hello.md", "hello"))
        d.setText("Hello", from: nil); f.store.flush(d)
        #expect(d.url.lastPathComponent == "Hello.md")
        #expect(f.names().contains("Hello.md"))
        #expect(!f.names().contains("hello.md"))
        #expect(f.read(d.url) == "Hello")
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
