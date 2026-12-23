import Foundation
import Testing
@testable import NibbleCore

@MainActor
struct StoreSyncTests {
    @Test func twoEditorSync() {
        let f = Fixture()
        let u = f.write("n.md", "n")
        let a = Owner(), b = Owner()
        let d1 = f.store.document(for: u), d2 = f.store.document(for: u)
        #expect(d1 === d2)
        var gotA: [String] = [], gotB: [String] = []
        _ = d1.addObserver(a) { gotA.append($0) }
        let tb = d1.addObserver(b) { gotB.append($0) }
        d1.setText("n\nfrom A", from: a)
        #expect(gotA.isEmpty && gotB == ["n\nfrom A"])
        f.store.flush(d1)
        _ = f.write("n.md", "n\nexternal")
        f.store.checkForExternalChanges(workspaceID: f.ws.id)
        #expect(gotA == ["n\nexternal"] && gotB.last == "n\nexternal" && !d1.isDirty)
        d1.removeObserver(tb)
        d1.setText("n\nagain", from: a)
        #expect(gotB.count == 2)
    }

    @Test func ownWritesIgnoredAndCleanReload() {
        let f = Fixture()
        let u = f.write("n.md", "n")
        let d = f.store.document(for: u)
        d.setText("n\nmine", from: nil); f.store.flush(d)
        var calls = 0
        let o = Owner(); _ = d.addObserver(o) { _ in calls += 1 }
        f.store.checkForExternalChanges(workspaceID: f.ws.id)
        #expect(calls == 0 && d.text == "n\nmine")
        _ = f.write("n.md", "n\ntheirs")
        f.store.checkForExternalChanges(workspaceID: f.ws.id)
        #expect(d.text == "n\ntheirs" && !d.isDirty && calls == 1)
    }

    @Test func dirtyConflictKeepsBothVersions() {
        let f = Fixture()
        let u = f.write("n.md", "n")
        let d = f.store.document(for: u)
        d.setText("n\nmine", from: nil)
        _ = f.write("n.md", "n\ntheirs")
        f.store.checkForExternalChanges(workspaceID: f.ws.id)
        #expect(f.read(u) == "n\nmine" && d.text == "n\nmine" && !d.isDirty)
        // The copy is a new note: its own prefix, then the title part and the conflict marker.
        let copies = f.names().filter { $0.hasSuffix(").md") }
        #expect(copies.count == 1)
        let parts = NoteFileName.parse(String(copies[0].dropLast(3)))
        #expect(parts.prefix != nil && parts.title.hasPrefix("n (conflict "))
        #expect(f.read(f.root.appendingPathComponent(copies[0])) == "n\ntheirs")
    }

    @Test func flushOnCloseAndFlushAll() {
        let f = Fixture()
        let u = f.write("a.md", "a"), v = f.write("b.md", "b")
        let d = f.store.document(for: u), e = f.store.document(for: v)
        d.setText("a\n1", from: nil)
        f.store.closeDocument(d)
        #expect(f.read(u) == "a\n1")
        e.setText("b\n2", from: nil)
        #expect(f.read(v) == "b")
        f.store.flushAll()
        #expect(f.read(v) == "b\n2")
    }

    @Test func debouncedSaveFires() async throws {
        let r = FileManager.default.temporaryDirectory.appendingPathComponent("NibbleDeb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: r, withIntermediateDirectories: true)
        let s = NoteStore(defaults: testDefaults("NibbleDeb"),
                          saveDelay: .milliseconds(20), renameDelay: .milliseconds(40), watchFileSystem: false)
        let ws = s.addWorkspace(url: r)
        let u = ws.url.appendingPathComponent("a.md")
        try "a".write(to: u, atomically: true, encoding: .utf8)
        let d = s.document(for: u)
        d.setText("Renamed\nx", from: nil)
        // Up to 10 s: other tests can keep a busy Mac from running the timers on time.
        for _ in 0..<500 where d.isDirty || d.url.lastPathComponent == "a.md" { try await Task.sleep(for: .milliseconds(20)) }
        #expect(NoteFileName.parse(d.url.deletingPathExtension().lastPathComponent).title == "Renamed")
        #expect((try? String(contentsOf: d.url, encoding: .utf8)) == "Renamed\nx")
    }
}
