import Foundation
import Testing
@testable import NibbleCore

private func styles(_ s: String) -> [InlineStyle] { MarkdownParser.parse(s).spans.map(\.style) }
private func sub(_ s: String, _ r: NSRange?) -> String? { r.map { (s as NSString).substring(with: $0) } }

@Suite struct LinkParsing {
    @Test func markdownLink() {
        let line = "see [the docs](https://a.com/x) now"
        let s = MarkdownParser.parse(line).spans
        #expect(s.map(\.style) == [.link])
        #expect(sub(line, s[0].contentRange) == "the docs")
        #expect(sub(line, s[0].url) == "https://a.com/x")
        #expect(sub(line, s[0].openRange) == "[")
        #expect(sub(line, s[0].closeRange) == "](https://a.com/x)")
    }
    @Test func linkTextIsParsedFurther() { #expect(styles("[**b** x](u)") == [.link, .bold]) }
    @Test func notLinks() {
        #expect(styles("[] (u)").isEmpty)
        #expect(styles("[a] (u)").isEmpty)
        #expect(styles("[a](u v)").isEmpty)
        #expect(styles("[a](u").isEmpty)
        #expect(styles("[]()").isEmpty)     // ⌘K placeholder keeps its brackets visible
        #expect(styles("[a]()") == [.link])
    }
    @Test func hiddenAndRevealed() {
        let p = MarkdownParser.parse("[ab](u)")
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 0, selection: NSRange(location: 20, length: 0))
                == [NSRange(location: 0, length: 1), NSRange(location: 3, length: 4)])
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 0, selection: NSRange(location: 2, length: 0)).isEmpty)
    }
    @Test func inlineCodeWinsOverLink() { #expect(styles("`[a](u)`") == [.code]) }
}

@Suite struct BareURLParsing {
    func url(_ s: String) -> String? {
        let sp = MarkdownParser.parse(s).spans.first { $0.style == .url }
        return sub(s, sp?.url)
    }
    @Test func boundaries() {
        #expect(url("go to https://a.com/b?c=1.") == "https://a.com/b?c=1")
        #expect(url("(see http://x.org/y)") == "http://x.org/y")
        #expect(url("https://a.com, then") == "https://a.com")
        #expect(url("end https://a.com/;:") == "https://a.com/")
        #expect(url("xhttps://a.com") == nil)
        #expect(url("https://") == nil)
        #expect(url("ftp://a.com") == nil)
    }
    @Test func hidesNothing() {
        let p = MarkdownParser.parse("a https://a.com b")
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 0, selection: nil).isEmpty)
    }
    @Test func underscoresInURLStayLiteral() { #expect(styles("https://x.com/a_b_c and _it_") == [.url, .italic]) }
    @Test func notInCode() {
        let ns = "T\n```\nhttps://a.com\n```\n`https://b.com`" as NSString
        #expect(MarkdownLinks.link(at: 8, in: ns) == nil)
        #expect(MarkdownLinks.link(at: ns.length - 4, in: ns) == nil)
    }
}

@Suite struct LinkTargets {
    @Test func resolve() {
        let ns = "T\nread [docs](https://a.com) or https://b.org." as NSString
        let l = MarkdownLinks.link(at: 9, in: ns)!
        #expect(l.url == "https://a.com")
        #expect(ns.substring(with: l.text) == "docs")
        #expect(MarkdownLinks.link(at: ns.length - 3, in: ns)?.url == "https://b.org")
        #expect(MarkdownLinks.link(at: 3, in: ns) == nil)
    }
    @Test func schemes() {
        #expect(MarkdownLinks.openableURL("https://a.com") != nil)
        #expect(MarkdownLinks.openableURL("mailto:me@example.com") != nil)
        #expect(MarkdownLinks.openableURL("file:///etc/passwd") == nil)
        #expect(MarkdownLinks.openableURL("javascript:alert(1)") == nil)
        #expect(MarkdownLinks.openableURL("notes") == nil)
    }
    @Test func snippetKeepsLinkText() {
        #expect(NoteListing.plain("see [docs](https://a.com) now") == "see docs now")
    }
}

