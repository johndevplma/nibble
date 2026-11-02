import Foundation

/// `<ws>/.jot/state.json`: collapse state keyed by workspace-relative note path.
struct WorkspaceState: Codable {
    struct Entry: Codable { var collapsed: [CollapsedLine] }
    var notes: [String: Entry] = [:]

    static func url(for ws: URL) -> URL { ws.appendingPathComponent(".jot/state.json") }

    static func load(_ ws: URL) -> WorkspaceState {
        guard let d = try? Data(contentsOf: url(for: ws)),
              let s = try? JSONDecoder().decode(WorkspaceState.self, from: d) else { return WorkspaceState() }
        return s
    }

    func save(_ ws: URL) {
        let u = Self.url(for: ws)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(self) { try? d.write(to: u, options: .atomic) }
    }

    /// Re-key every entry at `from` or below it to `to`.
    mutating func move(from: String, to: String) -> [String: Entry] {
        var moved: [String: Entry] = [:]
        for (k, v) in notes where k == from || k.hasPrefix(from + "/") {
            notes[k] = nil
            moved[to + k.dropFirst(from.count)] = v
        }
        return moved
    }
}

/// `<ws>/.trash/manifest.json`.
struct TrashManifest: Codable {
    var items: [TrashItem] = []
    static func url(for ws: URL) -> URL { ws.appendingPathComponent(".trash/manifest.json") }
    static func load(_ ws: URL) -> TrashManifest {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard let d = try? Data(contentsOf: url(for: ws)),
              let m = try? dec.decode(TrashManifest.self, from: d) else { return TrashManifest() }
        return m
    }
    func save(_ ws: URL) throws {
        let u = Self.url(for: ws)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        try enc.encode(self).write(to: u, options: .atomic)
    }
}
