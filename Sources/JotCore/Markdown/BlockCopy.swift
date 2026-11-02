import Foundation

/// What the copy button of a code block / quote copies.
public struct BlockCopyTarget: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case code, quote }
    public var kind: Kind
    /// The whole block: first line start to the end of its last line (including the terminator).
    public var range: NSRange
    /// Content range (no terminator) of the block's first line (the opening fence for code).
    public var firstLine: NSRange
    /// Plain text to put on the pasteboard.
    public var text: String
}

public enum BlockCopy {
    /// The code block or quote containing `location`, or nil.
    /// - Code: the content lines exactly as stored (no fence lines, no language word).
    /// - Quote: the consecutive quote lines with their `> ` / `>` markers removed, joined by "\n".
    ///   The title line (line 0) never counts as a quote here.
    public static func target(at location: Int, in ns: NSString, blocks: [CodeBlock]? = nil) -> BlockCopyTarget? {
        let blocks = blocks ?? CodeBlocks.find(in: ns)
        let line = TextLines.lineRange(in: ns, at: min(location, ns.length))
        if CodeBlocks.role(ofLineAt: line.range.location, in: blocks) != nil,
           let b = blocks.last(where: { $0.open.location <= line.range.location }) {
            return BlockCopyTarget(kind: .code, range: b.range, firstLine: b.open, text: codeText(b, in: ns))
        }
        guard line.range.location > 0, MarkdownParser.parse(ns.substring(with: line.range) as NSString).isQuote else { return nil }
        func isQuote(_ l: LineInfo) -> Bool {
            l.range.location > 0 && CodeBlocks.role(ofLineAt: l.range.location, in: blocks) == nil
                && MarkdownParser.parse(ns.substring(with: l.range) as NSString).isQuote
        }
        var first = line, last = line
        while first.range.location > 0 {
            let prev = TextLines.lineRange(in: ns, at: first.range.location - 1)
            guard isQuote(prev) else { break }
            first = prev
        }
        while NSMaxRange(last.enclosingRange) < ns.length, last.enclosingRange.length > last.range.length {
            let next = TextLines.lineRange(in: ns, at: NSMaxRange(last.enclosingRange))
            guard isQuote(next) else { break }
            last = next
        }
        var parts: [String] = []
        var loc = first.range.location
        while true {
            let l = TextLines.lineRange(in: ns, at: loc)
            let s = ns.substring(with: l.range) as NSString
            let p = MarkdownParser.parse(s)
            parts.append(s.substring(from: p.contentStart))
            if l.range.location >= last.range.location { break }
            loc = NSMaxRange(l.enclosingRange)
        }
        let range = NSRange(location: first.range.location, length: NSMaxRange(last.enclosingRange) - first.range.location)
        return BlockCopyTarget(kind: .quote, range: range, firstLine: first.range, text: parts.joined(separator: "\n"))
    }

    /// Content lines of a code block, verbatim, without the trailing terminator.
    static func codeText(_ b: CodeBlock, in ns: NSString) -> String {
        let openLine = TextLines.lineRange(in: ns, at: b.open.location)
        let start = NSMaxRange(openLine.enclosingRange)
        guard openLine.enclosingRange.length > openLine.range.length else { return "" }  // fence is the last line
        var end = b.close?.location ?? ns.length
        // The newline before the closing fence (or the document's trailing newline).
        if end > start, CodeBlocks.isLineBreak(ns.character(at: end - 1)) { end -= 1 }
        guard end > start else { return "" }
        return ns.substring(with: NSRange(location: start, length: end - start))
    }
}
