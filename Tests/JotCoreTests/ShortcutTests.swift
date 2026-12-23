import Foundation
import Testing
@testable import JotCore

@Suite struct ShortcutTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "nibble.shortcuts.\(UUID().uuidString)")! }

    @Test func defaultsAreUsableAndDistinct() {
        let map = ShortcutMap()
        let combos = ShortcutAction.allCases.compactMap { map[$0] }
        #expect(Set(combos).count == combos.count)
        for a in ShortcutAction.allCases { if let c = map[a] { #expect(map.problem(with: c, for: a) == nil, "\(a)") } }
    }

    @Test func displayAndStoredForms() {
        let c = KeyCombo("N", [.command, .option])
        #expect(c.display == "⌥⌘N")
        #expect(c.spoken == "Option Command N")
        #expect(KeyCombo("left", [.control, .option]).display == "⌃⌥←")
        for c in [c, KeyCombo("+"), KeyCombo("\\", [.command, .shift]), KeyCombo("f5", []), KeyCombo("left", [.control, .option])] {
            #expect(KeyCombo(stored: c.stored) == c)
        }
        #expect(KeyCombo(stored: "") == nil)
        #expect(KeyCombo(stored: "cmd+banana") == nil)
    }

    @Test func problems() {
        let map = ShortcutMap()
        #expect(map.problem(with: KeyCombo("b", []), for: .link) == .needsModifier)
        #expect(map.problem(with: KeyCombo("b", [.option, .shift]), for: .link) == .needsModifier)
        #expect(map.problem(with: KeyCombo("f5", []), for: .link) == nil)
        #expect(map.problem(with: KeyCombo("q"), for: .link) == .reserved("Quit"))
        #expect(map.problem(with: KeyCombo("3"), for: .link) == .reserved("switching workspaces"))
        #expect(map.problem(with: KeyCombo("b"), for: .link) == .used(.bold))
        #expect(map.problem(with: KeyCombo("b"), for: .bold) == nil)
    }

    @Test func takingOverRemovesItFromTheOtherCommand() {
        var map = ShortcutMap()
        map.set(KeyCombo("b"), for: .link)
        #expect(map[.link] == KeyCombo("b"))
        #expect(map[.bold] == nil)
        #expect(map.action(for: KeyCombo("b")) == .link)
        #expect(map.action(for: KeyCombo("k")) == nil)
        map.set(KeyCombo("k"), for: .link)
        #expect(!map.isCustomized(.link))
        #expect(map.isCustomized(.bold))
    }

    @Test func savesOnlyChangesAndLoadsThemBack() {
        let d = defaults()
        var map = ShortcutMap()
        map.set(KeyCombo("i"), for: .bold)      // swap Bold and Italic
        map.set(KeyCombo("b"), for: .italic)
        map.set(nil, for: .quote)
        map.save(to: d)
        #expect(d.dictionary(forKey: ShortcutMap.defaultsKey)?.count == 3)
        #expect(ShortcutMap.load(from: d) == map)
        ShortcutMap().save(to: d)
        #expect(d.object(forKey: ShortcutMap.defaultsKey) == nil)
    }

    @Test func ignoresBadSavedValues() {
        let d = defaults()
        d.set(["bold": "cmd+q", "italic": "x", "link": "junk+", "nope": "cmd+j", "quote": "cmd+j"], forKey: ShortcutMap.defaultsKey)
        let map = ShortcutMap.load(from: d)
        #expect(map[.bold] == KeyCombo("b"))
        #expect(map[.italic] == KeyCombo("i"))
        #expect(map[.link] == KeyCombo("k"))
        #expect(map[.quote] == KeyCombo("j"))
    }
}
