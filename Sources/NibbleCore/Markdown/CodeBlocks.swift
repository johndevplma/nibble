import Foundation

/// Where a line sits in a fenced code block.
public enum CodeLineRole: Equatable, Sendable { case openingFence, closingFence, content }

/// A fenced code block (CommonMark-style backtick fences, column 0 only).
public struct CodeBlock: Equatable, Sendable {
    /// Content range (no terminator) of the opening fence line.
    public var open: NSRange
    /// Content range of the closing fence line; nil when the block is unclosed and runs to the end
    /// of the document.
    public var close: NSRange?
    /// Absolute range of the info word on the opening line (```` ```swift ```` → `swift`).
    public var language: NSRange?
    /// From the opening line start to the end of the closing line including its terminator, or to
    /// the end of the document.
    public var range: NSRange

    public func language(in ns: NSString) -> String? { language.map { ns.substring(with: $0) } }
}

/// Block context for fenced code. Block context is document-level (a fence changes every line
/// after it), unlike everything else in the model, which is line-local.
///
/// Rules:
/// - An opening fence is a line that starts at column 0 with three or more backticks, optionally
///   followed by an info string without backticks (`` ```swift ``).
/// - The block's closing fence is the next column-0 line of at least as many backticks followed
///   only by spaces/tabs. Anything else in between is literal content (`` ```swift `` too).
/// - No closing fence: the block runs to the end of the document (CommonMark).
/// - Indented fences are not fences.
/// - Line 0 is the title and never a fence (it renders as title text whatever it contains), so
///   the note's file name can't open a code block.
public enum CodeBlocks {
    static func isLineBreak(_ c: unichar) -> Bool {
        c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029 || c == 0x85
    }

    /// Start offsets of the lines (other than line 0) that begin with ```, ascending. Fast: a
    /// literal search for ``` rather than a walk over every line.
    public static func fenceCandidates(in ns: NSString) -> [Int] {
        var out: [Int] = []
        let len = ns.length
        var from = 0
        while from < len {
            let r = ns.range(of: "```", options: .literal, range: NSRange(location: from, length: len - from))
            guard r.location != NSNotFound else { break }
            let loc = r.location
            if loc > 0, isLineBreak(ns.character(at: loc - 1)) {
                out.append(loc)
                let end = NSMaxRange(TextLines.lineRange(in: ns, at: loc).enclosingRange)
                from = max(end, loc + 3)
            } else {
                from = loc + 1
            }
        }
        return out
    }

    /// All code blocks in the document, in order.
    public static func find(in ns: NSString) -> [CodeBlock] {
        var blocks: [CodeBlock] = []
        var open: (line: NSRange, ticks: Int, lang: NSRange?)? = nil
        for start in fenceCandidates(in: ns) {
            let line = TextLines.lineRange(in: ns, at: start).range
            let end = NSMaxRange(line)
            var j = start
            while j < end, ns.character(at: j) == 0x60 { j += 1 }
            let ticks = j - start
            var restStart = j
            while restStart < end, MarkdownParser.isSpace(ns.character(at: restStart)) { restStart += 1 }
            if let o = open {
                guard ticks >= o.ticks, restStart == end else { continue }  // literal content
                blocks.append(CodeBlock(open: o.line, close: line, language: o.lang,
                                        range: NSRange(location: o.line.location, length: NSMaxRange(TextLines.lineRange(in: ns, at: start).enclosingRange) - o.line.location)))
                open = nil
            } else {
                let rest = NSRange(location: j, length: end - j)
                guard ns.range(of: "`", options: .literal, range: rest).location == NSNotFound else { continue }
                var w = restStart
                while w < end, !MarkdownParser.isSpace(ns.character(at: w)) { w += 1 }
                open = (line, ticks, w > restStart ? NSRange(location: restStart, length: w - restStart) : nil)
            }
        }
        if let o = open {
            blocks.append(CodeBlock(open: o.line, close: nil, language: o.lang,
                                    range: NSRange(location: o.line.location, length: ns.length - o.line.location)))
        }
        return blocks
    }

    /// Role of the line starting at `lineStart` (binary search over `blocks`), nil outside code.
    public static func role(ofLineAt lineStart: Int, in blocks: [CodeBlock]) -> CodeLineRole? {
        var lo = 0, hi = blocks.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if blocks[mid].open.location <= lineStart { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return nil }
        let b = blocks[lo - 1]
        if lineStart == b.open.location { return .openingFence }
        guard let c = b.close else { return .content }
        if lineStart == c.location { return .closingFence }
        return lineStart < c.location ? .content : nil
    }

    /// Role of the line containing `location`.
    public static func role(at location: Int, in ns: NSString, blocks: [CodeBlock]? = nil) -> CodeLineRole? {
        let start = TextLines.lineRange(in: ns, at: min(location, ns.length)).range.location
        return role(ofLineAt: start, in: blocks ?? find(in: ns))
    }
}

extension MarkdownParser {
    /// A line inside a code block: literal text, only its leading whitespace is measured.
    public static func parseCode(_ ns: NSString, role: CodeLineRole) -> ParsedLine {
        let len = ns.length
        var indent = 0
        while indent < len, isSpace(ns.character(at: indent)) { indent += 1 }
        return ParsedLine(indentLength: indent, marker: nil, spans: [], length: len, isBlank: indent == len, code: role)
    }

    /// Parses the document line `line` with its block context.
    public static func parse(_ ns: NSString, line: LineInfo, blocks: [CodeBlock]) -> ParsedLine {
        let s = ns.substring(with: line.range) as NSString
        if let role = CodeBlocks.role(ofLineAt: line.range.location, in: blocks) { return parseCode(s, role: role) }
        return parse(s)
    }

    /// Every line of the document, parsed with block context.
    public static func parseDocument(_ ns: NSString) -> (infos: [LineInfo], lines: [ParsedLine]) {
        let infos = TextLines.lines(in: ns)
        let blocks = CodeBlocks.find(in: ns)
        return (infos, infos.map { parse(ns, line: $0, blocks: blocks) })
    }
}
