import Foundation
import Testing
@testable import NibbleCore

@MainActor
struct StoreTrashTests {
    @Test func trashRestoreRecreatesParentsAndKeepsMetadata() throws {
        let f = Fixture()
        let u = f.write("F/G/n.md", "n")
        f.store.setCollapsedLines([CollapsedLine(line: 2, text: "x")], for: u)
        let d = f.store.document(for: u)
        d.setText("n\nunsaved", from: nil)
        try f.store.trash(u)
        #expect(!f.exists("F/G/n.md"))
        let items = f.store.trashItems(workspaceID: f.ws.id)
        #expect(items.count == 1 && items[0].originalRelativePath == "F/G/n.md" && !items[0].isFolder)
        try FileManager.default.removeItem(at: f.root.appendingPathComponent("F"))
        let back = try f.store.restore(items[0], workspaceID: f.ws.id)
        #expect(back.path == f.root.appendingPathComponent("F/G/n.md").path)
        #expect(f.read(back) == "n\nunsaved")   // flushed before trash
        #expect(f.store.collapsedLines(for: back) == [CollapsedLine(line: 2, text: "x")])
        #expect(f.store.trashItems(workspaceID: f.ws.id).isEmpty)
    }

    @Test func restoreClashAddsSuffix() throws {
        let f = Fixture()
        let u = f.write("n.md", "one")
        try f.store.trash(u)
        _ = f.write("n.md", "two")
        let back = try f.store.restore(f.store.trashItems(workspaceID: f.ws.id)[0], workspaceID: f.ws.id)
        #expect(back.lastPathComponent == "n 2.md")
        #expect(f.read(back) == "one")
    }

    @Test func trashFolderAndEmpty() throws {
        let f = Fixture()
        _ = f.write("Dir/a.md", "a")
        try f.store.trash(f.root.appendingPathComponent("Dir"))
        #expect(!f.exists("Dir"))
        f.store.refresh(workspaceID: f.ws.id)
        #expect(f.store.trees[f.ws.id]!.isEmpty)
        #expect(f.store.trashItems(workspaceID: f.ws.id).first?.isFolder == true)
        try f.store.emptyTrash(workspaceID: f.ws.id)
        #expect(!f.exists(".trash"))
        #expect(f.store.trashItems(workspaceID: f.ws.id).isEmpty)
    }
}
