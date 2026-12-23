import Foundation
import Testing
@testable import NibbleCore

/// Nothing Nibble does may lose text or reach outside the workspace.
@MainActor @Suite struct FileSafetyTests {
    let fm = FileManager.default
    static let name = "20260101-000000-abcd T.md"

    // MARK: Loading and saving

    @Test func fileThatIsNotUTF8IsNeverOverwritten() throws {
        let f = Fixture(), u = f.root.appendingPathComponent("latin.md")
        let bytes = Data([0x43, 0x61, 0x66, 0xE9, 0x0A]) + Data("body\n".utf8)
        try bytes.write(to: u); f.store.refresh(workspaceID: f.ws.id)
        let d = f.store.document(for: u)
        #expect(!d.isEditable && d.readOnlyReason != nil)
        #expect(d.text.hasPrefix("Caf") && d.text.contains("body"))
        d.setText("x", from: nil); f.store.flush(d)
        #expect(try Data(contentsOf: u) == bytes)
        // Converted outside: editable again.
        try "Café\nbody".write(to: u, atomically: true, encoding: .utf8)
        f.store.checkForExternalChanges(workspaceID: f.ws.id)
        #expect(d.isEditable && d.text == "Café\nbody")
    }

    @Test func openNoteWhoseFileStopsBeingTextBecomesReadOnly() throws {
        let f = Fixture(), u = f.write(Self.name, "T\nold"), d = f.store.document(for: u)
        try Data([0x54, 0x0A, 0xFF]).write(to: u)
        f.store.checkForExternalChanges(workspaceID: f.ws.id)
        #expect(!d.isEditable)
    }

    @Test func savingKeepsAVersionWrittenByAnotherApp() throws {
        let f = Fixture(), u = f.write(Self.name, "T\nold"), d = f.store.document(for: u)
        d.setText("T\nmine", from: nil)
        try "T\ntheirs".write(to: u, atomically: true, encoding: .utf8)
        f.store.flush(d)   // before the watcher noticed
        let texts = f.names().filter { $0.hasSuffix(".md") }.compactMap { f.read(f.root.appendingPathComponent($0)) }
        #expect(Set(texts) == ["T\nmine", "T\ntheirs"])
        f.store.checkForExternalChanges(workspaceID: f.ws.id)
        #expect(f.names().filter { $0.hasSuffix(".md") }.count == 2)
    }

