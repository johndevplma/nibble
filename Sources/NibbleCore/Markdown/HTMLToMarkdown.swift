import Foundation

/// Converts pasted rich text (HTML) to the Markdown subset Nibble speaks: `**bold**`, `*italic*`,
/// `~~strike~~`, `` `code` ``, `[text](url)`, `#` headings, `- ` / `1. ` lists with 2-space
/// nesting, `- [ ]` / `- [x]` checkboxes, `> ` quotes, fenced `pre`, `---`. Images, colors, fonts
/// and sizes are dropped. Styles come from tags and from inline CSS (Google Docs marks bold as
/// `<span style="font-weight:700">` inside a `<b style="font-weight:normal">` wrapper).
public enum HTMLToMarkdown {
    public struct Result: Equatable, Sendable {
        public var markdown: String
        /// Every visible character was monospaced (code copied from an editor or terminal):
        /// callers paste the plain text instead of backticking each line.
        public var allMonospace: Bool
        public init(markdown: String, allMonospace: Bool) { self.markdown = markdown; self.allMonospace = allMonospace }
    }

    /// More than any real page nests, and far less than would exhaust the stack.
    static let maxDepth = 400
    static let maxTags = 50_000
    static let maxBytes = 8 << 20

    /// Nil when there is nothing to convert, or the HTML is too large or too deeply nested to
    /// convert safely (the caller then pastes the plain text). A web page controls what it puts on
    /// the clipboard, and both the parser and the walk below recurse once per nesting level.
    public static func convert(_ html: String) -> Result? {
        guard html.utf8.count <= maxBytes, isReasonable(html) else { return nil }
        // On its own thread for the stack: `isReasonable` can't foresee everything the parser does
        // to malformed HTML, and running out of stack would take the app down.
        nonisolated(unsafe) var out: Result?
        let done = DispatchSemaphore(value: 0)
        let t = Thread {
            autoreleasepool { out = parse(html) }
            done.signal()
        }
        t.stackSize = 256 << 20   // address space; only what is used becomes memory
        t.qualityOfService = .userInteractive
        t.start()
        done.wait()
        return out
    }

    /// Elements that never nest: no content, or a new one closes the last.
    private static let unnested: Set<String> = ["br", "img", "hr", "input", "meta", "link", "col", "wbr", "area", "base", "embed", "source", "track", "param",
                                                "p", "li", "td", "th", "tr", "dt", "dd", "option", "tbody", "thead", "tfoot"]

    /// Counts tags and how deep they nest, without building anything.
    static func isReasonable(_ html: String) -> Bool {
        var html = html
        return html.withUTF8 { b in
            var open: [String] = []
            var tags = 0, i = 0
            func isLetter(_ c: UInt8) -> Bool { (0x61...0x7A).contains(c | 0x20) }
            while i + 1 < b.count {
                guard b[i] == 0x3C /* < */ else { i += 1; continue }
                let closing = b[i + 1] == 0x2F
                var j = closing ? i + 2 : i + 1
                guard j < b.count, isLetter(b[j]) else { i += 1; continue }
                let s = j
                while j < b.count, isLetter(b[j]) || (0x30...0x39).contains(b[j]) { j += 1 }
                i = j
                let name = String(decoding: b[s..<min(j, s + 16)], as: UTF8.self).lowercased()
                if unnested.contains(name) { if !closing { tags += 1 } }
                else if closing { if let k = open.suffix(16).lastIndex(of: name) { open.removeSubrange(k...) } }
                else {
                    tags += 1
                    open.append(name)
                    if open.count > maxDepth { return false }
                }
                if tags > maxTags { return false }
            }
            return true
        }
    }

    private static func depthIsSafe(_ root: XMLNode) -> Bool {
        var level: [XMLNode] = [root], depth = 0
        while !level.isEmpty {
            depth += 1
            if depth > maxDepth * 3 { return false }
            level = level.flatMap { $0.children ?? [] }
        }
        return true
    }

