import AppKit
import Testing
@testable import NibbleCore
@testable import NibbleEditor

@MainActor private extension NoteEditorController {
    func off(_ s: String) -> Int { (string as NSString).range(of: s).location }
    func center(_ r: NSRange) -> NSPoint {
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: storage.length))
        let g = layout.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
        let b = layout.boundingRect(forGlyphRange: g, in: textView.textContainer!)
        let o = textView.textContainerOrigin
        return NSPoint(x: b.midX + o.x, y: b.midY + o.y)
    }
    func key(_ chars: String, _ mods: NSEvent.ModifierFlags) -> Bool {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: textView.window!.windowNumber,
                                 context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)!
        return textView.performKeyEquivalent(with: e)
    }
}

/// Puts several representations on the general pasteboard at once.
@MainActor private func board(plain: String? = nil, html: String? = nil, rtf: NSAttributedString? = nil) {
    let pb = NSPasteboard.general
    pb.clearContents()
    var types: [NSPasteboard.PasteboardType] = []
    if plain != nil { types.append(.string) }
    if html != nil { types.append(.html) }
    if rtf != nil { types.append(.rtf) }
    pb.declareTypes(types, owner: nil)
    if let plain { pb.setString(plain, forType: .string) }
    if let html { pb.setString(html, forType: .html) }
    if let rtf, let d = rtf.rtf(from: NSRange(location: 0, length: rtf.length), documentAttributes: [:]) { pb.setData(d, forType: .rtf) }
}

@MainActor @Suite struct LinkHover {
    let text = "T\nread [docs](https://a.com/x) or https://b.org now\n```\n[c](https://code.example)\n```"

    @Test func tooltipsCoverLinkTextOnly() {
        let (c, _) = makeEditor(text)
        let tips = c.linkToolTips()
        #expect(tips.map(\.text) == ["https://a.com/x\n⌘-click to open", "https://b.org\n⌘-click to open"])
        let docs = c.center(NSRange(location: c.off("docs"), length: 4))
        #expect(tips[0].rect.contains(docs))
        #expect(!tips.contains { $0.rect.contains(c.center(NSRange(location: c.off("read"), length: 4))) })
    }

    @Test func tooltipsInstallOnTheView() {
        let (c, _) = makeEditor(text)
        c.textView.setLinkToolTips(c.linkToolTips())
        #expect(c.textView.linkToolTipRects.count == 2)
        #expect(c.textView.toolTipOwner.texts.values.sorted().first == "https://a.com/x\n⌘-click to open")
    }

    @Test func cursorDecision() {
        let (c, _) = makeEditor(text)
        c.caret(0)
        let docs = c.center(NSRange(location: c.off("docs"), length: 4))
        let plain = c.center(NSRange(location: c.off("read"), length: 4))
        #expect(c.cursor(at: docs, modifiers: .command) == .pointingHand)
        #expect(c.cursor(at: docs, modifiers: []) == nil)
        #expect(c.cursor(at: plain, modifiers: .command) == nil)
        let bare = c.center(NSRange(location: c.off("b.org"), length: 3))
        #expect(c.cursor(at: bare, modifiers: [.command, .shift]) == .pointingHand)
    }
}

@MainActor @Suite struct PasteModes {
    @Test func htmlPastesAsMarkdownOneUndo() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        board(plain: "Plan\nShip it", html: "<h2>Plan</h2><p>Ship <b>it</b> <a href=\"https://x.com\">now</a></p>")
        c.textView.paste(nil)
        #expect(c.string == "T\n## Plan\n\nShip **it** [now](https://x.com)")
        c.textView.undoManager?.undo()
        #expect(c.string == "T\n")
    }

    @Test func rtfBoldItalic() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        let a = NSMutableAttributedString(string: "plain ", attributes: [.font: NSFont(name: "Helvetica", size: 12)!])
        a.append(NSAttributedString(string: "bold", attributes: [.font: NSFont(name: "Helvetica-Bold", size: 12)!]))
        a.append(NSAttributedString(string: " and ", attributes: [.font: NSFont(name: "Helvetica", size: 12)!]))
        a.append(NSAttributedString(string: "it", attributes: [.font: NSFont(name: "Helvetica-Oblique", size: 12)!]))
        a.append(NSAttributedString(string: "\n\t•\titem", attributes: [.font: NSFont(name: "Helvetica", size: 12)!]))
        board(plain: a.string, rtf: a)
        c.textView.paste(nil)
        #expect(c.string == "T\nplain **bold** and *it*\n- item")
    }

    @Test func plainOnlyKeepsTodaysRulesIncludingLink() {
        let (c, _) = makeEditor("T\nsee docs")
        c.textView.setSelectedRange(NSRange(location: 6, length: 4))
        board(plain: "https://a.com")
        c.textView.paste(nil)
        #expect(c.string == "T\nsee [docs](https://a.com)")
        c.caret(c.string.utf16.count)
        board(plain: "\tx")
        c.textView.paste(nil)
        #expect(c.string.hasSuffix(")  x"))
    }

    @Test func urlWithHTMLStillLinksSelection() {
        let (c, _) = makeEditor("T\nsee docs")
        c.textView.setSelectedRange(NSRange(location: 6, length: 4))
        board(plain: "https://a.com", html: "<a href=\"https://a.com\">https://a.com</a>")
        c.textView.paste(nil)
        #expect(c.string == "T\nsee [docs](https://a.com)")
    }

    @Test func shiftCmdVPastesValuesOnly() {
        let (c, _) = makeEditor("T\nab")
        c.textView.setSelectedRange(NSRange(location: 2, length: 2))
        board(plain: "**raw**\r\n\tnext", html: "<b>raw</b>")
        #expect(c.key("v", [.command, .shift]))
        #expect(c.string == "T\n**raw**\n\tnext")
        c.textView.undoManager?.undo()
        #expect(c.string == "T\nab")
        c.textView.setSelectedRange(NSRange(location: 2, length: 2))
        board(plain: "https://a.com")
        c.textView.pasteAsPlainText(nil)                 // ⌥⇧⌘V alias: no paste-to-link either
        #expect(c.string == "T\nhttps://a.com")
    }

    @Test func inCodeAlwaysVerbatimPlain() {
        let (c, _) = makeEditor("T\n```\n\n```")
        c.caret(6)
        board(plain: "\tlet x = 1", html: "<b>let</b> x = 1")
        c.textView.paste(nil)
        #expect(c.string == "T\n```\n\tlet x = 1\n```")
    }

    @Test func monospacedRichTextPastesPlain() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        board(plain: "let a = 1\nlet b = 2", html: "<div style=\"font-family:Menlo\"><div>let a = 1</div><div>let b = 2</div></div>")
        c.textView.paste(nil)
        #expect(c.string == "T\nlet a = 1\nlet b = 2")
    }

    @Test func cmdVKeyUsesFormatting() {
        let (c, _) = makeEditor("T\n")
        c.caret(2)
        board(plain: "x", html: "<i>x</i>")
        #expect(c.key("v", .command))
        #expect(c.string == "T\n*x*")
    }
}
