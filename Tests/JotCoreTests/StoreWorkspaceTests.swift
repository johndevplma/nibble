import Foundation
import Testing
@testable import JotCore

@MainActor
struct StoreWorkspaceTests {
    @Test func addRemoveOrderPersists() throws {
        let f = Fixture()
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("JotWS2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        _ = f.write("keep.md", "keep")
        let w2 = f.store.addWorkspace(url: other)
        #expect(f.store.addWorkspace(url: other).id == w2.id)
        #expect(f.store.workspaces.count == 2)
        f.store.selectWorkspace(atIndex: 1)
        f.store.selectWorkspace(atIndex: 9)
        #expect(f.store.currentWorkspaceID == w2.id)
        let reloaded = NoteStore(defaults: f.defaults, watchFileSystem: false)
        #expect(reloaded.workspaces.map(\.id) == [f.ws.id, w2.id])
        #expect(reloaded.currentWorkspaceID == w2.id)
        #expect(reloaded.workspaces[1].name == other.lastPathComponent)
        reloaded.removeWorkspace(id: f.ws.id)
        #expect(f.exists("keep.md"))
        #expect(NoteStore(defaults: f.defaults, watchFileSystem: false).workspaces.map(\.id) == [w2.id])
    }

    @Test func treeIgnoresHiddenAndNonMarkdownAndSorts() throws {
        let f = Fixture()
        _ = f.write("old.md", "old")
        let newer = f.write("new.md", "new")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)],
                                              ofItemAtPath: f.root.appendingPathComponent("old.md").path)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: newer.path)
        _ = f.write("pic.png", "x")
        _ = f.write(".hidden.md", "x")
        _ = f.write(".jot/x.md", "x")
        _ = f.write("Zeta/Inner/deep.md", "d")
        _ = f.write("alpha/a.md", "a")
        f.store.refresh(workspaceID: f.ws.id)
        let t = f.store.trees[f.ws.id]!
        #expect(t.map(\.name) == ["alpha", "Zeta", "new", "old"])
        let zeta = t[1].children!
        #expect(zeta.map(\.name) == ["Inner"])
        #expect(zeta[0].children!.map(\.name) == ["deep"])
    }
}
