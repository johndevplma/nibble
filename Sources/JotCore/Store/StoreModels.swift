import Foundation

public struct Workspace: Identifiable, Codable, Hashable {
    public let id: UUID
    public var url: URL
    public var name: String { url.lastPathComponent }
    public init(id: UUID = UUID(), url: URL) { self.id = id; self.url = url }
}

public struct FolderItem: Hashable {
    public var url: URL
    public var name: String
    public var children: [TreeNode]
}

public struct NoteItem: Hashable {
    public var url: URL
    public var title: String
    public var modified: Date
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
}

/// A collapsed list item as persisted in sidecar metadata: its line index and text,
/// so it can be re-found best-effort after external edits.
public struct CollapsedLine: Codable, Equatable, Hashable, Sendable {
    public var line: Int
    public var text: String
    public init(line: Int, text: String) { self.line = line; self.text = text }
}
