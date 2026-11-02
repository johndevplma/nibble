import AppKit
import JotCore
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
                PopoverNoteView(model: model, document: doc,
                                back: { model.leavePopoverNote(doc); state.document = nil },
                                openInApp: { openInApp(doc.url) })
            } else {
                PopoverListView(model: model, state: state, openInApp: openInApp, openSettings: openSettings)
            }
        }
        .frame(width: 380, height: 540)
        .onChange(of: state.document?.url) { _, url in
            // The note was trashed from the main window: leave it.
            if let url, url.path.contains("/.trash/") { state.document = nil }
        }
        .onChange(of: store.currentWorkspaceID) { _, _ in
            // Workspace switch (header menu or ⌘1–⌘9): leave a note from another workspace.
            if let d = state.document, d.workspaceID != store.currentWorkspaceID { model.leavePopoverNote(d); state.document = nil }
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
        let notes = store.currentWorkspace == nil ? [] : store.recentNotes(limit: 50)
        Group {
            if store.currentWorkspace == nil {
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
                if let ws = store.currentWorkspace {
                    // Custom glass capsule: a `.button`-style Menu label drops the colored dot.
                    Menu {
                        WorkspaceMenuItems(model: model)
                    } label: {
                        Text(ws.name).lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(Color(nsColor: Brand.ink))
                    .fixedSize()
                    .padding(.leading, 22)
                    .padding(.trailing, 10)
                    .frame(height: 28)
                    .overlay(alignment: .leading) { AccentDot(accent: ws.resolvedAccent).padding(.leading, 11) }
                    .glassEffect(.regular, in: .capsule)
                    .help("Switch workspace")
                    .accessibilityLabel("Workspace: \(ws.name)")
                } else {
                    Text("Jot").font(.headline).padding(.leading, 6)
                }
                Spacer(minLength: 0)
                if store.currentWorkspace != nil {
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
        .tint(model.accentColor)   // the one tinted control: the primary action
        .keyboardShortcut("n")
        .help("New note in \(store.currentWorkspace?.name ?? "this workspace") (⌘N)")
    }

    private func newNote() {
        guard let id = store.currentWorkspaceID else { return }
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
                        NoteRow(note: note, highlighted: highlighted == note.url, accent: model.accentColor)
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
            .tint(model.accentColor)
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
            Text("Open Jot to choose a folder for your notes.")
        } actions: {
            Button { openInApp(nil) } label: {
                Text("Open Jot").foregroundStyle(Color(nsColor: Brand.onAccent))
            }
                .buttonStyle(.borderedProminent)
                .tint(model.accentColor)
                .focused($listFocused)
        }
    }

    private var emptyWorkspace: some View {
        ContentUnavailableView {
            Label("No Notes Yet", systemImage: "note.text")
        } description: {
            Text("Notes in \(store.currentWorkspace?.name ?? "this workspace") appear here, newest first.")
        } actions: {
            Button(action: newNote) {
                Text("New Note").foregroundStyle(Color(nsColor: Brand.onAccent))
            }
                .buttonStyle(.borderedProminent)
                .tint(model.accentColor)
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
    let model: AppModel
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
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Back to notes")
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
            NoteEditorHost(model: model, document: document, isPopover: true, focusOnLoad: true)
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
        menu.addItem(NSMenuItem(title: "Quit Jot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        NSMenu.popUpContextMenu(menu, with: event, for: view)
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