    @Test func failedSaveIsReportedAndRetried() async throws {
        let f = Fixture(), u = f.write(Self.name, "T\nold"), d = f.store.document(for: u)
        f.store.retryDelay = .milliseconds(30)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: f.root.path)
        d.setText("T\nnew", from: nil); f.store.flush(d)
        #expect(d.saveError != nil && f.store.unsavedDocuments.map(\.id) == [d.id])
        f.store.closeDocument(d)
        #expect(f.store.document(for: u) === d)   // kept: its text is nowhere else
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.root.path)
        for _ in 0..<100 where d.isDirty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(f.read(u) == "T\nnew" && d.saveError == nil && f.store.unsavedDocuments.isEmpty)
    }

    @Test func savingKeepsTagsAndPermissions() throws {
        let f = Fixture(), u = f.write(Self.name, "T\nold")
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
        #expect(setxattr(u.path, "com.nibble.test", "tag", 3, 0, 0) == 0)
        let d = f.store.document(for: u); d.setText("T\nnew", from: nil); f.store.flush(d)
        var b = [UInt8](repeating: 0, count: 3)
        #expect(getxattr(u.path, "com.nibble.test", &b, 3, 0, 0) == 3 && b == Array("tag".utf8))
        #expect(try fm.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int == 0o600)
    }

    // MARK: Links

    @Test func linksOutOfTheWorkspaceAreNotListed() throws {
        let f = Fixture(), other = Fixture()
        _ = f.write("a.md", "A")
        try fm.createSymbolicLink(at: f.root.appendingPathComponent("n.md"), withDestinationURL: other.write("secret.txt", "Secret"))
        try fm.createSymbolicLink(at: f.root.appendingPathComponent("dir"), withDestinationURL: other.root)
        #expect(mkfifo(f.root.appendingPathComponent("pipe.md").path, 0o600) == 0)   // reading it would hang
        f.store.refresh(workspaceID: f.ws.id)
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["A"])
    }

    @Test func editingNeverFollowsALinkOut() throws {
        let f = Fixture(), other = Fixture(), secret = other.write("secret.txt", "Secret\nbody")
        // Opened directly, as a restored window does.
        let link = f.root.appendingPathComponent("n.md")
        try fm.createSymbolicLink(at: link, withDestinationURL: secret)
        let d = f.store.document(for: link)
        d.setText("Edited", from: nil); f.store.flush(d)
        #expect(!d.isEditable)
        // Swapped for a link while the note is open.
        let u = f.write(Self.name, "T\nold"), open = f.store.document(for: u)
        try fm.removeItem(at: u); try fm.createSymbolicLink(at: u, withDestinationURL: secret)
        open.setText("T\nnew", from: nil); f.store.flush(open)
        #expect(open.isDirty && open.saveError != nil)
        #expect(other.read(secret) == "Secret\nbody" && other.names() == ["secret.txt"])
    }

    @Test func linkedTrashOrMetadataFolderIsNotUsed() throws {
        let f = Fixture(), other = Fixture(), u = f.write("a.md", "A")
        try fm.createSymbolicLink(at: f.root.appendingPathComponent(".trash"), withDestinationURL: other.root)
        try fm.createSymbolicLink(at: f.root.appendingPathComponent(".nibble"), withDestinationURL: other.root)
        #expect(throws: StoreError.self) { try f.store.trash(u) }
        f.store.setPinned(true, for: u)
        #expect(f.exists("a.md") && other.names().isEmpty)
    }

    // MARK: Trash

    private func plant(_ f: Fixture, name: String = "n.md", path: String) throws -> TrashItem {
        let id = UUID()
        _ = f.write(".trash/\(id.uuidString)/n.md", "payload")
        try TrashManifest(items: [TrashItem(id: id, name: name, originalRelativePath: path, trashedAt: Date(), isFolder: false)]).save(f.ws.url)
        return f.store.trashItems(workspaceID: f.ws.id)[0]
    }

    @Test(arguments: ["../out/x.plist", "a/../../x.md", "/../x.md", "..", "", ".git/hooks/x", "a//x.md"])
    func restoreStaysInTheWorkspace(path: String) throws {
        let f = Fixture(), item = try plant(f, path: path)
        #expect(throws: StoreError.self) { try f.store.restore(item, workspaceID: f.ws.id) }
        #expect(f.exists(".trash/\(item.id.uuidString)/n.md"))
    }

    @Test func restoreIgnoresNamesAndLinksThatLeadOut() throws {
        let f = Fixture(), other = Fixture()
        let named = try plant(f, name: "../../a.md", path: "b.md"); _ = f.write("a.md", "A")
        #expect(throws: StoreError.self) { try f.store.restore(named, workspaceID: f.ws.id) }
        try fm.createSymbolicLink(at: f.root.appendingPathComponent("dir"), withDestinationURL: other.root)
        let linked = try plant(f, path: "dir/sub/x.md")
        #expect(throws: StoreError.self) { try f.store.restore(linked, workspaceID: f.ws.id) }
        #expect(other.names().isEmpty && f.exists("a.md"))
        #expect(try f.store.restore(try plant(f, path: "new/sub/x.md"), workspaceID: f.ws.id).lastPathComponent == "x.md")
    }

    @Test func damagedTrashListIsRebuiltAndKept() throws {
        let f = Fixture()
        try f.store.trash(f.write("a.md", "A")); try f.store.trash(f.write("b.md", "B"))
        _ = f.write(".trash/manifest.json", "{ broken")
        #expect(Set(f.store.trashItems(workspaceID: f.ws.id).map(\.name)) == ["a.md", "b.md"])
        try f.store.trash(f.write("c.md", "C"))
        #expect(f.store.trashItems(workspaceID: f.ws.id).count == 3)
        #expect(f.names(".trash").contains { $0.hasPrefix("manifest.damaged-") })
    }

    @Test func damagedStateFileIsKept() {
        let f = Fixture(), u = f.write("a.md", "A")
        _ = f.write(".nibble/state.json", "{ broken")
        f.store.setPinned(true, for: u)
        #expect(f.store.isPinned(u) && f.names(".nibble").contains { $0.hasPrefix("state.damaged-") })
    }

    // MARK: Paste

    @Test(arguments: ["div", "span", "b", "ul><li"])
    func deeplyNestedHTMLIsRefused(tag: String) {
        #expect(HTMLToMarkdown.convert(String(repeating: "<\(tag)>", count: 100_000) + "x") == nil)
        // Closing tags in odd places don't hide the depth from the parser's own stack.
        _ = HTMLToMarkdown.convert(String(repeating: "<\(tag) title=\"</\(tag.prefix(4))>\">", count: 20_000) + "x")
    }

    @Test func largeFlatHTMLStillConverts() {
        let html = String(repeating: "<div><p>One <b>two</b><br></p></div>", count: 5000)
        #expect(HTMLToMarkdown.convert(html)?.markdown.hasPrefix("One **two**") == true)
    }
}

