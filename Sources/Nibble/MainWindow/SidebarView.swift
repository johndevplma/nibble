import AppKit
import NibbleCore
import SwiftUI

/// The one sidebar (system glass): workspace switcher, then All Notes, Trash and the folder
/// tree in one section, then the notes in the selected scope (or search results / Trash items).
struct SidebarView: View {
    let model: WindowModel
    private var actions: MainActions { model.mainActions }
    private var store: NoteStore { model.store }

    var body: some View {
        let ws = model.currentWorkspace
        // No List selection: the system draws sidebar selection in the system accent color
        // (and grey when inactive). Rows draw their own accent pill instead.
        List {
            if let ws {
                let nodes = store.trees[ws.id] ?? []
                Section {
                    SidebarRow(title: "All Notes", symbol: "note.text", item: .allNotes, model: model,
                               badge: Self.noteCount(nodes))
                    SidebarRow(title: "Trash", symbol: "trash", item: .trash, model: model)
                        .contextMenu {
                            Button("Empty Trash…") { actions.confirmEmptyTrash = true }
                        }
                    FolderTreeRow(name: ws.name, url: ws.url, children: nodes, isRoot: true, model: model)
                }
                Section {
                    if model.showingTrash, model.searchText.isEmpty {
                        TrashListView(model: model)
                    } else {
                        NoteListView(model: model)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .safeAreaInset(edge: .top, spacing: 0) {
            WorkspaceSwitcher(model: model)
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 6)
        }
        .alert(removeTitle, isPresented: Binding(get: { actions.workspaceToRemove != nil },
                                                 set: { if !$0 { actions.workspaceToRemove = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                if let ws = actions.workspaceToRemove { actions.removeWorkspace(model, ws) }
            }
        } message: {
            Text("The folder and its notes stay on your disk. You can add it again anytime.")
        }
    }

    private var removeTitle: String {
        "Remove “\(actions.workspaceToRemove?.name ?? "")” from Nibble?"
    }

    static func noteCount(_ nodes: [TreeNode]) -> Int {
        nodes.reduce(0) { n, node in
            switch node {
            case .note: n + 1
            case .folder(let f): n + noteCount(f.children)
            }
        }
    }
}

/// A sidebar row: label plus the accent selection pill; a click selects it.
struct SidebarRow: View {
    let title: String
    let symbol: String
    let item: SidebarItem
    let model: WindowModel
    var badge: Int? = nil

    var body: some View {
        let selected = model.mainActions.isSelected(model, item)
        HStack(spacing: 6) {
            Label {
                Text(title).lineLimit(1).truncationMode(.tail)
            } icon: {
                Image(systemName: symbol).foregroundStyle(selected ? Color.onAccent : .secondary)
            }
            Spacer(minLength: 4)
            if let badge {
                Text("\(badge)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.onAccent.opacity(0.85) : .secondary)
            }
        }
        .sidebarSelectable(item, model: model)
    }
}

extension View {
    /// Click to select; the selected row gets an accent pill with OnAccent text and icon.
    func sidebarSelectable(_ item: SidebarItem, model: WindowModel) -> some View {
        modifier(SidebarSelectable(item: item, model: model))
    }
}

struct SidebarSelectable: ViewModifier {
    let item: SidebarItem
    let model: WindowModel

    func body(content: Content) -> some View {
        let selected = model.mainActions.isSelected(model, item)
        content
            .foregroundStyle(selected ? Color.onAccent : Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { model.mainActions.select(model, item) }
            .listRowBackground(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? model.accentColor : .clear)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 1)
            )
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.mainActions.select(model, item) }
    }
}

/// One folder with its subfolders (notes live in the note list, not the sidebar).
struct FolderTreeRow: View {
    let name: String
    let url: URL
    let children: [TreeNode]
    var isRoot = false
    let model: WindowModel

    private var actions: MainActions { model.mainActions }
    private var subfolders: [FolderItem] { children.compactMap { if case .folder(let f) = $0 { return f }; return nil } }

    var body: some View {
        if subfolders.isEmpty {
            label
        } else {
            DisclosureGroup(isExpanded: Binding(
                get: { !actions.collapsedFolders.contains(url.path) },
                set: { if $0 { actions.collapsedFolders.remove(url.path) } else { actions.collapsedFolders.insert(url.path) } }
            )) {
                ForEach(subfolders, id: \.url) { f in
                    FolderTreeRow(name: f.name, url: f.url, children: f.children, model: model)
                }
            } label: {
                label
            }
        }
    }

    private var iconStyle: Color {
        actions.isSelected(model, .folder(url.path)) ? .onAccent : Color(nsColor: .secondaryLabelColor)
    }

    @ViewBuilder private var label: some View {
        Group {
            if actions.renamingPath == url.path, !isRoot {
                Label {
                    InlineRenameField(initial: name,
                                      commit: { actions.commitFolderRename(model, url, to: $0) },
                                      cancel: { actions.cancelRename() })
                } icon: {
                    Image(systemName: "folder").foregroundStyle(iconStyle)
                }
            } else {
                Label {
                    Text(name).lineLimit(1).truncationMode(.tail)
                } icon: {
                    Image(systemName: "folder").foregroundStyle(iconStyle)
                }
            }
        }
        .sidebarSelectable(.folder(url.path), model: model)
        .contextMenu { menu }
    }

    @ViewBuilder private var menu: some View {
        Button("New Note") { actions.newNote(model, in: url) }
        Button("New Folder") { actions.newFolder(model, in: url) }
        if isRoot {
            Divider()
            Button("Show in Finder") { actions.revealInFinder(url) }
        } else {
            Divider()
            Button("Rename") { actions.renamingPath = url.path }
            MoveToMenu(item: url, model: model)
            Button("Show in Finder") { actions.revealInFinder(url) }
            Divider()
            Button("Move to Trash") { actions.trash(model, url) }
        }
    }
}

/// Current workspace (accent dot + name) as a menu: switch (⌘1–⌘9), color, add, reorder, remove.
struct WorkspaceSwitcher: View {
    let model: WindowModel

    var body: some View {
        let actions = model.mainActions
        Menu {
            WorkspaceMenuItems(model: model,
                               onSwitch: { _ in },
                               onAdd: { actions.addWorkspace(model) },
                               onRemove: { actions.workspaceToRemove = $0 })
        } label: {
            HStack(spacing: 8) {
                AccentDot(color: model.accentColor, name: model.accentName, size: 10)
                Text(model.currentWorkspace?.name ?? "Choose Workspace")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .focusEffectDisabled()
        .help("Switch workspace (⌘1–⌘9)")
        .accessibilityLabel("Workspace: \(model.currentWorkspace?.name ?? "none")")
    }
}
