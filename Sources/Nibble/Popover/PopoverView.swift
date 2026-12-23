import AppKit
import NibbleCore
import SwiftUI

/// Menu bar popover: recent notes on paper under a floating glass header, or one note in the
/// shared paper editor. Liquid Glass is used only for the header controls (navigation layer);
/// the whole surface underneath is opaque paper, so glass never sits on the popover's own material.
struct PopoverView: View {
    let model: AppModel
    @Bindable var state: PopoverState
    let openInApp: (URL?) -> Void
    let openSettings: () -> Void

    private var store: NoteStore { model.store }

    var body: some View {
        ZStack {
            Color(nsColor: Brand.paper).ignoresSafeArea()
            if let doc = state.document {
                PopoverNoteView(state: state, document: doc,
                                back: { model.leavePopoverNote(doc); state.document = nil },
                                openInApp: { openInApp(doc.url) })
            } else {
                PopoverListView(model: model, state: state, openInApp: openInApp, openSettings: openSettings)
            }
        }
        .frame(width: 380, height: 540)
        .onChange(of: state.document?.url) { _, url in
            // The note was trashed from a main window: leave it.
            if let url, url.path.contains("/.trash/") { state.document = nil }
        }
        .onChange(of: state.currentWorkspaceID) { _, _ in
            // The popover's workspace changed (header menu, ⌘1–⌘9, removed): leave a note from another workspace.
            if let d = state.document, d.workspaceID != state.currentWorkspaceID { model.leavePopoverNote(d); state.document = nil }
        }
    }
}

// MARK: - Note list

private struct PopoverListView: View {
    let model: AppModel
    let state: PopoverState
    let openInApp: (URL?) -> Void
    let openSettings: () -> Void

    @State private var highlighted: URL?
    @FocusState private var listFocused: Bool

    private var store: NoteStore { model.store }

