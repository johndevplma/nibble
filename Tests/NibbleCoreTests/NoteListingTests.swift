import Foundation
import Testing
@testable import NibbleCore

@Suite struct NoteSnippetTests {
    @Test func snippetSkipsTitleBlanksAndMarkers() {
        #expect(NoteListing.snippet(of: "Title\n\n- [ ] buy **milk** now") == "buy milk now")
        #expect(NoteListing.snippet(of: "# Title\n## Plan\nrest") == "Plan")
        #expect(NoteListing.snippet(of: "Only a title") == "")
        #expect(NoteListing.snippet(of: "T\n  1. *one*") == "one")
    }

    @Test func matchesAreCaseAndDiacriticInsensitive() {
        #expect(NoteListing.matches(of: "cafe", in: "Café and CAFE") == [NSRange(location: 0, length: 4), NSRange(location: 9, length: 4)])
        #expect(NoteListing.matches(of: "  ", in: "a b").isEmpty)
    }
}

@MainActor @Suite struct NoteListingStoreTests {
    func date(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + s) }
    func touch(_ u: URL, _ d: Date) { try! FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: u.path) }

    @Test func folderScopeIsDirectChildrenNewestFirst() {
        let f = Fixture()
        let a = f.write("A.md", "A\nfirst"), b = f.write("B.md", "B\nsecond")
        let c = f.write("Work/C.md", "C\n- third")
        touch(a, date(10)); touch(b, date(20)); touch(c, date(30))
        f.store.refresh(workspaceID: f.ws.id)
        let root = f.store.notes(in: .folder(f.root), workspace: f.ws.id)
        #expect(root.map(\.title) == ["B", "A"])
        #expect(root.map(\.snippet) == ["second", "first"])
        let work = f.store.notes(in: .folder(f.root.appendingPathComponent("Work")), workspace: f.ws.id)
        #expect(work.map(\.title) == ["C"])
        #expect(work.first?.folder == "Work")
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["C", "B", "A"])
        #expect(f.store.recentNotes(in: f.ws.id, limit: 2).map(\.title) == ["C", "B"])
        #expect(f.store.notes(in: .folder(f.root.appendingPathComponent("Missing")), workspace: f.ws.id).isEmpty)
    }

    @Test func searchFindsTitlesBodiesAndUnsavedTextWithHighlights() {
        let f = Fixture()
        _ = f.write("Recipes/Pancakes.md", "Pancakes\nflour and **milk**")
        let n = f.write("Notes.md", "Notes\nnothing here")
        _ = f.write("Milk run.md", "Milk run\n")
        f.store.refresh(workspaceID: f.ws.id)
        f.store.document(for: n).setText("Notes\nbuy MILK later", from: nil)
        let r = f.store.searchNotes("milk", in: f.ws.id)
        #expect(Set(r.map(\.title)) == ["Pancakes", "Notes", "Milk run"])
        let p = r.first { $0.title == "Pancakes" }!
        #expect(p.snippet == "flour and milk")
        #expect(p.snippetMatches == [NSRange(location: 10, length: 4)])
        #expect(p.folder == "Recipes")
        let m = r.first { $0.title == "Milk run" }!
        #expect(m.titleMatches == [NSRange(location: 0, length: 4)])
        #expect(f.store.searchNotes("zebra", in: f.ws.id).isEmpty)
        #expect(f.store.searchNotes(" ", in: f.ws.id).isEmpty)
    }
}

@MainActor @Suite struct NoteListingCacheTests {
    @Test func externalEditWithNewDateIsPickedUp() {
        let f = Fixture()
        let u = f.write("A.md", "A\nold")
        try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: u.path)
        f.store.refresh(workspaceID: f.ws.id)
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).first?.snippet == "old")
        try! "A\nnew".write(to: u, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_100)], ofItemAtPath: u.path)
        f.store.refresh(workspaceID: f.ws.id)
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).first?.snippet == "new")
        #expect(f.store.searchNotes("new", in: f.ws.id).count == 1)
    }
}

@MainActor @Suite struct SearchSnippetLeadTests {
    @Test func matchNearLineEndKeepsShortLeadIn() {
        let f = Fixture()
        _ = f.write("Essay.md", "Essay\nA quiet piece about keeping watch over the harbour lights.")
        f.store.refresh(workspaceID: f.ws.id)
        let s = f.store.searchNotes("harbour", in: f.ws.id).first!
        #expect(s.snippet.hasPrefix("…"))
        #expect(s.snippetMatches.first!.location <= 13)   // "…" + 12 characters of lead-in
    }

    @Test func snippetSkipsColumnSeparators() {
        #expect(NoteListing.snippet(of: "Title\n<!-- column -->\nRight side") == "Right side")
        #expect(NoteListing.searchSnippet("Title\n<!-- column -->\nfind me", query: "column") == nil)
    }
}
