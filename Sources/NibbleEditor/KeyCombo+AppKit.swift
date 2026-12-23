import AppKit
import NibbleCore

extension KeyCombo {
    private static let scalars: [String: Int] = {
        var m = ["left": NSLeftArrowFunctionKey, "right": NSRightArrowFunctionKey, "up": NSUpArrowFunctionKey, "down": NSDownArrowFunctionKey,
                 "return": 0x0D, "tab": 0x09, "space": 0x20, "delete": 0x08, "forwarddelete": NSDeleteFunctionKey, "escape": 0x1B,
                 "home": NSHomeFunctionKey, "end": NSEndFunctionKey, "pageup": NSPageUpFunctionKey, "pagedown": NSPageDownFunctionKey]
        for n in 1...20 { m["f\(n)"] = NSF1FunctionKey + n - 1 }
        return m
    }()
    private static let names: [Int: String] = {
        var m = Dictionary(uniqueKeysWithValues: scalars.map { ($0.value, $0.key) })
        m[0x7F] = "delete"; m[0x19] = "tab"; m[0x03] = "return"   // Delete key, Shift-Tab, keypad Enter
        return m
    }()

    /// The character AppKit and SwiftUI use for this key.
    public var character: Character {
        if let s = Self.scalars[key], let u = UnicodeScalar(UInt32(s)) { return Character(u) }
        return key.first ?? " "
    }

    public var modifierFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { f.insert(.control) }
        if modifiers.contains(.option) { f.insert(.option) }
        if modifiers.contains(.shift) { f.insert(.shift) }
        if modifiers.contains(.command) { f.insert(.command) }
        return f
    }

    private init?(characters: String?, flags: NSEvent.ModifierFlags) {
        guard let c = characters, c.count == 1, let u = c.unicodeScalars.first else { return nil }
        var mods: Modifiers = []
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.command) { mods.insert(.command) }
        if let name = Self.names[Int(u.value)] { self.init(name, mods); return }
        guard u.value > 0x20, !(0xF700...0xF8FF).contains(u.value) else { return nil }
        self.init(c, mods)
    }

    /// The shortcut a key press stands for: the key as ⌘ sees it, without Shift (⇧⌘/ is "/", not
    /// "?"), which also gives Latin letters on non-Latin layouts.
    public init?(event: NSEvent) {
        self.init(characters: event.characters(byApplyingModifiers: .command), flags: event.modifierFlags)
    }

    /// Ways to read a key press when looking for a match: the typed character first, then the key.
    static func candidates(for event: NSEvent) -> [KeyCombo] {
        [KeyCombo(characters: event.charactersIgnoringModifiers, flags: event.modifierFlags), KeyCombo(event: event)].compactMap { $0 }
    }
}
