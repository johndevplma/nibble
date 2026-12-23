import Foundation
@testable import NibbleCore

@MainActor
struct Fixture {
    let root: URL
    let defaults: UserDefaults
    let suite: String
    let store: NoteStore
    let ws: Workspace

    init() {
        let r = FileManager.default.temporaryDirectory.appendingPathComponent("NibbleStoreTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: r, withIntermediateDirectories: true)
        suite = testDefaultsPath("NibbleStoreTests")
        defaults = UserDefaults(suiteName: suite)!
        store = NoteStore(defaults: defaults, saveDelay: .seconds(600), renameDelay: .seconds(600), watchFileSystem: false)
        ws = store.addWorkspace(url: r)
        root = ws.url
    }

    func write(_ rel: String, _ text: String) -> URL {
        let u = root.appendingPathComponent(rel)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: u, atomically: true, encoding: .utf8)
        return u
    }
    func read(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }
    func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(rel).path) }
    func names(_ rel: String = "") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(rel).path)) ?? []).sorted()
    }
}

final class Owner {}