@Suite struct UnderscoreEmphasis {
    @Test func spans() {
        #expect(styles("_it_") == [.italic])
        #expect(styles("__bold__") == [.bold])
        #expect(styles("__a _b_ c__") == [.bold, .italic])
        #expect(styles("_a **b** c_") == [.italic, .bold])
        #expect(MarkdownParser.parse("x __b__ y").spans[0].openRange == NSRange(location: 2, length: 2))
    }
    @Test func intraword() {
        #expect(styles("snake_case_name").isEmpty)
        #expect(styles("a_b_ c").isEmpty)
        #expect(styles("_a_b").isEmpty)
        #expect(styles("foo__bar__").isEmpty)
        #expect(styles("(_x_)") == [.italic])
    }
    @Test func togglesRemoveUnderscoreSpans() {
        let i = MarkdownEditing.toggleInline(.italic, in: "a _word_ b" as NSString, selection: NSRange(location: 3, length: 4))!
        #expect(i.apply(to: "a _word_ b") == "a word b")
        let b = MarkdownEditing.toggleInline(.bold, in: "__w__" as NSString, selection: NSRange(location: 3, length: 0))!
        #expect(b.apply(to: "__w__") == "w")
        // Inserting still uses stars.
        #expect(MarkdownEditing.toggleInline(.bold, in: "word" as NSString, selection: NSRange(location: 0, length: 4))!.apply(to: "word") == "**word**")
    }
}

@Suite struct RuleParsing {
    @Test(arguments: ["---", "***", "___", "- - -", "* * *", "----------", "---  "])
    func rules(_ s: String) {
        let p = MarkdownParser.parse(s)
        #expect(p.isRule); #expect(p.marker == nil); #expect(p.spans.isEmpty); #expect(p.heading == nil)
    }
    @Test(arguments: ["--", " ---", "-- -x", "-*-", "- a", "**", "**bold**"])
    func notRules(_ s: String) { #expect(!MarkdownParser.parse(s).isRule) }
    @Test func listStillAList() { #expect(MarkdownParser.parse("- -").marker?.kind == .bullet) }
    @Test func notInCode() {
        let (_, lines) = MarkdownParser.parseDocument("T\n```\n---\n```\n---" as NSString)
        #expect(!lines[2].isRule); #expect(lines[4].isRule)
    }
    @Test func revealOnLine() {
        let p = MarkdownParser.parse("---")
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 5, selection: NSRange(location: 0, length: 0)) == [NSRange(location: 5, length: 3)])
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 5, selection: NSRange(location: 8, length: 0)).isEmpty)
        #expect(InlineReveal.hiddenMarkerRanges(p, lineStart: 5, selection: NSRange(location: 5, length: 0)).isEmpty)
    }
    @Test func snippetSkipsRules() { #expect(NoteListing.snippet(of: "T\n---\nbody") == "body") }
    @Test func searchSkipsFences() {
        #expect(NoteListing.searchSnippet("T\n```swift\nswift code", query: "swift") == "swift code")
    }
}

