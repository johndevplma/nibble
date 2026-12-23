import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor private extension NoteEditorController {
    func off(_ s: String) -> Int { (string as NSString).range(of: s).location }
    func kind(at i: Int) -> CodeTokenKind? { (storage.attribute(.nibbleSyntax, at: i, effectiveRange: nil) as? Int).flatMap(CodeTokenKind.init) }
}

@MainActor @Suite struct SyntaxInEditor {
    @Test func colorsAreAttributesOnly() {
        let text = "T\n```swift\nlet x = \"s\" // c\n```"
        let (c, d) = makeEditor(text)
        #expect(c.kind(at: c.off("let")) == .keyword)
        #expect(c.color(at: c.off("let")) == EditorColors.syntax(.keyword))
        #expect(c.kind(at: c.off("\"s\"")) == .string)
        #expect(c.kind(at: c.off("// c")) == .comment)
        #expect(c.kind(at: c.off("x =")) == nil)
        #expect(c.string == text); #expect(d.text == text)
    }

    @Test func openingBlockCommentRecolorsFollowingLinesAndBack() {
        let (c, _) = makeEditor("T\n```swift\nlet a = 1\nlet b = 2\nlet c = 3\n```\nafter")
        c.caret(c.off("let a"))
        c.type("/*")
        #expect(c.kind(at: c.off("let b")) == .comment)
        #expect(c.kind(at: c.off("let c")) == .comment)
        #expect(c.kind(at: c.off("after")) == nil)
        c.textView.deleteBackward(nil); c.textView.deleteBackward(nil)
        #expect(c.kind(at: c.off("let b")) == .keyword)
        #expect(c.kind(at: c.off("let c")) == .keyword)
    }

    @Test func changingLanguageRestyles() {
        let (c, _) = makeEditor("T\n```\nlet x\n```")
        #expect(c.kind(at: c.off("let")) == nil)
        c.caret(5); c.type("swift")
        #expect(c.kind(at: c.off("let")) == .keyword)
    }

    @Test func typingInBigCodeBlockIsCheap() {
        let body = (0..<1500).map { "let value\($0) = compute(\($0)) // note \($0)" }.joined(separator: "\n")
        let (c, _) = makeEditor("T\n```swift\n" + body + "\n```\nafter")
        c.caret(c.off("let value750 ") + 4)
        let clock = ContinuousClock()
        let t = clock.measure { for _ in 0..<50 { c.type("x") } }
        #expect(t < .seconds(1), "50 keystrokes took \(t)")
        #expect(c.kind(at: c.off("// note 1499")) == .comment)
    }
}

/// WCAG contrast of every syntax color against the code panel (ink wash over Paper), light and dark.
@Suite struct SyntaxContrastTests {
    typealias RGB = (Double, Double, Double)
    func rgb(_ v: UInt32) -> RGB { (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255) }
    func lum(_ c: RGB) -> Double {
        func ch(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * ch(c.0) + 0.7152 * ch(c.1) + 0.0722 * ch(c.2)
    }
    func blend(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.0 * (1 - t) + b.0 * t, a.1 * (1 - t) + b.1 * t, a.2 * (1 - t) + b.2 * t) }
    func ratio(_ a: RGB, _ b: RGB) -> Double { let x = lum(a), y = lum(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }

    @Test(arguments: CodeTokenKind.allCases)
    func readableOnPanel(_ kind: CodeTokenKind) {
        // Paper / Ink from Resources/Assets.xcassets; panel alphas from EditorColors.codePanel.
        let lightPanel = blend(rgb(0xFAFAF9), rgb(0x2B2824), 0.05)
        let darkPanel = blend(rgb(0x1F1E1C), rgb(0xE8E4DD), 0.075)
        let p = EditorColorsPalette.palette[kind]!
        #expect(ratio(rgb(p.light), lightPanel) >= 4.5, "\(kind) light \(ratio(rgb(p.light), lightPanel))")
        #expect(ratio(rgb(p.dark), darkPanel) >= 4.5, "\(kind) dark \(ratio(rgb(p.dark), darkPanel))")
    }
}

enum EditorColorsPalette { static var palette: [CodeTokenKind: (light: UInt32, dark: UInt32)] { EditorColors.syntaxPalette } }
