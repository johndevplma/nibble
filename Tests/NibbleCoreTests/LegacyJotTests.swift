import Foundation
import Testing
@testable import NibbleCore

/// Notes and settings from when the app was called Jot.
@MainActor
struct LegacyJotTests {
    @Test func settingsAreCopiedOnceUnderTheNewKeys() {
        let old = testDefaultsPath("NibbleLegacyOld"), new = testDefaultsPath("NibbleLegacyNew")
        let o = UserDefaults(suiteName: old)!, n = UserDefaults(suiteName: new)!
        defer { o.removePersistentDomain(forName: old); n.removePersistentDomain(forName: new) }
        let workspaces = Data("[]".utf8)
        o.set(workspaces, forKey: "jot.workspaces")
        o.set("dark", forKey: "jot.theme")
        o.set("small", forKey: "jot.titleSize")
        o.set(13.0, forKey: "fontSize")
        o.set("1 2 3 4", forKey: "NSWindow Frame JotMainWindow")
        n.set("large", forKey: "nibble.titleSize")

        LegacySettings.importIfNeeded(into: n, from: old)
        #expect(n.data(forKey: "nibble.workspaces") == workspaces)
        #expect(n.string(forKey: "nibble.theme") == "dark")
        #expect(n.string(forKey: "nibble.titleSize") == "large")
        #expect(n.double(forKey: "fontSize") == 13)
        #expect(n.string(forKey: "NSWindow Frame NibbleMainWindow") == "1 2 3 4")
        #expect(o.string(forKey: "jot.theme") == "dark")

        // A setting cleared later doesn't come back.
        n.removeObject(forKey: "nibble.theme")
        LegacySettings.importIfNeeded(into: n, from: old)
        #expect(n.string(forKey: "nibble.theme") == nil)
    }

    @Test func workspaceStateIsReadFromTheOldFolderUntilSaved() throws {
        let f = Fixture()
        let old = f.write(".jot/state.json", #"{"notes":{"a.md":{"pinned":true}}}"#)
        let before = try Data(contentsOf: old)
        var state = WorkspaceState.load(f.root)
        #expect(state.notes["a.md"]?.pinned == true)

        state.update("a.md") { $0.pinned = nil }
        state.save(f.root)
        #expect(f.exists(".nibble/state.json"))
        #expect(WorkspaceState.load(f.root).notes.isEmpty)
        #expect(try Data(contentsOf: old) == before)
    }
}
