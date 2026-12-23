import Foundation
import Testing
@testable import NibbleCore

@MainActor
struct StoreWorkspaceTests {
    @Test func addRemoveOrderPersists() throws {
        let f = Fixture()
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("NibbleWS2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        _ = f.write("keep.md", "keep")
        let w2 = f.store.addWorkspace(url: other)
        #expect(f.store.addWorkspace(url: other).id == w2.id)
        #expect(f.store.workspaces.count == 2)
        #expect(f.store.workspaceID(atIndex: 1) == w2.id)
        #expect(f.store.workspaceID(atIndex: 9) == nil)
        let reloaded = NoteStore(defaults: f.defaults, watchFileSystem: false)
        #expect(reloaded.workspaces.map(\.id) == [f.ws.id, w2.id])
        #expect(reloaded.workspaces[1].name == other.lastPathComponent)
        reloaded.removeWorkspace(id: f.ws.id)
        #expect(f.exists("keep.md"))
        #expect(NoteStore(defaults: f.defaults, watchFileSystem: false).workspaces.map(\.id) == [w2.id])
    }

    /// Each surface keeps its own selection; removing a workspace only moves the surfaces that showed it.
    @Test func selectionFallsBackOnlyWhenItsWorkspaceIsRemoved() throws {
        let f = Fixture()
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("NibbleWS2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let w2 = f.store.addWorkspace(url: other)
        var popover: UUID? = w2.id, window: UUID? = f.ws.id
        f.store.removeWorkspace(id: w2.id)
        popover = WorkspaceSelection.resolve(popover, in: f.store.workspaces)
        window = WorkspaceSelection.resolve(window, in: f.store.workspaces)
        #expect(popover == f.ws.id)
        #expect(window == f.ws.id)
        f.store.removeWorkspace(id: f.ws.id)
        #expect(WorkspaceSelection.resolve(window, in: f.store.workspaces) == nil)
        #expect(WorkspaceSelection.resolve(nil, in: [f.ws, w2]) == f.ws.id)
    }

    /// The single selection of older versions seeds every surface on upgrade.
    @Test func legacyCurrentWorkspaceIsReadable() throws {
        let f = Fixture()
        #expect(f.store.legacyCurrentWorkspaceID == nil)
        f.defaults.set(f.ws.id.uuidString, forKey: "nibble.currentWorkspaceID")
        #expect(f.store.legacyCurrentWorkspaceID == f.ws.id)
        f.defaults.set(UUID().uuidString, forKey: "nibble.currentWorkspaceID")
        #expect(f.store.legacyCurrentWorkspaceID == nil)
    }

    @Test func queriesAreScopedToTheGivenWorkspace() throws {
        let f = Fixture()
        _ = f.write("A.md", "A\nmilk")
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("NibbleWS2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try "B\nmilk".write(to: other.appendingPathComponent("B.md"), atomically: true, encoding: .utf8)
        let w2 = f.store.addWorkspace(url: other)
        f.store.refresh(workspaceID: f.ws.id)
        #expect(f.store.notes(in: .allNotes, workspace: f.ws.id).map(\.title) == ["A"])
        #expect(f.store.notes(in: .allNotes, workspace: w2.id).map(\.title) == ["B"])
        #expect(f.store.recentNotes(in: w2.id).map(\.title) == ["B"])
        #expect(f.store.searchNotes("milk", in: f.ws.id).map(\.title) == ["A"])
        #expect(f.store.search("milk", in: w2.id).map(\.title) == ["B"])
        #expect(f.store.notes(in: .allNotes, workspace: UUID()).isEmpty)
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
        _ = f.write(".nibble/x.md", "x")
        _ = f.write("Zeta/Inner/deep.md", "deep")
        _ = f.write("alpha/a.md", "a")
        f.store.refresh(workspaceID: f.ws.id)
        let t = f.store.trees[f.ws.id]!
        #expect(t.map(\.name) == ["alpha", "Zeta", "new", "old"])
        let zeta = t[1].children!
        #expect(zeta.map(\.name) == ["Inner"])
        #expect(zeta[0].children!.map(\.name) == ["deep"])
    }
}
