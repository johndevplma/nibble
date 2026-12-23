import AppKit
import NibbleCore
import NibbleEditor
import SwiftUI

// MARK: - Using shortcuts in menus and buttons

extension AppSettings {
    /// For `.keyboardShortcut(_:)`; nil when the user removed the shortcut.
    func keyboardShortcut(_ action: ShortcutAction) -> KeyboardShortcut? {
        guard let combo = shortcuts[action] else { return nil }
        var mods: EventModifiers = []
        if combo.modifiers.contains(.control) { mods.insert(.control) }
        if combo.modifiers.contains(.option) { mods.insert(.option) }
        if combo.modifiers.contains(.shift) { mods.insert(.shift) }
        if combo.modifiers.contains(.command) { mods.insert(.command) }
        // A recorded shortcut is the key the user pressed: don't remap it for their keyboard layout.
        return KeyboardShortcut(KeyEquivalent(combo.character), modifiers: mods,
                                localization: shortcuts.isCustomized(action) ? .custom : .automatic)
    }

    /// "New Note (⌘N)", or just the text without a shortcut.
    func help(_ text: String, _ action: ShortcutAction) -> String {
        shortcuts[action].map { "\(text) (\($0.display))" } ?? text
    }
}

/// A menu command with its current shortcut. (A view, so the menu follows changes in Settings.)
struct CommandButton: View {
    let settings: AppSettings
    let action: ShortcutAction
    var title: String?
    let perform: () -> Void

    init(_ action: ShortcutAction, _ settings: AppSettings, title: String? = nil, perform: @escaping () -> Void) {
        self.action = action
        self.settings = settings
        self.title = title
        self.perform = perform
    }

    /// Sends `selector` to the focused editor.
    init(_ action: ShortcutAction, _ settings: AppSettings, sends selector: Selector) {
        self.init(action, settings) { NSApp.sendAction(selector, to: nil, from: nil) }
    }

    var body: some View {
        Button(title ?? action.title, action: perform)
            .keyboardShortcut(settings.keyboardShortcut(action))
    }
}

/// Puts changed shortcuts on the live menu items. SwiftUI builds them with the right shortcut at
/// launch but doesn't update it afterwards, so the old keys would keep working until a relaunch.
@MainActor enum MenuShortcuts {
    /// Our commands' menu titles (Focus Mode's changes with its state).
    static let titles: [String: ShortcutAction] = {
        var t = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0.title, $0) })
        t["Enter Focus Mode"] = .focusMode
        t["Exit Focus Mode"] = .focusMode
        return t
    }()

    static func apply(_ shortcuts: ShortcutMap) {
        func walk(_ menu: NSMenu) {
            for item in menu.items {
                if let sub = item.submenu { walk(sub); continue }
                guard let action = titles[item.title] else { continue }
                let combo = shortcuts[action]
                item.keyEquivalent = combo.map { String($0.character) } ?? ""
                item.keyEquivalentModifierMask = combo?.modifierFlags ?? []
            }
        }
        if let menu = NSApp?.mainMenu { walk(menu) }
    }
}

// MARK: - Settings → Shortcuts

struct ShortcutSettings: View {
    let model: AppModel
    @State private var recorder = ShortcutRecorder()
    @State private var confirmRestore = false

