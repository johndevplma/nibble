import Foundation

/// `<ws>/.nibble/state.json`: collapse state and pins keyed by workspace-relative note path.
struct WorkspaceState: Codable {
    struct Entry: Codable {
        var collapsed: [CollapsedLine] = []
        var pinned: Bool?

        init() {}
        // Files written before pins existed have no `pinned`; entries with only a pin have no collapse state.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            collapsed = try c.decodeIfPresent([CollapsedLine].self, forKey: .collapsed) ?? []
            pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned)
        }
        var isEmpty: Bool { collapsed.isEmpty && pinned == nil }
    }
    var notes: [String: Entry] = [:]

    /// Changes one note's entry, dropping it once it holds nothing.
    mutating func update(_ path: String, _ change: (inout Entry) -> Void) {
        var e = notes[path] ?? Entry()
        change(&e)
        notes[path] = e.isEmpty ? nil : e
    }

    static func url(for ws: URL) -> URL { ws.appendingPathComponent(".nibble/state.json") }

    /// Where the app kept this file when it was called Jot. Read until the first save writes the
    /// new one; never changed or deleted.
    static func legacyURL(for ws: URL) -> URL { ws.appendingPathComponent(".jot/state.json") }

    static func load(_ ws: URL) -> WorkspaceState {
        guard WorkspaceFolder.isSafe(".nibble", in: ws) else { return WorkspaceState() }
        let current = url(for: ws)
        let file = FileManager.default.fileExists(atPath: current.path) ? current : legacyURL(for: ws)
        guard let d = try? Data(contentsOf: file),
              let s = try? JSONDecoder().decode(WorkspaceState.self, from: d) else { return WorkspaceState() }
        return s
    }

    func save(_ ws: URL) {
        guard WorkspaceFolder.isSafe(".nibble", in: ws) else { return }
        let u = Self.url(for: ws)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        WorkspaceFolder.setAsideIfDamaged(u) { (try? JSONDecoder().decode(WorkspaceState.self, from: $0)) != nil }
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
    static func decode(_ d: Data) -> TrashManifest? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(TrashManifest.self, from: d)
    }

    static func load(_ ws: URL) -> TrashManifest {
        guard WorkspaceFolder.isSafe(".trash", in: ws),
              FileManager.default.fileExists(atPath: ws.appendingPathComponent(".trash").path) else { return TrashManifest() }
        if let d = try? Data(contentsOf: url(for: ws)), let m = decode(d) { return m }
        return rebuilt(ws)
    }

    /// The manifest is missing or damaged: list what is in the trash anyway, so it can be restored
    /// (to the top level) instead of being deleted unseen by Empty Trash.
    private static func rebuilt(_ ws: URL) -> TrashManifest {
        let fm = FileManager.default
        let trash = ws.appendingPathComponent(".trash")
        var m = TrashManifest()
        for bucket in (try? fm.contentsOfDirectory(atPath: trash.path)) ?? [] {
            guard let id = UUID(uuidString: bucket), id.uuidString == bucket,
                  WorkspaceFolder.isSafe(bucket, in: trash) else { continue }
            let folder = trash.appendingPathComponent(bucket)
            guard let name = (try? fm.contentsOfDirectory(atPath: folder.path))?.first(where: WorkspaceFolder.isPlainName) else { continue }
            let v = try? folder.appendingPathComponent(name).resourceValues(forKeys: [.isDirectoryKey])
            let date = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            m.items.append(TrashItem(id: id, name: name, originalRelativePath: name, trashedAt: date, isFolder: v?.isDirectory == true))
        }
        return m
    }

    func save(_ ws: URL) throws {
        let u = Self.url(for: ws)
        guard WorkspaceFolder.isSafe(".trash", in: ws) else { throw StoreError.unsafePath(u.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        WorkspaceFolder.setAsideIfDamaged(u) { Self.decode($0) != nil }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        try enc.encode(self).write(to: u, options: .atomic)
    }
}
