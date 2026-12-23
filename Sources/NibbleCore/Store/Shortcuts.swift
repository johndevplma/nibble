import Foundation

/// A key plus modifiers. `key` is the unshifted character in lower case ("b", "\\") or the name of
/// a special key ("left", "f5", …), so it reads the same in preferences on every keyboard.
public struct KeyCombo: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    public let key: String
    public let modifiers: Modifiers

    public init(_ key: String, _ modifiers: Modifiers = .command) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    /// In the order macOS shows them: ⌃⌥⇧⌘.
    private static let parts: [(Modifiers, id: String, symbol: String, name: String)] = [
        (.control, "ctrl", "⌃", "Control"), (.option, "opt", "⌥", "Option"),
        (.shift, "shift", "⇧", "Shift"), (.command, "cmd", "⌘", "Command"),
    ]
    private static let special: [String: (symbol: String, name: String)] = [
        "left": ("←", "Left Arrow"), "right": ("→", "Right Arrow"), "up": ("↑", "Up Arrow"), "down": ("↓", "Down Arrow"),
        "return": ("↩", "Return"), "tab": ("⇥", "Tab"), "space": ("Space", "Space"), "delete": ("⌫", "Delete"),
        "forwarddelete": ("⌦", "Forward Delete"), "escape": ("⎋", "Escape"),
        "home": ("↖", "Home"), "end": ("↘", "End"), "pageup": ("⇞", "Page Up"), "pagedown": ("⇟", "Page Down"),
    ]

    public static let arrowKeys: Set<String> = ["left", "right", "up", "down"]
    public var isFunctionKey: Bool {
        guard key.count > 1, key.first == "f", let n = Int(key.dropFirst()) else { return false }
        return (1...20).contains(n)
    }

    /// "⌥⌘N"
    public var display: String {
        Self.parts.filter { modifiers.contains($0.0) }.map(\.symbol).joined() + (Self.special[key]?.symbol ?? key.uppercased())
    }
    /// "Option Command N", for VoiceOver.
    public var spoken: String {
        (Self.parts.filter { modifiers.contains($0.0) }.map(\.name) + [Self.special[key]?.name ?? key.uppercased()]).joined(separator: " ")
    }

    /// "opt+cmd+n". The key comes last, so "+" itself is a valid key.
    public var stored: String {
        (Self.parts.filter { modifiers.contains($0.0) }.map(\.id) + [key]).joined(separator: "+")
    }
    public init?(stored: String) {
        var rest = Substring(stored)
        var mods: Modifiers = []
        for p in Self.parts where rest.hasPrefix(p.id + "+") {
            mods.insert(p.0)
            rest = rest.dropFirst(p.id.count + 1)
        }
        self.init(String(rest), mods)
        guard key.count == 1 || Self.special[key] != nil || isFunctionKey else { return nil }
    }
}

/// Every command whose shortcut can be changed in Settings → Shortcuts.
public enum ShortcutAction: String, CaseIterable, Sendable {
    case newNote, newFolder, newWindow, openMainWindow, focusMode, backToNotes
    case bold, italic, strikethrough, link, checkbox, codeBlock, quote, copyBlock, pastePlain
    case addColumn, removeColumn, nextColumn, previousColumn

    public var title: String {
        switch self {
        case .newNote: "New Note"
        case .newFolder: "New Folder"
        case .newWindow: "New Window"
        case .openMainWindow: "Open Main Window"
        case .focusMode: "Focus Mode"
        case .backToNotes: "Back to Notes"
        case .bold: "Bold"
        case .italic: "Italic"
        case .strikethrough: "Strikethrough"
        case .link: "Link"
        case .checkbox: "Checkbox"
        case .codeBlock: "Code Block"
        case .quote: "Quote"
        case .copyBlock: "Copy Block"
        case .pastePlain: "Paste as Plain Text"
        case .addColumn: "Add Column"
        case .removeColumn: "Remove Column"
        case .nextColumn: "Next Column"
        case .previousColumn: "Previous Column"
        }
    }

    public var defaultCombo: KeyCombo? {
        switch self {
        case .newNote: KeyCombo("n")
        case .newFolder: KeyCombo("n", [.command, .option])
        case .newWindow: KeyCombo("n", [.command, .shift])
        case .openMainWindow: KeyCombo("0")
        case .focusMode: KeyCombo("f", [.command, .control])
        case .backToNotes: KeyCombo("[")
        case .bold: KeyCombo("b")
        case .italic: KeyCombo("i")
        case .strikethrough: KeyCombo("x", [.command, .shift])
        case .link: KeyCombo("k")
        case .checkbox: KeyCombo("l")
        case .codeBlock: KeyCombo("c", [.command, .option])
        case .quote: KeyCombo("'")
        case .copyBlock: KeyCombo("c", [.command, .option, .shift])
        case .pastePlain: KeyCombo("v", [.command, .shift])
        case .addColumn: KeyCombo("\\", [.command, .option])
        case .removeColumn: nil
        case .nextColumn: KeyCombo("right", [.control, .option])
        case .previousColumn: KeyCombo("left", [.control, .option])
        }
    }
}

