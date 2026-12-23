import AppKit
import NibbleCore
import SwiftUI

@MainActor extension Color {
    static var paper: Color { Color(nsColor: Brand.paper) }
    static var paperList: Color { Color(nsColor: Brand.paperList) }
}

extension Color {
    static var ink: Color { Color(nsColor: Brand.ink) }
    static var inkSecondary: Color { Color(nsColor: Brand.inkSecondary) }
    static var onAccent: Color { Color(nsColor: Brand.onAccent) }
}

/// Inline name editor for sidebar folders and note-list titles.
/// Return commits, Escape cancels, losing focus commits.
struct InlineRenameField: View {
    let initial: String
    var font: Font = .body
    let commit: (String) -> Void
    let cancel: () -> Void

    @State private var text = ""
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $text)
            .textFieldStyle(.plain)
            .font(font)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 1.5))
            .focused($focused)
            .onSubmit { finish(true) }
            .onExitCommand { finish(false) }
            .onAppear {
                text = initial
                // The row is inserted in the same update that starts renaming: focus on the next turn.
                DispatchQueue.main.async { focused = true }
            }
            .onChange(of: focused) { was, now in
                if was, !now { finish(true) }
            }
            .onDisappear { finish(true) }
    }

    private func finish(_ save: Bool) {
        guard !finished else { return }
        finished = true
        if save { commit(text) } else { cancel() }
    }
}

/// Quiet empty state for paper surfaces: symbol, title, one or two lines, optional primary action.
struct PaperEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var accent: Color = .accentColor
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Color.inkSecondary.opacity(0.7))
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.callout)
                .foregroundStyle(Color.inkSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                AccentButton(title: actionTitle, accent: accent, action: action)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: 300)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The primary action inside paper content: accent fill, OnAccent label (dark text on the
/// light dark-mode accents, white in light mode). Glass is for chrome only.
struct AccentButton: View {
    let title: String
    let accent: Color
    var large = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(Color.onAccent)
                .padding(.horizontal, large ? 6 : 2)
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
        .controlSize(large ? .large : .regular)
    }
}

/// "Move to…" submenu: the workspace top level and every folder (except the item itself and its subtree).
struct MoveToMenu: View {
    let item: URL
    let model: WindowModel

    var body: some View {
        Menu("Move to") {
            if let ws = model.currentWorkspace {
                let current = item.deletingLastPathComponent().path
                ForEach(destinations(ws), id: \.url) { d in
                    Button {
                        model.mainActions.move(model, item, to: d.url)
                    } label: {
                        Text(d.label)
                    }
                    .disabled(d.url.path == current)
                }
            }
        }
    }

    private func destinations(_ ws: Workspace) -> [(label: String, url: URL)] {
        var out: [(String, URL)] = [(ws.name, ws.url)]
        func walk(_ nodes: [TreeNode], _ depth: Int) {
            for case .folder(let f) in nodes {
                if isPath(f.url.path, inside: item.path) { continue }
                out.append((String(repeating: "\u{2003}", count: depth) + f.name, f.url))
                walk(f.children, depth + 1)
            }
        }
        walk(model.store.trees[ws.id] ?? [], 1)
        return out
    }
}

/// Escape leaves focus mode in the main window it was pressed in (unless the editor is composing
/// text or a sheet/popup is up). Installed once for all main windows.
@MainActor
enum FocusModeEscape {
    private static var token: Any?

    static func install(_ app: AppModel) {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak app] e in
            guard let app, e.keyCode == 53, let model = app.windowModel(for: e.window), model.focusMode else { return e }
            let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            guard mods.isEmpty, let w = e.window,
                  w.attachedSheet == nil, (w.childWindows ?? []).isEmpty else { return e }
            if let tv = w.firstResponder as? NSTextView, tv.hasMarkedText() { return e }
            model.focusMode = false
            return nil
        }
    }
}

/// Focus mode collapses the sidebar of a main window's split view (one per window).
@MainActor
final class FocusModeColumns {
    /// Items that were already collapsed before focus mode (left that way on exit).
    private var collapsedBefore: Set<Int> = []

    /// Watches for a column coming back while in focus mode (e.g. the system sidebar button).
    private var expandObserver: NSObjectProtocol?

    /// `onColumnShown` runs once if the user brings a column back while focus mode is on.
    func apply(_ focus: Bool, in window: NSWindow?, onColumnShown: @escaping @MainActor () -> Void = {}) {
        if let o = expandObserver { NotificationCenter.default.removeObserver(o); expandObserver = nil }
        guard let w = window, let root = w.contentView, let svc = Self.splitController(in: root) else { return }
        let items = Array(svc.splitViewItems.dropLast())   // all but the detail column
        if focus {
            collapsedBefore = Set(items.indices.filter { items[$0].isCollapsed })
            dividers = svc.splitView.arrangedSubviews.dropLast().map { $0.frame.maxX }
        }
        let restore = dividers
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.25
            ctx.allowsImplicitAnimation = true
            for (i, item) in items.enumerated() {
                item.animator().isCollapsed = focus ? true : collapsedBefore.contains(i)
            }
        } completionHandler: { [weak self] in
            if focus {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Only touched on the main queue (observer queue: .main).
                    nonisolated(unsafe) let items = items
                    self.expandObserver = NotificationCenter.default.addObserver(
                        forName: NSSplitView.didResizeSubviewsNotification, object: svc.splitView, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self, items.contains(where: { !$0.isCollapsed }) else { return }
                            if let o = self.expandObserver { NotificationCenter.default.removeObserver(o); self.expandObserver = nil }
                            onColumnShown()
                        }
                    }
                }
                return
            }
            // Expanding uses minimum widths: put the dividers back where they were.
            MainActor.assumeIsolated {
                for (i, x) in restore.enumerated() where i < items.count && !items[i].isCollapsed {
                    svc.splitView.setPosition(x, ofDividerAt: i)
                }
            }
        }
    }

    private var dividers: [CGFloat] = []

    private static func splitController(in view: NSView) -> NSSplitViewController? {
        if let sv = view as? NSSplitView, let c = sv.delegate as? NSSplitViewController { return c }
        for sub in view.subviews { if let c = splitController(in: sub) { return c } }
        return nil
    }
}
