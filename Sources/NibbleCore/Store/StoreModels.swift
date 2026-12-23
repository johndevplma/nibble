import Foundation

public struct Workspace: Identifiable, Codable, Hashable {
    public let id: UUID
    public var url: URL
    /// Lives only in UserDefaults with the workspace list (never in the folder). Lists saved
    /// before accents existed decode with nil; the store assigns colors on load.
    public var accent: WorkspaceAccent?
    /// A custom color (`#RRGGBB`) chosen in Settings; when set it wins over `accent`.
    public var customColor: String?
    public var name: String { url.lastPathComponent }
    public init(id: UUID = UUID(), url: URL, accent: WorkspaceAccent? = nil) { self.id = id; self.url = url; self.accent = accent }

    /// The accent to draw with (assigned workspaces always have one).
    public var resolvedAccent: WorkspaceAccent { accent ?? .standard }
    /// The custom color, when one is set and valid.
    public var resolvedCustomColor: HexColor? { customColor.flatMap(HexColor.init) }

    private enum CodingKeys: String, CodingKey { case id, url, accent, customColor }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        url = try c.decode(URL.self, forKey: .url)
        // Unknown raw values (a palette color removed later) fall back to reassignment.
        accent = (try? c.decodeIfPresent(String.self, forKey: .accent)).flatMap { $0.flatMap(WorkspaceAccent.init(rawValue:)) }
        customColor = (try? c.decodeIfPresent(String.self, forKey: .customColor)).flatMap { $0.flatMap(HexColor.init)?.hex }
    }
}

public struct FolderItem: Hashable {
    public var url: URL
    public var name: String
    public var children: [TreeNode]
}

public struct NoteItem: Hashable {
    public var url: URL
    /// The note's first line as shown in the app (`TitleSanitizer.displayTitle`), never the file name.
    public var title: String
    public var modified: Date
    public var created: Date
}

public indirect enum TreeNode: Identifiable, Hashable {
    case folder(FolderItem)
    case note(NoteItem)
    public var id: URL { url }
    public var url: URL {
        switch self { case .folder(let f): return f.url; case .note(let n): return n.url }
    }
    public var name: String {
        switch self { case .folder(let f): return f.name; case .note(let n): return n.title }
    }
    public var children: [TreeNode]? {
        if case .folder(let f) = self { return f.children }
        return nil
    }
}

public struct TrashItem: Identifiable, Codable, Hashable {
    public let id: UUID
    public var name: String
    public var originalRelativePath: String
    public var trashedAt: Date
    public var isFolder: Bool
}

public struct SearchResult: Identifiable, Hashable {
    public var id: URL { url }
    public var url: URL
    public var title: String
    public var snippet: String
}

public enum StoreError: Error, Equatable {
    case notInWorkspace(URL)
    case notFound(URL)
    /// A path in the workspace's trash that leads outside the workspace.
    case unsafePath(URL)
}

extension StoreError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notInWorkspace(let u): "“\(u.lastPathComponent)” isn’t in this workspace."
        case .notFound(let u): "“\(u.lastPathComponent)” couldn’t be found."
        case .unsafePath(let u): "“\(u.lastPathComponent)” points outside this workspace, so Nibble left it alone."
        }
    }
}

/// A collapsed list item as persisted in sidecar metadata: its line index and text,
/// so it can be re-found best-effort after external edits.
public struct CollapsedLine: Codable, Equatable, Hashable, Sendable {
    public var line: Int
    public var text: String
    public init(line: Int, text: String) { self.line = line; self.text = text }
}