    private static let groups: [(String, [ShortcutAction])] = [
        ("Notes and Windows", [.newNote, .newFolder, .newWindow, .openMainWindow, .focusMode, .backToNotes]),
        ("Formatting", [.bold, .italic, .strikethrough, .link, .checkbox, .codeBlock, .quote, .copyBlock, .pastePlain]),
        ("Columns", [.addColumn, .removeColumn, .nextColumn, .previousColumn]),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                ForEach(Self.groups, id: \.0) { title, actions in
                    Section(title) {
                        ForEach(actions, id: \.self) { ShortcutRow(settings: model.settings, recorder: recorder, action: $0) }
                    }
                }
            }
            .formStyle(.grouped)
            .defaultScrollAnchor(.top)
            HStack(alignment: .firstTextBaseline) {
                Text("Click a shortcut, then press the new keys.\nDelete removes it. Esc cancels.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 16)
                Button("Restore Defaults…") { recorder.cancel(); confirmRestore = true }
                    .disabled(!model.settings.shortcuts.hasChanges)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(height: 560)
        .onDisappear { recorder.cancel() }
        .confirmationDialog("Restore all shortcuts to their defaults?", isPresented: $confirmRestore) {
            Button("Restore Defaults") { model.settings.shortcuts = ShortcutMap() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your custom shortcuts will be removed.") }
    }
}

private struct ShortcutRow: View {
    let settings: AppSettings
    let recorder: ShortcutRecorder
    let action: ShortcutAction

    private var combo: KeyCombo? { settings.shortcuts[action] }
    private var recording: Bool { recorder.action == action }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            LabeledContent(action.title) {
                HStack(spacing: 6) {
                    if settings.shortcuts.isCustomized(action) {
                        Button { recorder.propose(action.defaultCombo, for: action, settings) } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .buttonStyle(.borderless)
                        .help(action.defaultCombo.map { "Restore \($0.display)" } ?? "Restore the default")
                        .accessibilityLabel("Restore the default shortcut for \(action.title)")
                    }
                    Button { recording ? recorder.cancel() : recorder.start(action, settings) } label: {
                        Text(recording ? "Type shortcut" : combo?.display ?? "None")
                            .foregroundStyle(recording || combo == nil ? .secondary : .primary)
                            .frame(width: 104)
                    }
                    .overlay {
                        if recording { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) }
                    }
                    .accessibilityLabel("\(action.title) shortcut")
                    .accessibilityValue(recording ? "Recording. Type a shortcut." : combo?.spoken ?? "None")
                }
            }
            if let message = recorder.message, message.action == action {
                HStack(spacing: 8) {
                    Text(message.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let combo = message.takeOver {
                        Button("Use Anyway") { recorder.assign(combo, to: action, settings) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

/// Records one shortcut at a time. While recording, every key press in the app goes here, so
/// ⌘W or ⌘N are read as shortcuts instead of running.
@MainActor @Observable
final class ShortcutRecorder {
    struct Message { let action: ShortcutAction; let text: String; var takeOver: KeyCombo? }

    private(set) var action: ShortcutAction?
    private(set) var message: Message?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var resignObserver: Any?

    func start(_ action: ShortcutAction, _ settings: AppSettings) {
        cancel()
        self.action = action
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.action != nil else { return event }
            self.handle(event, settings)
            return nil
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    /// Stops recording and clears any message.
    func cancel() { stop(); message = nil }

    private func stop() {
        action = nil
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
    }

    private func handle(_ event: NSEvent, _ settings: AppSettings) {
        guard let action, !event.isARepeat, let combo = KeyCombo(event: event) else { return }
        if combo.modifiers.isEmpty {
            if combo.key == "escape" { return cancel() }
            if combo.key == "delete" || combo.key == "forwarddelete" { return assign(nil, to: action, settings) }
        }
        propose(combo, for: action, settings)
    }

    /// Assigns the shortcut, or says why it can't be used. Recording goes on after an unusable
    /// one, so the next try needs no click.
    func propose(_ combo: KeyCombo?, for action: ShortcutAction, _ settings: AppSettings) {
        guard let combo else { return assign(nil, to: action, settings) }
        switch settings.shortcuts.problem(with: combo, for: action) {
        case nil:
            if let title = Self.menuItem(using: combo) {
                message = Message(action: action, text: "\(combo.display) is used by “\(title)”. Try another.")
            } else {
                assign(combo, to: action, settings)
            }
        case .needsModifier:
            message = Message(action: action, text: "Include ⌘, or ⌃ and ⌥ together.")
        case .reserved(let use):
            message = Message(action: action, text: "\(combo.display) is reserved for \(use). Try another.")
        case .used(let other):
            stop()
            message = Message(action: action, text: "\(combo.display) is used by \(other.title).", takeOver: combo)
        }
    }

    func assign(_ combo: KeyCombo?, to action: ShortcutAction, _ settings: AppSettings) {
        cancel()
        settings.shortcuts.set(combo, for: action)
    }

    /// A menu command outside our own list (Show Sidebar, Enter Full Screen, …) with this shortcut.
    private static func menuItem(using combo: KeyCombo) -> String? {
        func search(_ menu: NSMenu) -> String? {
            for item in menu.items {
                if let sub = item.submenu, let hit = search(sub) { return hit }
                guard !item.keyEquivalent.isEmpty, MenuShortcuts.titles[item.title] == nil else { continue }
                var mods = item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
                let key = item.keyEquivalent.lowercased()
                if key != item.keyEquivalent { mods.insert(.shift) }   // "S" means ⇧S
                if key == String(combo.character), mods == combo.modifierFlags { return item.title }
            }
            return nil
        }
        return NSApp.mainMenu.flatMap(search)
    }
}
