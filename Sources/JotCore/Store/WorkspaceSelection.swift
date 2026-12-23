import Foundation

/// Which workspace a surface (the popover, one main window) shows. Every surface keeps its own.
public enum WorkspaceSelection {
    /// `id` while it still names a workspace; otherwise (removed, or never set) the first one,
    /// or nil when there are none.
    public static func resolve(_ id: UUID?, in workspaces: [Workspace]) -> UUID? {
        if let id, workspaces.contains(where: { $0.id == id }) { return id }
        return workspaces.first?.id
    }
}