/// Lines built to make the inline parser recurse deeply or search the same text over and over.
@Suite struct HostileLineTests {
    @Test(arguments: ["*a ", "*a **b ", "*", "_*", "**a*", "[a](b", "*`a ", "*a **b** ", "_x y__~ ", "***a ", "*a**b ", "~~a *b ", "*a _b ", "_", "*a http://b` ", "**a http://b[ "])
    func parsesQuicklyOnASmallStack(unit: String) {
        let line = String(repeating: unit, count: 100_000 / unit.count) + "*_~"
        let done = DispatchSemaphore(value: 0)
        let t = Thread { _ = MarkdownParser.parse(line); done.signal() }
        t.stackSize = 512 << 10   // what search's background threads have
        t.start()
        // Takes milliseconds; searching to the end again for every marker takes minutes.
        #expect(done.wait(timeout: .now() + 10) == .success)
    }

    @Test func codeRightAfterAMarkerIsSkippedWhole() {
        let spans = MarkdownParser.parse("**`a**b`** x").spans
        #expect(spans.map(\.style) == [.bold, .code] && spans[0].range == NSRange(location: 0, length: 10))
    }
}

/// Things that must not get slow again (what is recomputed, not how long it takes).
@MainActor @Suite struct ListUpdateTests {
    private final class Flag: @unchecked Sendable { var on = false }

    private func listChanges(_ f: Fixture, _ change: () -> Void) -> Bool {
        let hit = Flag()
        withObservationTracking { _ = f.store.notes(in: .allNotes, workspace: f.ws.id) } onChange: { hit.on = true }
        change()
        return hit.on
    }

    @Test func typingInTheBodyLeavesTheListAlone() {
        let f = Fixture(), d = f.store.document(for: f.write("a.md", "A\nfirst\nsecond"))
        f.store.refresh(workspaceID: f.ws.id)
        #expect(!listChanges(f) { d.setText("A\nfirst\nsecond!", from: nil) })
        #expect(listChanges(f) { d.setText("A\nfirst!\nsecond!", from: nil) })
        #expect(listChanges(f) { d.setText("B\nfirst!\nsecond!", from: nil) })
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["B"])
    }

    @Test func savingMovesTheNoteUpWithoutARescan() throws {
        let f = Fixture(), a = f.write("sub/a.md", "A"), b = f.write("sub/b.md", "B")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: a.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -50)], ofItemAtPath: b.path)
        f.store.refresh(workspaceID: f.ws.id)
        let d = f.store.document(for: a); d.setText("A\nnew", from: nil); f.store.flush(d)
        let after = f.store.trees[f.ws.id]
        #expect(f.store.recentNotes(in: f.ws.id).map(\.title) == ["A", "B"])
        f.store.refresh(workspaceID: f.ws.id)
        #expect(f.store.trees[f.ws.id] == after)
    }

    @Test func searchFindsAccentsCaseAndUnsavedText() {
        let f = Fixture(), d = f.store.document(for: f.write("a.md", "A\nplain **bold** text"))
        _ = f.write("b.md", "B\nCAFÉ au lait"); f.store.refresh(workspaceID: f.ws.id)
        func hits(_ q: String) -> [String] { f.store.searchNotes(q, in: f.ws.id).map(\.title) }
        #expect(hits("cafe") == ["B"] && hits("café") == ["B"] && hits("BOLD text") == ["A"] && hits("**").isEmpty)
        d.setText("A\nunsaved words", from: nil)
        #expect(hits("unsaved") == ["A"] && hits("bold").isEmpty)
    }

    @Test func snippetOfCRLFText() {
        #expect(NoteListing.snippet(of: "T\r\n\r\n- one\r\ntwo") == "one")
    }
}

@MainActor @Suite struct WatcherTests {
    private func run(_ script: String) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", script]
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }

    /// Nibble's own saves are ignored by the watcher; other programs' changes must still arrive.
    @Test func changesByOtherProgramsAreNoticed() async throws {
        let f = Fixture(), u = f.write("a.md", "A\nold")
        var calls = 0
        let w = FileWatcher(debounce: .milliseconds(20)) { calls += 1 }
        w.watch([f.root]); defer { w.stop() }
        try await Task.sleep(for: .milliseconds(500))   // events from before the watch
        calls = 0
        try "A\nmine".write(to: u, atomically: true, encoding: .utf8)
        try await Task.sleep(for: .milliseconds(700))
        #expect(calls == 0)
        try run("printf 'A\\ntheirs' > '\(u.path)'")
        for _ in 0..<100 where calls == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(calls > 0)
        calls = 0
        try await Task.sleep(for: .milliseconds(300)); calls = 0
        try run("mv '\(u.path)' '\(f.root.path)/b.md'")
        for _ in 0..<100 where calls == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(calls > 0)
    }
}