@Suite struct LinkCommands {
    @Test func cmdKWithSelection() {
        let r = MarkdownEditing.insertLink(in: "T\nsee docs" as NSString, selection: NSRange(location: 6, length: 4))!
        #expect(r.apply(to: "T\nsee docs") == "T\nsee [docs]()")
        #expect(r.selection == NSRange(location: 13, length: 0))
    }
    @Test func cmdKCaret() {
        let r = MarkdownEditing.insertLink(in: "T\nx" as NSString, selection: NSRange(location: 3, length: 0))!
        #expect(r.apply(to: "T\nx") == "T\nx[]()")
        #expect(r.selection == NSRange(location: 4, length: 0))
    }
    @Test func cmdKRefusals() {
        #expect(MarkdownEditing.insertLink(in: "T\n```\nx" as NSString, selection: NSRange(location: 6, length: 1)) == nil)
        #expect(MarkdownEditing.insertLink(in: "T\na\nb" as NSString, selection: NSRange(location: 2, length: 3)) == nil)
        #expect(MarkdownEditing.insertLink(in: "T\n`code`" as NSString, selection: NSRange(location: 4, length: 2)) == nil)
    }
    @Test func pasteLinkWraps() {
        let t = "T\nsee docs here"
        let r = MarkdownEditing.pasteLink(in: t as NSString, selection: NSRange(location: 6, length: 4), pasted: "  https://a.com/x \n")!
        #expect(r.apply(to: t) == "T\nsee [docs](https://a.com/x) here")
        #expect(r.selection == NSRange(location: 29, length: 0))
    }
    @Test func pasteLinkReplacesExistingURL() {
        let t = "T\n[docs](https://old.com) x"
        let r = MarkdownEditing.pasteLink(in: t as NSString, selection: NSRange(location: 3, length: 4), pasted: "https://new.com")!
        #expect(r.apply(to: t) == "T\n[docs](https://new.com) x")
        #expect(r.selection == NSRange(location: 3, length: 4))
    }
    @Test func pasteLinkFallbacks() {
        let t = "T\nsee docs\nmore" as NSString
        #expect(MarkdownEditing.pasteLink(in: t, selection: NSRange(location: 6, length: 4), pasted: "not a url") == nil)
        #expect(MarkdownEditing.pasteLink(in: t, selection: NSRange(location: 6, length: 4), pasted: "https://a.com b") == nil)
        #expect(MarkdownEditing.pasteLink(in: t, selection: NSRange(location: 6, length: 4), pasted: "ftp://a.com") == nil)
        #expect(MarkdownEditing.pasteLink(in: t, selection: NSRange(location: 6, length: 0), pasted: "https://a.com") == nil)
        #expect(MarkdownEditing.pasteLink(in: t, selection: NSRange(location: 6, length: 7), pasted: "https://a.com") == nil)  // multi-line
        #expect(MarkdownEditing.pasteLink(in: "T\n```\ncode" as NSString, selection: NSRange(location: 6, length: 4), pasted: "https://a.com") == nil)
    }
}

@Suite struct CheckboxCommand {
    func run(_ t: String, _ sel: NSRange) -> (String, NSRange, [Int])? {
        guard let (r, c) = MarkdownEditing.checkboxCommand(in: t as NSString, selection: sel) else { return nil }
        return (r.apply(to: t), r.selection, c)
    }
    @Test func plainAndBlankBecomeBullets() {
        let a = run("T\nmilk", NSRange(location: 6, length: 0))!
        #expect(a.0 == "T\n- milk"); #expect(a.1.location == 8)
        let b = run("T\n", NSRange(location: 2, length: 0))!
        #expect(b.0 == "T\n- "); #expect(b.1.location == 4)
        #expect(run("T\n  x", NSRange(location: 5, length: 0))!.0 == "T\n  - x")
    }
    @Test func bulletBecomesCheckbox() {
        let r = run("T\n- a", NSRange(location: 4, length: 0))!
        #expect(r.0 == "T\n- [ ] a"); #expect(r.1.location == 8)
    }
    @Test func checkboxChecksThenBackToBullet() {
        let r = run("T\n- [ ] a", NSRange(location: 8, length: 0))!
        #expect(r.0 == "T\n- [x] a"); #expect(r.2 == [2])
        let b = run("T\n- [x] a", NSRange(location: 8, length: 0))!
        #expect(b.0 == "T\n- a"); #expect(b.1.location == 4)
    }
    @Test func mixedAdvancesFromLeastAdvanced() {
        let t = "T\n- [x] a\nb\n- c"
        let r = run(t, NSRange(location: 2, length: (t as NSString).length - 2))!
        #expect(r.0 == "T\n- a\n- b\n- c"); #expect(r.2.isEmpty)
        let u = "T\n- [x] a\n- [ ] b"
        let q = run(u, NSRange(location: 2, length: (u as NSString).length - 2))!
        #expect(q.0 == "T\n- [x] a\n- [x] b"); #expect(q.2 == [10])
    }
    @Test func skipsTitleCodeNumbered() {
        #expect(run("T", NSRange(location: 0, length: 0)) == nil)
        #expect(run("T\n1. a", NSRange(location: 4, length: 0)) == nil)
        #expect(run("T\n```\nx", NSRange(location: 7, length: 0)) == nil)
        let t = "T\n1. a\nb"
        #expect(run(t, NSRange(location: 0, length: 8))!.0 == "T\n1. a\n- b")
    }
}
