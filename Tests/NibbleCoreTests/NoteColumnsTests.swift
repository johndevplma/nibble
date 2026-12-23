import Foundation
import Testing
@testable import NibbleCore

@Suite struct NoteColumnsTests {
    static let sep = NoteColumns.separator

    /// Texts covering every joint shape.
    static let roundTripSamples: [String] = [
        "", "T", "T\n", "T\nbody", "T\nbody\n", "T\r\nbody\r\n", "\n", "\r\n",
        "T\n\(sep)", "T\n\(sep)\n", "T\n\(sep)\nB", "T\nA\n\(sep)\nB", "T\nA\n\(sep)\nB\n",
        "T\r\nA\r\n\(sep)\r\nB\r\n", "T\r\nA\r\n\(sep)", "T\r\nA\r\n\(sep)\r\n",
        "T\nA\(sep)\nB", "T\n\n\(sep)\n\n", "T\n\(sep)\n\(sep)\n\(sep)\n", "T\n\(sep)\n\(sep)",
        "T\n\(sep)\n\(sep)\n\(sep)\n\(sep)\n\(sep)\nrest", "T\nA\n\(sep)\nB\n\(sep)\nC\n\(sep)\nD\n\(sep)\nE\n\(sep)\nF",
        "\(sep)\nbody\n\(sep)\nB",                       // line 0 is the title, not a separator
        "T\n\(sep) \nx", "T\n \(sep)\nx", "T\n\(sep)x\nx",
        "T\n\n\n\(sep)\n\n\n", "T\n  \n\(sep)\n  \n", "T\nA\r\n\(sep)\rB\u{2028}\(sep)\u{85}C",
        "T\n```\n\(sep)\n```\n\(sep)\nB", "T\n```\n\(sep)\nB", "T\n\(sep)\n```\nx\n\(sep)\nunclosed",
        "Tïtle 🙂\nA 🙂\n\(sep)\nB é\n",
    ]

    @Test(arguments: roundTripSamples)
    func roundTripsByteForByte(_ text: String) {
        #expect(NoteColumns.parse(text).text == text)
        #expect(NoteColumns(single: text).text == text)
        let c = NoteColumns.parse(text)
        #expect(NoteColumns.parse(c.text) == c)
    }

    @Test func plainNoteIsOnePane() {
        let c = NoteColumns.parse("Title\nbody\nmore\n")
        #expect(c.count == 1 && c.title == "Title" && c.panes == ["body\nmore\n"])
        let e = NoteColumns.parse("Only title")
        #expect(e.count == 1 && e.title == "Only title" && e.panes == [""])
    }

    @Test func splitsOnSeparatorLines() {
        let c = NoteColumns.parse("T\nA1\nA2\n\(Self.sep)\nB\n\(Self.sep)\n\nC")
        #expect(c.title == "T")
        #expect(c.panes == ["A1\nA2", "B", "\nC"])
        let crlf = NoteColumns.parse("T\r\nA\r\n\(Self.sep)\r\nB\r\n")
        #expect(crlf.panes == ["A", "B\r\n"])
    }

    @Test func emptyAndAdjacentPanes() {
        #expect(NoteColumns.parse("T\n\(Self.sep)\n\(Self.sep)\nx").panes == ["", "", "x"])
        #expect(NoteColumns.parse("T\n\(Self.sep)").panes == ["", ""])
        #expect(NoteColumns.parse("T\n\(Self.sep)\n").panes == ["", ""])
        #expect(NoteColumns.parse("T\n\n\(Self.sep)\n\n").panes == ["", "\n"])
    }

    @Test func separatorInFencedCodeIsLiteral() {
        let closed = NoteColumns.parse("T\n```\n\(Self.sep)\n```\nafter")
        #expect(closed.count == 1)
        let unclosed = NoteColumns.parse("T\nA\n\(Self.sep)\n```\nx\n\(Self.sep)\nstill code")
        #expect(unclosed.count == 2 && unclosed.panes == ["A", "```\nx\n\(Self.sep)\nstill code"])
        let after = NoteColumns.parse("T\n```\nx\n```\n\(Self.sep)\nB")
        #expect(after.panes == ["```\nx\n```", "B"])
    }

