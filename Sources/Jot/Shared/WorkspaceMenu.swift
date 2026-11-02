import AppKit
import JotCore
import SwiftUI

/// Menu items shared by the main-window switcher and the popover header: workspaces with their
/// accent dots and ⌘1–⌘9, a Color submenu for the current workspace, and (main window only)
/// add / reorder / remove.
struct WorkspaceMenuItems: View {
    let model: AppModel
    /// Called after switching (the popover leaves an open note from another workspace).
    var onSwitch: (Workspace) -> Void = { _ in }
    /// nil hides workspace management (popover).
    var onAdd: (() -> Void)? = nil
    var onRemove: ((Workspace) -> Void)? = nil

    private var store: NoteStore { model.store }

    var body: some View {
        ForEach(Array(store.workspaces.enumerated()), id: \.element.id) { i, ws in
            Toggle(isOn: Binding(get: { ws.id == store.currentWorkspaceID },
                                 set: { _ in store.currentWorkspaceID = ws.id; onSwitch(ws) })) {
                Label { Text(ws.name) } icon: { Image(nsImage: ws.resolvedAccent.swatchImage()) }
            }
            .keyboardShortcut(i < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command) : nil)
        }
        if let cur = store.currentWorkspace {
            Divider()
            AccentPicker(model: model, workspace: cur)
        }
        if let onAdd {
            Divider()
            Button("Add Workspace…", action: onAdd)
            if let cur = store.currentWorkspace, let idx = store.workspaces.firstIndex(of: cur) {
                if store.workspaces.count > 1 {
                    Button("Move Up") { store.moveWorkspace(fromOffsets: [idx], toOffset: idx - 1) }.disabled(idx == 0)
                    Button("Move Down") { store.moveWorkspace(fromOffsets: [idx], toOffset: idx + 2) }
                        .disabled(idx == store.workspaces.count - 1)
                }
                if let onRemove {
                    Divider()
                    Button("Remove “\(cur.name)” from Jot…") { onRemove(cur) }
                }
            }
        }
    }
}

/// "Color" submenu: the curated palette for one workspace.
struct AccentPicker: View {
    let model: AppModel
    let workspace: Workspace

    var body: some View {
        Menu("Color") {
            ForEach(WorkspaceAccent.allCases, id: \.self) { a in
                Toggle(isOn: Binding(get: { workspace.resolvedAccent == a },
                                     set: { _ in model.store.setAccent(a, forWorkspace: workspace.id) })) {
                    Label { Text(a.displayName) } icon: { Image(nsImage: a.swatchImage()) }
                }
            }
        }
    }
}

/// The small accent dot that marks the current workspace.
struct AccentDot: View {
    let accent: WorkspaceAccent
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(accent.color).frame(width: size, height: size)
            .accessibilityLabel("\(accent.displayName) workspace color")
    }
}