    var body: some View {
        let notes = state.currentWorkspaceID.map { store.recentNotes(in: $0, limit: 50) } ?? []
        Group {
            if state.currentWorkspace == nil {
                noWorkspace
            } else if notes.isEmpty {
                emptyWorkspace
            } else {
                list(notes)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .defaultFocus($listFocused, true)
        .onAppear {
            // Start in the list (or on the empty state's action), not on the first header control,
            // so arrows and Return work at once.
            DispatchQueue.main.async { listFocused = true }
        }
    }

    // MARK: Header (glass)

    private var header: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if let ws = state.currentWorkspace {
                    // Custom glass capsule with the colored dot. The menu is an AppKit menu: a
                    // SwiftUI Menu in glass in the popover opened and closed again on the same click.
                    Button { WorkspaceSwitcherMenu.show(state: state) } label: {
                        HStack(spacing: 4) {
                            Text(ws.name).lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(Color(nsColor: Brand.ink))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .padding(.leading, 22)
                    .padding(.trailing, 10)
                    .frame(height: 28)
                    .overlay(alignment: .leading) { AccentDot(color: ws.accentColor, name: ws.accentName).padding(.leading, 11) }
                    .glassEffect(.regular, in: .capsule)
                    .help("Switch workspace")
                    .accessibilityLabel("Workspace: \(ws.name)")
                } else {
                    Text("Nibble").font(.headline).padding(.leading, 6)
                }
                WorkspaceShortcuts(state: state)
                Spacer(minLength: 0)
                if state.currentWorkspace != nil {
                    newNoteButton
                }
                Button { openInApp(nil) } label: {
                    Image(systemName: "macwindow").frame(width: 16, height: 16)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("Open in app")
                .accessibilityLabel("Open in app")
                // An AppKit menu: a SwiftUI Menu inside interactive glass in the popover opened and
                // closed again on the same click.
                Button { MoreMenu.show(openSettings: openSettings) } label: {
                    Image(systemName: "ellipsis").frame(width: 16, height: 16)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("More")
                .accessibilityLabel("More")
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var newNoteButton: some View {
        Button(action: newNote) {
            NewNoteIcon()
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        .accessibilityLabel("New Note")
        .tint(state.accentColor)   // the one tinted control: the primary action
        .keyboardShortcut(state.app.settings.keyboardShortcut(.newNote))
        .help(state.app.settings.help("New note in \(state.currentWorkspace?.name ?? "this workspace")", .newNote))
    }

    private func newNote() {
        guard let id = state.currentWorkspaceID else { return }
        do {
            state.document = try store.newNoteDocument(inWorkspace: id)
        } catch {
            NSSound.beep()
        }
    }

    // MARK: List

    private func list(_ notes: [NoteSummary]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(notes) { note in
                        NoteRow(note: note, highlighted: highlighted == note.url, accent: state.accentColor)
                            .id(note.url)
                            .onHover { inside in
                                if inside { highlighted = note.url } else if highlighted == note.url { highlighted = nil }
                            }
                            .onTapGesture { open(note.url) }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { open(note.url) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .tint(state.accentColor)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1, in: notes, proxy); return .handled }
            .onKeyPress(.upArrow) { move(-1, in: notes, proxy); return .handled }
            .onKeyPress(.return) {
                guard let h = highlighted else { return .ignored }
                open(h); return .handled
            }

        }
    }

    private func move(_ delta: Int, in notes: [NoteSummary], _ proxy: ScrollViewProxy) {
        guard !notes.isEmpty else { return }
        let i = highlighted.flatMap { h in notes.firstIndex { $0.url == h } }
        let next = i.map { min(max($0 + delta, 0), notes.count - 1) } ?? (delta > 0 ? 0 : notes.count - 1)
        highlighted = notes[next].url
        proxy.scrollTo(notes[next].url)
    }

    private func open(_ url: URL) {
        state.document = store.document(for: url)
    }

    // MARK: Empty states

    private var noWorkspace: some View {
        ContentUnavailableView {
            Label("No Workspace", systemImage: "folder.badge.plus")
        } description: {
            Text("Open Nibble to choose a folder for your notes.")
        } actions: {
            Button { openInApp(nil) } label: {
                Text("Open Nibble").foregroundStyle(Color(nsColor: Brand.onAccent))
            }
                .buttonStyle(.borderedProminent)
                .tint(state.accentColor)
                .focused($listFocused)
        }
    }

    private var emptyWorkspace: some View {
        ContentUnavailableView {
            Label("No Notes Yet", systemImage: "note.text")
        } description: {
            Text("Notes in \(state.currentWorkspace?.name ?? "this workspace") appear here, newest first.")
        } actions: {
            Button(action: newNote) {
                Text("New Note").foregroundStyle(Color(nsColor: Brand.onAccent))
            }
                .buttonStyle(.borderedProminent)
                .tint(state.accentColor)
                .focused($listFocused)
        }
    }
}

/// One recent note: title and date, then a one-line snippet. Hover or arrow-key selection
/// draws a soft accent fill.
private struct NoteRow: View {
    let note: NoteSummary
    let highlighted: Bool
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(note.title.isEmpty ? "Untitled" : note.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(nsColor: Brand.ink))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(NoteDateFormat.string(for: note.modified))
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: Brand.inkSecondary))
                    .monospacedDigit()
                    .layoutPriority(1)
            }
            Text(snippetLine)
                .font(.callout)
                .foregroundStyle(Color(nsColor: Brand.inkSecondary))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(highlighted ? accent.opacity(0.14) : .clear)
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var snippetLine: String {
        let s = note.snippet.isEmpty ? "No additional text" : note.snippet
        return note.folder.isEmpty ? s : "\(note.folder) — \(s)"
    }
}

// MARK: - Note

private struct PopoverNoteView: View {
    let state: PopoverState
    let document: NoteDocument
    let back: () -> Void
    let openInApp: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: back) {
                        Image(systemName: "chevron.left").frame(width: 16, height: 16)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .keyboardShortcut(state.app.settings.keyboardShortcut(.backToNotes))
                    .help(state.app.settings.help("Back to notes", .backToNotes))
                    .accessibilityLabel("Back to notes")
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Color(nsColor: Brand.ink))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: openInApp) {
                        Image(systemName: "macwindow").frame(width: 16, height: 16)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .help("Open in app")
                    .accessibilityLabel("Open in app")
                }
                .controlSize(.large)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            NoteEditorHost(model: state, document: document, isPopover: true, focusOnLoad: true)
            NoteProblemBar(document: document)
        }
        .background(Color(nsColor: Brand.paper))
    }

    /// The first line as typed (the file is renamed to it on save), so a new note's title shows live.
    private var title: String {
        let first = document.text.prefix { $0 != "\n" }
        let t = NoteListing.plain(String(first))
        return t.isEmpty ? "New Note" : t
    }
}

/// Shows a popover menu under the pointer once Nibble is the active app. The status item click
/// asks for activation, but since macOS 14 it is cooperative and can land late, so the first click
/// inside the popover may be the one that activates Nibble, and that activation closes a menu opened
/// on the same click. So: if Nibble isn't active yet, activate and open the menu once it is.
@MainActor
enum PopoverMenu {
    private static var waiting: NSObjectProtocol?