    @Test func separatorOnLineZeroIgnored() {
        let c = NoteColumns.parse("\(Self.sep)\nbody")
        #expect(c.count == 1 && c.title == Self.sep && c.panes == ["body"])
    }

    @Test func nearMissesAreNotSeparators() {
        for line in ["\(Self.sep) ", " \(Self.sep)", "\t\(Self.sep)", "\(Self.sep)x", "<!--column-->", "<!-- Column -->"] {
            #expect(NoteColumns.parse("T\n\(line)\nB").count == 1, "\(line.debugDescription)")
        }
    }

    @Test func capsAtFourPanesKeepingLiteralRemainder() {
        let text = "T\nA\n\(Self.sep)\nB\n\(Self.sep)\nC\n\(Self.sep)\nD\n\(Self.sep)\nE\n\(Self.sep)\nF"
        let c = NoteColumns.parse(text)
        #expect(c.count == 4)
        #expect(c.panes[3] == "D\n\(Self.sep)\nE\n\(Self.sep)\nF")
        #expect(c.text == text)
    }

    @Test func singleNeverSplits() {
        let c = NoteColumns(single: "T\nA\n\(Self.sep)\nB")
        #expect(c.count == 1 && c.panes == ["A\n\(Self.sep)\nB"])
    }

    // MARK: Editing

    @Test func setPaneAndTitleReserialize() {
        var c = NoteColumns.parse("T\nA\n\(Self.sep)\nB")
        c.setPane(0, "A2\nmore")
        c.setPane(1, "B2\n")
        c.setTitle("New")
        #expect(c.text == "New\nA2\nmore\n\(Self.sep)\nB2\n")
        #expect(NoteColumns.parse(c.text) == c)
        c.setTitle("a\nb")
        #expect(c.title == "a")
    }

