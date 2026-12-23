import Foundation
import Testing
@testable import NibbleCore

@Suite struct TabSizeTests {
    let four = "    "
    func ind(_ t: String, _ sel: NSRange) -> String {
        MarkdownEditing.indent(in: t as NSString, selection: sel, unit: four).apply(to: t)
    }
    func out(_ t: String, _ sel: NSRange) -> String {
        MarkdownEditing.outdent(in: t as NSString, selection: sel, unit: four).apply(to: t)
    }

    @Test func indentSingleLine() {
        #expect(ind("T\nabc", NSRange(location: 3, length: 0)) == "T\n    abc")
        #expect(ind("T\n- a", NSRange(location: 5, length: 0)) == "T\n    - a")
    }

    @Test func indentMultiLineSelection() {
        #expect(ind("T\n- a\n- b", NSRange(location: 2, length: 7)) == "T\n    - a\n    - b")
    }

    @Test func indentNumberedRestartsAtOne() {
        #expect(ind("T\n1. a\n2. b", NSRange(location: 8, length: 0)) == "T\n1. a\n    1. b")
    }

    @Test func outdentRemovesUpToFour() {
        #expect(out("T\n      - a", NSRange(location: 4, length: 0)) == "T\n  - a")
        #expect(out("T\n  - a", NSRange(location: 4, length: 0)) == "T\n- a")
        #expect(out("T\n    a\n    b", NSRange(location: 2, length: 11)) == "T\na\nb")
    }

    @Test func outdentNumberedRestartsAtOne() {
        #expect(out("T\n1. a\n    3. b", NSRange(location: 10, length: 0)) == "T\n1. a\n1. b")
    }

    @Test func codeBlockCaretInsertsFour() {
        #expect(ind("T\n```\nab\n```", NSRange(location: 6, length: 0)) == "T\n```\n    ab\n```")
    }

    @Test func defaultUnitUnchanged() {
        #expect(MarkdownEditing.indent(in: "T\nabc" as NSString, selection: NSRange(location: 3, length: 0)).apply(to: "T\nabc") == "T\n  abc")
    }

    @Test func pasteTabsBecomeUnit() {
        #expect(MarkdownEditing.sanitizePaste("\ta\r\n\t\tb", unit: four) == "    a\n        b")
        #expect(MarkdownEditing.sanitizePaste("\ta", inCode: false, unit: four) == "    a")
        #expect(MarkdownEditing.sanitizePaste("\ta", inCode: true, unit: four) == "\ta")
        #expect(MarkdownEditing.sanitizePaste("\ta") == "  a")
    }

    @Test func defaultsLoading() {
        let suite = testDefaultsPath("NibbleTabSizeTests")
        let d = UserDefaults(suiteName: suite)!
        #expect(TabSize.load(from: d) == 2)
        d.set(4, forKey: TabSize.defaultsKey)
        #expect(TabSize.load(from: d) == 4)
        d.set(3, forKey: TabSize.defaultsKey)
        #expect(TabSize.load(from: d) == 2)
        d.removePersistentDomain(forName: suite)
    }
}
