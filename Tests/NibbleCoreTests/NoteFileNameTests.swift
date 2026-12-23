import Foundation
import Testing
@testable import NibbleCore

struct NoteFileNameTests {
    let utc = TimeZone(identifier: "UTC")!

    @Test func formatsPrefixAndName() {
        let date = Date(timeIntervalSince1970: 1_797_691_925)   // 2026-12-19 14:52:05 UTC
        #expect(NoteFileName.prefix(date: date, id: "7f3a", timeZone: utc) == "20261219-145205-7f3a")
        #expect(NoteFileName.baseName(date: date, id: "7f3a", title: "Groceries", timeZone: utc) == "20261219-145205-7f3a Groceries")
        #expect(NoteFileName.baseName(prefix: "20261219-145205-7f3a", title: "Untitled") == "20261219-145205-7f3a Untitled")
        // Local time, single digits padded.
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        let early = Date(timeIntervalSince1970: 1_767_225_600)    // 2026-01-01 00:00:00 UTC
        #expect(NoteFileName.prefix(date: early, id: "0000", timeZone: berlin) == "20260101-010000-0000")
    }

    @Test func parsesPrefixedNames() {
        #expect(NoteFileName.parse("20261219-143205-7f3a Groceries") == .init(prefix: "20261219-143205-7f3a", title: "Groceries"))
        #expect(NoteFileName.parse("20261219-143205-7f3a A b  c") == .init(prefix: "20261219-143205-7f3a", title: "A b  c"))
        #expect(NoteFileName.parse("20261219-143205-7f3a5b9c Wider id") == .init(prefix: "20261219-143205-7f3a5b9c", title: "Wider id"))
        #expect(NoteFileName.parse("20261219-143205-7f3a 20261219-143205-0000 x").title == "20261219-143205-0000 x")
        #expect(NoteFileName.isPrefixed("20261219-143205-7f3a Groceries"))
    }

    @Test func oldAndExternalNamesAreUnprefixed() {
        for name in ["Groceries", "Groceries 2", "2024 plans", "20261219 notes", "20261219-143205 x",
                     "20261219-143205-7f3 three hex", "20261219-143205-7F3A upper", "20261219-143205-7f3a",
                     "20261219-143205-7f3a ", "20261219-143205-7f3a_x", "x 20261219-143205-7f3a y",
                     "2026121-143205-7f3a short", "20261219-143205-7g3a nothex"] {
            #expect(NoteFileName.parse(name) == .init(prefix: nil, title: name), "\(name)")
            #expect(!NoteFileName.isPrefixed(name))
        }
    }

    @Test func randomIDs() {
        for _ in 0..<50 {
            let id = NoteFileName.randomID()
            #expect(id.count == NoteFileName.idLength && id.allSatisfy { "0123456789abcdef".contains($0) })
        }
        #expect(NoteFileName.randomID(length: 8).count == 8)
        var a = SeededGenerator(seed: 42), b = SeededGenerator(seed: 42)
        #expect(NoteFileName.randomID(using: &a) == NoteFileName.randomID(using: &b))
        // A name made from any ID parses back.
        let name = NoteFileName.baseName(date: Date(), id: NoteFileName.randomID(), title: "T")
        #expect(NoteFileName.parse(name).title == "T")
    }

    @Test func displayTitleRules() {
        #expect(TitleSanitizer.displayTitle(forText: "") == "Untitled")
        #expect(TitleSanitizer.displayTitle(forText: "   \nbody") == "Untitled")
        #expect(TitleSanitizer.displayTitle(forText: "\nSecond") == "Untitled")
        #expect(TitleSanitizer.displayTitle(forText: "# Heading\nbody") == "Heading")
        #expect(TitleSanitizer.displayTitle(forText: "  ## Sub  ") == "Sub")
        #expect(TitleSanitizer.displayTitle(forText: "#") == "#")
        #expect(TitleSanitizer.displayTitle(forText: "a/b: .c") == "a/b: .c")
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@MainActor
struct FirstLineTitleTests {
    @Test func listsShowFirstLineNotFileName() throws {
        let f = Fixture()
        _ = f.write("20261219-143205-7f3a Groceries.md", "Groceries\n- milk")
        _ = f.write("random-name.md", "# Trip plan\nday one")
        _ = f.write("Blank.md", "   \nbody only")
        _ = f.write("Empty.md", "")
        _ = f.write("Sub/x.md", "Inside")
        f.store.refresh(workspaceID: f.ws.id)
        let titles = Set(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title))
        #expect(titles == ["Groceries", "Trip plan", "Untitled", "Inside"])
        #expect(Set(f.store.recentNotes(in: f.ws.id).map(\.title)) == titles)
        // The tree (sidebar, `search(_:in:)`) uses the same titles.
        var treeTitles: [String] = []
        func walk(_ nodes: [TreeNode]) {
            for n in nodes { if case .note(let i) = n { treeTitles.append(i.title) }; walk(n.children ?? []) }
        }
        walk(f.store.trees[f.ws.id] ?? [])
        #expect(Set(treeTitles) == titles && treeTitles.count == 5)
    }

    @Test func twoNotesWithSameFirstLineShowSameTitle() throws {
        let f = Fixture()
        let a = try f.store.createNote(inFolder: f.root, text: "Groceries\nmonday")
        let b = try f.store.createNote(inFolder: f.root, text: "Groceries\ntuesday")
        #expect(a != b)
        #expect(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: b.path))
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["Groceries", "Groceries"])
    }

    @Test func titleFollowsUnsavedFirstLine() throws {
        let f = Fixture()
        let u = f.write("a.md", "Before\nbody")
        f.store.refresh(workspaceID: f.ws.id)
        let d = f.store.document(for: u)
        d.setText("After\nbody", from: nil)            // not saved yet
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["After"])
        #expect(f.store.searchNotes("after", in: f.ws.id).first?.titleMatches == [NSRange(location: 0, length: 5)])
        #expect(f.store.search("after", in: f.ws.id).map(\.title) == ["After"])
    }

    @Test func searchAndSortUseFirstLine() throws {
        let f = Fixture()
        _ = f.write("zzz.md", "Apple\nfruit")
        _ = f.write("aaa.md", "Zebra\nanimal")
        f.store.refresh(workspaceID: f.ws.id)
        let byTitle = f.store.notes(in: .allNotes, workspace: f.ws.id, sort: NoteSort(field: .title, ascending: true))
        #expect(byTitle.map(\.title) == ["Apple", "Zebra"])
        // File names are not searched as titles.
        #expect(f.store.searchNotes("zzz", in: f.ws.id).isEmpty)
        #expect(f.store.search("zzz", in: f.ws.id).isEmpty)
        let hit = f.store.searchNotes("zeb", in: f.ws.id)
        #expect(hit.map(\.title) == ["Zebra"] && hit[0].titleMatches == [NSRange(location: 0, length: 3)])
        #expect(f.store.search("appl", in: f.ws.id).map(\.title) == ["Apple"])
    }
}