/// The shortcuts in use: the defaults plus the user's changes. Only changes are saved, so
/// untouched commands follow any later change of the defaults.
public struct ShortcutMap: Equatable, Sendable {
    public static let defaultsKey = "nibble.shortcuts"

    /// `.some(nil)` = the user removed the shortcut.
    private var changes: [ShortcutAction: KeyCombo?] = [:]

    public init() {}

    public subscript(action: ShortcutAction) -> KeyCombo? {
        if let changed = changes[action] { return changed }
        return action.defaultCombo
    }

    public func isCustomized(_ action: ShortcutAction) -> Bool { changes[action] != nil }
    public var hasChanges: Bool { !changes.isEmpty }

    public func action(for combo: KeyCombo) -> ShortcutAction? {
        ShortcutAction.allCases.first { self[$0] == combo }
    }

    /// Gives `action` the shortcut (nil removes it) and takes it away from any other command.
    public mutating func set(_ combo: KeyCombo?, for action: ShortcutAction) {
        if let combo {
            for other in ShortcutAction.allCases where other != action && self[other] == combo { store(nil, for: other) }
        }
        store(combo, for: action)
    }

    private mutating func store(_ combo: KeyCombo?, for action: ShortcutAction) {
        if combo == action.defaultCombo { changes.removeValue(forKey: action) } else { changes.updateValue(combo, forKey: action) }
    }

    // MARK: Checking a typed shortcut

    public enum Problem: Equatable, Sendable {
        /// Would get in the way of typing (no ⌘, and not ⌃⌥ or a function key).
        case needsModifier
        /// Always means something else in Nibble or macOS.
        case reserved(String)
        /// Another command uses it; it can be taken over.
        case used(ShortcutAction)
    }

    public func problem(with combo: KeyCombo, for action: ShortcutAction) -> Problem? {
        if !combo.isFunctionKey, !combo.modifiers.contains(.command), !combo.modifiers.isSuperset(of: [.control, .option]) {
            return .needsModifier
        }
        if let name = Self.reserved[combo] { return .reserved(name) }
        if let other = self.action(for: combo), other != action { return .used(other) }
        return nil
    }

    private static let reserved: [KeyCombo: String] = {
        var r: [KeyCombo: String] = [
            KeyCombo("q"): "Quit", KeyCombo("w"): "Close Window", KeyCombo("h"): "Hide Nibble", KeyCombo("m"): "Minimize",
            KeyCombo(","): "Settings", KeyCombo("/", [.command, .shift]): "Help", KeyCombo("`"): "switching windows",
            KeyCombo("h", [.command, .option]): "Hide Others", KeyCombo("w", [.command, .option]): "Close All",
            KeyCombo("m", [.command, .option]): "Minimize All",
            KeyCombo("c"): "Copy", KeyCombo("v"): "Paste", KeyCombo("x"): "Cut", KeyCombo("a"): "Select All",
            KeyCombo("z"): "Undo", KeyCombo("z", [.command, .shift]): "Redo",
            KeyCombo("v", [.command, .option, .shift]): "Paste and Match Style",
            KeyCombo("space"): "Spotlight", KeyCombo("space", [.command, .option]): "Finder search",
            KeyCombo("space", [.command, .control]): "Emoji & Symbols",
            KeyCombo("tab"): "switching apps", KeyCombo("tab", [.command, .shift]): "switching apps",
            KeyCombo("q", [.command, .control]): "Lock Screen", KeyCombo("q", [.command, .shift]): "Log Out",
            KeyCombo("q", [.command, .option]): "Quit", KeyCombo("escape", [.command, .option]): "Force Quit",
            KeyCombo("delete"): "deleting text",
        ]
        for n in 1...9 { r[KeyCombo("\(n)")] = "switching workspaces" }
        for n in 3...5 { r[KeyCombo("\(n)", [.command, .shift])] = "screenshots" }
        for k in KeyCombo.arrowKeys {
            r[KeyCombo(k)] = "moving in text"
            r[KeyCombo(k, [.command, .shift])] = "selecting text"
        }
        return r
    }()

    // MARK: Saving

    /// Unknown commands and unreadable, unusable or duplicate shortcuts are ignored.
    public static func load(from defaults: UserDefaults) -> ShortcutMap {
        var map = ShortcutMap()
        let saved = defaults.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        // Removals first: they free the shortcuts that other commands took over.
        for action in ShortcutAction.allCases where saved[action.rawValue] == "" { map.store(nil, for: action) }
        var custom: [ShortcutAction: KeyCombo] = [:]
        for action in ShortcutAction.allCases {
            if let combo = saved[action.rawValue].flatMap(KeyCombo.init(stored:)) { custom[action] = combo }
        }
        // All at once, so commands that swapped shortcuts don't clash halfway.
        for (action, combo) in custom { map.store(combo, for: action) }
        for action in ShortcutAction.allCases where custom[action] != nil {
            if map.problem(with: custom[action]!, for: action) != nil { map.changes.removeValue(forKey: action) }
        }
        return map
    }

    public func save(to defaults: UserDefaults) {
        guard hasChanges else { defaults.removeObject(forKey: Self.defaultsKey); return }
        defaults.set(Dictionary(uniqueKeysWithValues: changes.map { ($0.key.rawValue, $0.value?.stored ?? "") }), forKey: Self.defaultsKey)
    }
}