    private static func parse(_ html: String) -> Result? {
        // A bare fragment (`<i>x</i>`) would become the document root itself; give it a body.
        let lower = html.lowercased()
        let source = lower.contains("<body") || lower.contains("<html") ? html : "<html><body>" + html + "</body></html>"
        guard let data = source.data(using: .utf8),
              let doc = try? XMLDocument(data: data, options: [.documentTidyHTML, .nodePreserveWhitespace]),
              let root = doc.rootElement(), depthIsSafe(root) else { return nil }
        let body = root.elements(forName: "body").first ?? root
        var w = Writer()
        w.blockChildren(body, Styles())
        w.flush()
        let md = finish(w.lines)
        return Result(markdown: md, allMonospace: w.sawMono && !w.sawProse)
    }

    // MARK: Styles

    public struct Styles: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Styles(rawValue: 1), italic = Styles(rawValue: 2), strike = Styles(rawValue: 4), code = Styles(rawValue: 8)
    }

    static let skipped: Set<String> = ["head", "style", "script", "title", "meta", "link", "img", "noscript", "svg", "template", "iframe", "object", "button", "select", "option"]
    static let paragraphBlocks: Set<String> = ["p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre", "ul", "ol", "table", "hr", "figure", "dl"]
    static let lineBlocks: Set<String> = ["div", "section", "article", "header", "footer", "main", "nav", "aside", "li", "tr", "dt", "dd", "address", "body", "html", "tbody", "thead", "tfoot", "caption", "figcaption"]
    static var blockNames: Set<String> { paragraphBlocks.union(lineBlocks) }

    static func name(_ e: XMLElement) -> String { (e.name ?? "").lowercased() }

    static func css(_ e: XMLElement) -> [String: String] {
        guard let style = e.attribute(forName: "style")?.stringValue else { return [:] }
        var out: [String: String] = [:]
        for decl in style.split(separator: ";") {
            let kv = decl.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    static let monoFonts = ["mono", "courier", "menlo", "monaco", "consolas", "sf mono", "inconsolata", "fira code", "source code"]

    static func styles(of e: XMLElement, inherited: Styles) -> Styles {
        var s = inherited
        switch name(e) {
        case "b", "strong": s.insert(.bold)
        case "i", "em", "cite", "var": s.insert(.italic)
        case "s", "strike", "del": s.insert(.strike)
        case "code", "kbd", "samp", "tt": s.insert(.code)
        default: break
        }
        let c = css(e)
        if let w = c["font-weight"] {
            if ["bold", "bolder", "600", "700", "800", "900"].contains(w) { s.insert(.bold) }
            else if ["normal", "lighter", "100", "200", "300", "400", "500"].contains(w) { s.remove(.bold) }
        }
        if let st = c["font-style"] { if st.contains("italic") || st.contains("oblique") { s.insert(.italic) } else if st == "normal" { s.remove(.italic) } }
        if let td = c["text-decoration"] ?? c["text-decoration-line"], td.contains("line-through") { s.insert(.strike) }
        if let f = c["font-family"], monoFonts.contains(where: { f.contains($0) }) { s.insert(.code) }
        if name(e) == "font", let f = e.attribute(forName: "face")?.stringValue?.lowercased(), monoFonts.contains(where: { f.contains($0) }) { s.insert(.code) }
        return s
    }

    static func hasBlockDescendant(_ e: XMLElement) -> Bool {
        for c in e.children ?? [] {
            guard let ce = c as? XMLElement else { continue }
            if blockNames.contains(name(ce)) { return true }
            if hasBlockDescendant(ce) { return true }
        }
        return false
    }

    static func collapse(_ s: String) -> String {
        var out = ""
        var space = false
        for ch in s {
            if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" || ch == "\u{00A0}" {
                if !space { out.append(" "); space = true }
            } else { out.append(ch); space = false }
        }
        return out
    }

    /// Wraps inline text in markers for the styles that start here; surrounding spaces stay outside.
    public static func wrap(_ text: String, _ s: Styles) -> String {
        guard !s.isEmpty else { return text }
        let lead = String(text.prefix(while: { $0 == " " }))
        let trail = String(text.reversed().prefix(while: { $0 == " " }))
        let core = text.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        guard !core.isEmpty, !core.allSatisfy({ $0 == "\n" }) else { return text }
        var t = core
        if s.contains(.code), !t.contains("`"), !t.contains("\n") { t = "`" + t + "`" }
        if s.contains(.strike) { t = "~~" + t + "~~" }
        if s.contains(.italic) { t = "*" + t + "*" }
        if s.contains(.bold) { t = "**" + t + "**" }
        return lead + t + String(trail.reversed())
    }

    // MARK: Writer

    struct Writer {
        var lines: [String] = []
        var current = ""
        /// Prefix of the next emitted line of the current block, and of the lines after it.
        var firstPrefix = ""
        var contPrefix = ""
        var listDepth = 0
        var quoteDepth = 0
        var needBlank = false
        var sawMono = false
        var sawProse = false

        var quotePrefix: String { String(repeating: "> ", count: quoteDepth) }

        mutating func emit(_ line: String) {
            if needBlank, let last = lines.last, !last.trimmingCharacters(in: .whitespaces).isEmpty {
                // Inside a quote that's already going, the blank line stays part of it.
                lines.append(quoteDepth > 0 && last.hasPrefix(">") ? ">" : "")
            }
            needBlank = false
            lines.append(line)
        }

        /// Writes the inline buffer as lines (`<br>` = "\n").
        /// Whitespace-only runs vanish; an explicit `<br>` (e.g. Apple Notes' `<div><br></div>`)
        /// still makes an empty line.
        mutating func flush() {
            guard !current.isEmpty else { return }
            let hadBreak = current.contains("\n")
            var parts = current.components(separatedBy: "\n")
            if parts.count > 1, parts.last?.trimmingCharacters(in: .whitespaces) == "" { parts.removeLast() }
            current = ""
            if !hadBreak, parts.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { return }
            for p in parts {
                emit(quotePrefix + firstPrefix + p.trimmingCharacters(in: .whitespaces))
                firstPrefix = contPrefix
            }
        }

        mutating func inline(_ node: XMLNode, _ active: Styles, opened: Styles) -> String {
            if node.kind == .text {
                let raw = node.stringValue ?? ""
                let text = HTMLToMarkdown.collapse(raw)
                if !text.trimmingCharacters(in: .whitespaces).isEmpty { if active.contains(.code) { sawMono = true } else { sawProse = true } }
                return HTMLToMarkdown.wrap(text, active.subtracting(opened))
            }
            guard let e = node as? XMLElement else { return "" }
            let n = HTMLToMarkdown.name(e)
            if HTMLToMarkdown.skipped.contains(n) { return "" }
            if n == "br" { return "\n" }
            if n == "input" {
                // Checkbox outside a list item: keep it as text.
                guard e.attribute(forName: "type")?.stringValue?.lowercased() == "checkbox" else { return "" }
                return e.attribute(forName: "checked") != nil ? "[x] " : "[ ] "
            }
            let s = HTMLToMarkdown.styles(of: e, inherited: active)
            var inner = ""
            for c in e.children ?? [] { inner += inline(c, s, opened: s) }
            if n == "a", let href = e.attribute(forName: "href")?.stringValue, !href.isEmpty, !href.hasPrefix("#"), !href.lowercased().hasPrefix("javascript:") {
                let label = inner.trimmingCharacters(in: .whitespaces)
                let link = label.isEmpty || label == href ? href : "[" + label + "](" + href.replacingOccurrences(of: " ", with: "%20") + ")"
                return HTMLToMarkdown.wrap(link, s.subtracting(opened).subtracting(.code))
            }
            return HTMLToMarkdown.wrap(inner, s.subtracting(opened))
        }

        /// Children of a block element: runs of inline nodes go into the current line(s).
        mutating func blockChildren(_ e: XMLElement, _ active: Styles) {
            for c in e.children ?? [] {
                if let ce = c as? XMLElement {
                    let n = HTMLToMarkdown.name(ce)
                    if HTMLToMarkdown.skipped.contains(n) { continue }
                    if HTMLToMarkdown.blockNames.contains(n) || (HTMLToMarkdown.hasBlockDescendant(ce)) {
                        flush()
                        block(ce, active)
                        continue
                    }
                }
                current += inline(c, active, opened: active)
            }
        }

        mutating func block(_ e: XMLElement, _ inherited: Styles) {
            let n = HTMLToMarkdown.name(e)
            let s = HTMLToMarkdown.styles(of: e, inherited: inherited)
            let paragraph = HTMLToMarkdown.paragraphBlocks.contains(n) && listDepth == 0
            if paragraph { needBlank = true }
            let savedFirst = firstPrefix, savedCont = contPrefix
            switch n {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                let level = Int(String(n.dropFirst())) ?? 1
                firstPrefix = String(repeating: "#", count: level) + " "; contPrefix = ""
                // Heading text is already emphasized: drop bold from the heading itself.
                blockChildren(e, s.subtracting(.bold))
                flush()
            case "ul", "ol":
                listDepth += 1
                var number = Int(e.attribute(forName: "start")?.stringValue ?? "") ?? 1
                for c in e.children ?? [] {
                    guard let li = c as? XMLElement else { continue }
                    if HTMLToMarkdown.name(li) == "li" {
                        listItem(li, s, ordered: n == "ol", number: number)
                        number += 1
                    } else if ["ul", "ol"].contains(HTMLToMarkdown.name(li)) {
                        block(li, s)   // a nested list directly inside a list
                    }
                }
                listDepth -= 1
                firstPrefix = savedFirst; contPrefix = savedCont
            case "blockquote":
                quoteDepth += 1
                blockChildren(e, s)
                flush()
                quoteDepth -= 1
            case "pre":
                flush()
                let code = (e.stringValue ?? "").replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
                if !code.isEmpty { sawMono = true }
                emit(quotePrefix + "```")
                for l in code.components(separatedBy: "\n") { lines.append(quotePrefix + l) }
                lines.append(quotePrefix + "```")
                needBlank = true
            case "hr":
                flush()
                emit("---")
                needBlank = true
            case "tr":
                // A table row: its cells on one line.
                var cells: [String] = []
                for c in e.children ?? [] {
                    guard let td = c as? XMLElement else { continue }
                    var cell = ""
                    for x in td.children ?? [] { cell += inline(x, s, opened: s) }
                    cells.append(cell.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces))
                }
                current = cells.filter { !$0.isEmpty }.joined(separator: " | ")
                flush()
            default:
                blockChildren(e, s)
                flush()
            }
            firstPrefix = savedFirst; contPrefix = savedCont
            if paragraph { needBlank = true }
        }

        mutating func listItem(_ li: XMLElement, _ s: Styles, ordered: Bool, number: Int) {
            flush()
            let indent = String(repeating: "  ", count: max(0, listDepth - 1))
            var marker = ordered ? "\(number). " : "- "
            if let box = HTMLToMarkdown.checkbox(in: li) { marker = box ? "- [x] " : "- [ ] " }
            firstPrefix = indent + marker
            contPrefix = indent + String(repeating: " ", count: marker.count)
            let before = lines.count
            blockChildren(li, s)
            flush()
            // An item with no text still gets its marker.
            if lines.count == before { emit(quotePrefix + indent + marker.trimmingCharacters(in: .whitespaces)) }
        }
    }

    /// A checkbox `<input type=checkbox>` directly in a list item (not in a nested list).
    static func checkbox(in li: XMLElement) -> Bool? {
        for c in li.children ?? [] {
            guard let e = c as? XMLElement else { continue }
            let n = name(e)
            if n == "ul" || n == "ol" { continue }
            if n == "input", e.attribute(forName: "type")?.stringValue?.lowercased() == "checkbox" {
                e.detach()
                return e.attribute(forName: "checked") != nil
            }
            if let found = checkbox(in: e) { return found }
        }
        return nil
    }

    /// Trailing spaces trimmed, runs of blank lines collapsed to one, leading/trailing blanks dropped.
    public static func finish(_ lines: [String]) -> String {
        var out: [String] = []
        for l in lines {
            var t = l
            while t.hasSuffix(" ") { t.removeLast() }
            let blank = t.isEmpty || t == ">"
            if blank, let last = out.last, last.isEmpty || last == ">" { continue }
            out.append(t)
        }
        while let f = out.first, f.isEmpty || f == ">" { out.removeFirst() }
        while let l = out.last, l.isEmpty || l == ">" { out.removeLast() }
        return out.joined(separator: "\n")
    }
}