    static func present(_ menu: NSMenu, event: NSEvent, in view: NSView) {
        let point = view.convert(event.locationInWindow, from: nil)
        if NSApp.isActive {
            menu.popUp(positioning: nil, at: point, in: view)
            return
        }
        cancelWaiting()
        var shown = false
        let open = { [weak view] in
            guard !shown, let view, view.window?.isVisible == true else { return }
            shown = true
            cancelWaiting()
            menu.popUp(positioning: nil, at: point, in: view)
        }
        waiting = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            // Let the activation finish (window ordering, key window) before tracking the menu.
            DispatchQueue.main.async { MainActor.assumeIsolated { open() } }
        }
        NSApp.activate()
        view.window?.makeKey()
        // If activation never arrives, open anyway rather than swallowing the click.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { open() } }
    }

    private static func cancelWaiting() {
        if let w = waiting { NotificationCenter.default.removeObserver(w); waiting = nil }
    }
}

/// The popover's workspace switcher as a native menu under the pointer: workspaces (the popover's
/// own checked, ⌘1–⌘9 shown) and a Color submenu for it. Switching changes only the popover.
@MainActor
enum WorkspaceSwitcherMenu {
    @MainActor private final class Target: NSObject {
        let state: PopoverState
        init(_ state: PopoverState) { self.state = state }
        @objc func select(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? UUID else { return }
            state.selectWorkspace(id)
        }
        @objc func color(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let a = WorkspaceAccent(rawValue: raw),
                  let id = state.currentWorkspaceID else { return }
            state.store.setAccent(a, forWorkspace: id)
        }
    }
    private static var target: Target?

    static func show(state: PopoverState) {
        guard let event = NSApp.currentEvent, let view = event.window?.contentView else { return }
        let t = Target(state)
        target = t
        let store = state.store
        let menu = NSMenu()
        for (i, ws) in store.workspaces.enumerated() {
            let item = NSMenuItem(title: ws.name, action: #selector(Target.select(_:)), keyEquivalent: i < 9 ? "\(i + 1)" : "")
            item.keyEquivalentModifierMask = .command
            item.target = t
            item.representedObject = ws.id
            item.image = ws.swatchImage()
            item.state = ws.id == state.currentWorkspaceID ? .on : .off
            menu.addItem(item)
        }
        if let cur = state.currentWorkspace {
            menu.addItem(.separator())
            let colors = NSMenu()
            for a in WorkspaceAccent.allCases {
                let item = NSMenuItem(title: a.displayName, action: #selector(Target.color(_:)), keyEquivalent: "")
                item.target = t
                item.representedObject = a.rawValue
                item.image = a.swatchImage()
                item.state = cur.customColor == nil && cur.resolvedAccent == a ? .on : .off
                colors.addItem(item)
            }
            let colorItem = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
            colorItem.submenu = colors
            menu.addItem(colorItem)
        }
        PopoverMenu.present(menu, event: event, in: view)
    }
}

/// ⌘1–⌘9 switch the popover's workspace (the switcher menu is only built when opened).
private struct WorkspaceShortcuts: View {
    let state: PopoverState
    var body: some View {
        ZStack {
            ForEach(Array(state.store.workspaces.prefix(9).enumerated()), id: \.element.id) { i, ws in
                Button("") { state.selectWorkspace(ws.id) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// The popover's "More" menu (Settings…, Quit), shown as a native menu under the pointer.
@MainActor
enum MoreMenu {
    private final class Target: NSObject {
        let openSettings: () -> Void
        init(_ openSettings: @escaping () -> Void) { self.openSettings = openSettings }
        @objc func settings(_ sender: Any?) { openSettings() }
    }
    private static var target: Target?

    static func show(openSettings: @escaping () -> Void) {
        guard let event = NSApp.currentEvent, let view = event.window?.contentView else { return }
        let t = Target(openSettings)
        target = t
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Settings…", action: #selector(Target.settings(_:)), keyEquivalent: ",")
        settings.target = t
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Nibble", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        PopoverMenu.present(menu, event: event, in: view)
    }
}

/// New Note glyph: OnAccent on the accent fill; secondary when the window is inactive and the
/// prominent glass drops its tint (a white glyph would vanish on the pale fill).
private struct NewNoteIcon: View {
    @Environment(\.controlActiveState) private var active
    var body: some View {
        Image(systemName: "square.and.pencil")
            .foregroundStyle(active == .inactive ? Color.secondary : Color(nsColor: Brand.onAccent))
            .frame(width: 16, height: 16)
    }
}