    @Test func gainingTextRepairsJoints() {
        // zero-line pane gets text → break before the next separator
        var c = NoteColumns.parse("T\n\(Self.sep)\nB")
        c.setPane(0, "A")
        #expect(c.text == "T\nA\n\(Self.sep)\nB")
        // separator at EOF without terminator → terminator once the last pane has text
        var d = NoteColumns.parse("T\nA\n\(Self.sep)")
        d.setPane(1, "B")
        #expect(d.text == "T\nA\n\(Self.sep)\nB")
        // title-only note
        var e = NoteColumns.parse("T")
        e.setPane(0, "body")
        #expect(e.text == "T\nbody")
        // CRLF files keep CRLF for new joints
        var f = NoteColumns.parse("T\r\n\(Self.sep)")
        f.setPane(0, "A"); f.setPane(1, "B")
        #expect(f.text == "T\r\nA\r\n\(Self.sep)\r\nB")
        for x in [c, d, e, f] { #expect(NoteColumns.parse(x.text) == x) }
    }

    @Test func titleOfMultiPaneNoteAlwaysHasBreak() {
        var c = NoteColumns.parse("T")
        let two = c.addingEmptyPane()!
        #expect(two.text == "T\n\(Self.sep)\n")
        c = two
        c.setTitle("Longer")
        #expect(c.text == "Longer\n\(Self.sep)\n")
    }

    @Test func locationAndOffsetAreInverse() {
        let c = NoteColumns.parse("Tïtle\nA🙂\nz\n\(Self.sep)\n\n\(Self.sep)\r\nlast")
        for pane in [nil] + (0..<c.count).map({ Optional($0) }) {
            let length = pane.map { c.panes[$0].utf16.count } ?? c.title.utf16.count
            for off in 0...length {
                let o = c.textOffset(pane: pane, offset: off)
                let back = c.location(ofTextOffset: o)
                #expect(back.pane == pane && back.offset == off, "pane \(String(describing: pane)) off \(off)")
            }
        }
        // inside joints: nearest pane position, never out of range
        let total = c.text.utf16.count
        for o in 0...total {
            let l = c.location(ofTextOffset: o)
            let len = l.pane.map { c.panes[$0].utf16.count } ?? c.title.utf16.count
            #expect(l.offset >= 0 && l.offset <= len)
        }
        #expect(c.location(ofTextOffset: 10_000).pane == c.count - 1)
        #expect(c.textOffset(pane: 0, offset: 0) == "Tïtle\n".utf16.count)
    }

    // MARK: Structural ops

    @Test func addingEmptyPaneUpToFour() throws {
        var c = NoteColumns.parse("T\nbody\n")
        for expected in 2...4 {
            c = try #require(c.addingEmptyPane())
            #expect(c.count == expected)
            #expect(c.panes.last == "")
            #expect(NoteColumns.parse(c.text).panes == c.panes)
            #expect(NoteColumns.parse(c.text).title == c.title)
        }
        #expect(c.panes[0] == "body\n")
        #expect(c.addingEmptyPane() == nil)
    }

    @Test func splitMidLine() throws {
        let c = NoteColumns.parse("T\nhello world\nnext")
        let r = try #require(c.splitting(pane: 0, at: 5))
        #expect(r.columns.panes == ["hello", " world\nnext"])
        #expect(r.caret.pane == 1 && r.caret.offset == 0)
        #expect(r.columns.text == "T\nhello\n\(Self.sep)\n world\nnext")
        let back = NoteColumns.parse(r.columns.text)
        #expect(back.panes == r.columns.panes && back.title == "T")
    }

    @Test func splitAtLineEndDropsThatBreak() throws {
        let c = NoteColumns.parse("T\nab\ncd")
        let r = try #require(c.splitting(pane: 0, at: 2))
        #expect(r.columns.panes == ["ab", "cd"])
        #expect(r.columns.text == "T\nab\n\(Self.sep)\ncd")
    }

    @Test func splitAtLineStartDropsPreviousBreak() throws {
        let c = NoteColumns.parse("T\nab\ncd")
        let r = try #require(c.splitting(pane: 0, at: 3))
        #expect(r.columns.panes == ["ab", "cd"])
        // start of a line that is also empty-line end: line-end rule wins, break after it dropped
        let d = NoteColumns.parse("T\nab\n\ncd")
        let s = try #require(d.splitting(pane: 0, at: 3))
        #expect(s.columns.panes == ["ab\n", "cd"])
        #expect(NoteColumns.parse(s.columns.text).panes == s.columns.panes)
    }

    @Test func splitAtPaneStartAndEnd() throws {
        let c = NoteColumns.parse("T\nab\ncd")
        let start = try #require(c.splitting(pane: 0, at: 0))
        #expect(start.columns.panes == ["", "ab\ncd"])
        #expect(start.columns.text == "T\n\(Self.sep)\nab\ncd")
        let end = try #require(c.splitting(pane: 0, at: 5))
        #expect(end.columns.panes == ["ab\ncd", ""])
        #expect(NoteColumns.parse(end.columns.text).panes == end.columns.panes)
        let trailing = NoteColumns.parse("T\nab\n")
        let t = try #require(trailing.splitting(pane: 0, at: 3))
        #expect(t.columns.panes == ["ab", ""])
        #expect(NoteColumns.parse(t.columns.text).panes == t.columns.panes)
    }

    @Test func splitInMiddlePaneKeepsJointsOfFollowers() throws {
        let c = NoteColumns.parse("T\nA\n\(Self.sep)\nB1\nB2\n\(Self.sep)\nC")
        let r = try #require(c.splitting(pane: 1, at: 2))
        #expect(r.columns.panes == ["A", "B1", "B2", "C"])
        #expect(r.caret.pane == 2)
        #expect(r.columns.text == "T\nA\n\(Self.sep)\nB1\n\(Self.sep)\nB2\n\(Self.sep)\nC")
        let reparsed = NoteColumns.parse(r.columns.text)
        #expect(reparsed == r.columns)
    }

    @Test func splitAtCapReturnsNil() {
        let c = NoteColumns.parse("T\nA\n\(Self.sep)\nB\n\(Self.sep)\nC\n\(Self.sep)\nD")
        #expect(c.count == 4)
        #expect(c.splitting(pane: 0, at: 0) == nil)
        #expect(c.splitting(pane: 9, at: 0) == nil || c.count < 4)
    }

    @Test func splitNudgesOutOfCRLFMiddle() throws {
        let c = NoteColumns.parse("T\r\nab\r\ncd")
        let r = try #require(c.splitting(pane: 0, at: 3))   // between \r and \n
        #expect(r.columns.panes == ["ab", "cd"])
        #expect(r.columns.text == "T\r\nab\r\n\(Self.sep)\r\ncd")
    }

    @Test func removeLastMiddleAndFirst() throws {
        let c = NoteColumns.parse("T\nA\n\(Self.sep)\nB\n\(Self.sep)\nC")
        let last = try #require(c.removingPane(2))
        #expect(last.columns.panes == ["A", "B\nC"])
        #expect(last.caret.pane == 1 && last.caret.offset == 2)
        let mid = try #require(c.removingPane(1))
        #expect(mid.columns.panes == ["A\nB", "C"])
        #expect(mid.caret.pane == 0 && mid.caret.offset == 2)
        let first = try #require(c.removingPane(0))
        #expect(first.columns.panes == ["A\nB", "C"])
        #expect(first.caret.pane == 0 && first.caret.offset == 1)
        for r in [last, mid, first] {
            let re = NoteColumns.parse(r.columns.text)
            #expect(re.panes == r.columns.panes && re.title == "T")
        }
    }

    @Test func removeWithEmptySideAddsNoBreak() throws {
        let c = NoteColumns.parse("T\n\(Self.sep)\nB")
        let r = try #require(c.removingPane(0))
        #expect(r.columns.panes == ["B"] && r.caret.pane == 0 && r.caret.offset == 0)
        let d = NoteColumns.parse("T\nA\n\(Self.sep)\n")
        let s = try #require(d.removingPane(1))
        #expect(s.columns.panes == ["A"] && s.caret.offset == 1)
    }

    @Test func removingDownToOnePaneYieldsOrdinaryNote() throws {
        var c = NoteColumns.parse("T\nA\n\(Self.sep)\nB\n\(Self.sep)\nC")
        c = try #require(c.removingPane(2)).columns
        c = try #require(c.removingPane(1)).columns
        #expect(c.count == 1)
        #expect(c.text == "T\nA\nB\nC")
        #expect(!c.text.contains(Self.sep))
        #expect(c.removingPane(0) == nil)
        let ordinary = NoteColumns.parse(c.text)
        #expect(ordinary == c)
    }

    @Test(arguments: [
        "T\nab\ncd", "T\nab\ncd\n", "T\r\nab\r\ncd", "T\n\nab\n\ncd\n\n",
    ])
    func splitThenRemoveAtLineBoundaryRestores(_ text: String) throws {
        let c = NoteColumns.parse(text)
        let body = c.panes[0] as NSString
        var o = 0
        var checked = 0
        while o < body.length {
            let line = TextLines.lineRange(in: body, at: o)
            for boundary in [line.range.location, NSMaxRange(line.range)] {
                let r = try #require(c.splitting(pane: 0, at: boundary))
                // Removal adds no break next to an empty pane (by design), so an empty half can't restore a blank line.
                guard !r.columns.panes[0].isEmpty, !r.columns.panes[1].isEmpty else { continue }
                let back = try #require(r.columns.removingPane(1))
                #expect(back.columns.text == text, "offset \(boundary) of \(text.debugDescription)")
                checked += 1
            }
            let end = NSMaxRange(line.enclosingRange)
            if end <= o { break }
            o = end
        }
        #expect(checked > 0)
    }

    @Test func splitThenRemoveRestoresInMultiPane() throws {
        let text = "T\r\nA\r\nA2\r\n\(Self.sep)\r\nB\r\n\(Self.sep)\r\nC"
        let c = NoteColumns.parse(text)
        let r = try #require(c.splitting(pane: 1, at: 1))
        #expect(r.columns.count == 4)
        let back = try #require(r.columns.removingPane(2))
        #expect(back.columns.text == text)
        let r0 = try #require(c.splitting(pane: 0, at: 1))
        #expect(try #require(r0.columns.removingPane(1)).columns.text == text)
    }

    @Test func addThenRemoveRestoresTextWithoutTrailingBreakConfusion() throws {
        for text in ["T\nbody", "T\nbody\n", "T", "T\n", "T\r\nbody\r\n"] {
            let c = NoteColumns.parse(text)
            let added = try #require(c.addingEmptyPane())
            #expect(NoteColumns.parse(added.text).panes == added.panes)
            let removed = try #require(added.removingPane(1))
            #expect(removed.columns.text.hasPrefix(text) || removed.columns.text == text, "\(text.debugDescription) → \(removed.columns.text.debugDescription)")
            #expect(!removed.columns.text.contains(Self.sep))
        }
    }

    @Test func opsPreserveReparseOnVariedInputs() throws {
        for text in Self.roundTripSamples {
            let c = NoteColumns.parse(text)
            var results: [NoteColumns] = []
            if let a = c.addingEmptyPane() { results.append(a) }
            for p in 0..<c.count {
                if let s = c.splitting(pane: p, at: 0) { results.append(s.columns) }
                if let s = c.splitting(pane: p, at: c.panes[p].utf16.count) { results.append(s.columns) }
                if let s = c.splitting(pane: p, at: c.panes[p].utf16.count / 2) { results.append(s.columns) }
                if let r = c.removingPane(p) { results.append(r.columns) }
            }
            for r in results where !r.panes.contains(where: { $0.contains(Self.sep) || $0.contains("```") }) {
                let re = NoteColumns.parse(r.text)
                #expect(re.title == r.title && re.panes == r.panes, "from \(text.debugDescription): \(r.text.debugDescription)")
            }
        }
    }

    // MARK: Line mapping

    @Test func paneStartLinesMatchTheFile() {
        for text in Self.roundTripSamples {
            let c = NoteColumns.parse(text)
            let lines = TextLines.lines(in: text as NSString)
            let ns = text as NSString
            let starts = c.paneStartLines
            #expect(starts.count == c.count)
            for i in 0..<c.count {
                let n = c.paneLineCount(i)
                if i < c.count - 1 {
                    #expect(ns.substring(with: lines[starts[i] + n].range) == Self.sep, "\(text.debugDescription) pane \(i)")
                } else {
                    #expect(starts[i] + n == lines.count, "\(text.debugDescription) last")
                }
            }
        }
    }

    @Test func collapsedMappingRoundTrips() {
        let c = NoteColumns.parse("T\n- a\n  - a1\n\(Self.sep)\n- b\n\(Self.sep)\n\n- c\n- d")
        // file lines: 0 T, 1 a, 2 a1, 3 sep, 4 b, 5 sep, 6 "", 7 c, 8 d
        #expect(c.paneStartLines == [1, 4, 6])
        #expect(c.paneLineCount(0) == 2 && c.paneLineCount(1) == 1 && c.paneLineCount(2) == 3)
        let file = [CollapsedLine(line: 1, text: "- a"), CollapsedLine(line: 4, text: "- b"), CollapsedLine(line: 7, text: "- c"),
                    CollapsedLine(line: 3, text: "sep"), CollapsedLine(line: 0, text: "T")]
        let per = (0..<3).map { c.collapsed(file, inPane: $0) }
        #expect(per[0] == [CollapsedLine(line: 0, text: "- a")])
        #expect(per[1] == [CollapsedLine(line: 0, text: "- b")])
        #expect(per[2] == [CollapsedLine(line: 1, text: "- c")])
        #expect(c.fileCollapsed(per) == [file[0], file[1], file[2]])
    }

    @Test func zeroLinePaneOwnsNoCollapsedLines() {
        let c = NoteColumns.parse("T\n\(Self.sep)\nx")
        #expect(c.paneLineCount(0) == 0 && c.paneStartLines == [1, 2])
        #expect(c.collapsed([CollapsedLine(line: 1, text: "s")], inPane: 0).isEmpty)
        #expect(NoteColumns.parse("T\nA\n\(Self.sep)").paneLineCount(1) == 0)
    }}
