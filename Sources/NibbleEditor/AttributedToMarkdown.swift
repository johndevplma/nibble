import AppKit
import NibbleCore

/// Pasted RTF / RTFD → Markdown: bold, italic, strikethrough, links and monospaced runs per
/// paragraph; list paragraphs (TextEdit writes "\t•\t" / "\t1.\t" markers and text lists) become
/// `- ` / `1. ` items with 2-space nesting. Fonts, sizes and colors are dropped.
enum AttributedToMarkdown {
    static func convert(_ a: NSAttributedString) -> HTMLToMarkdown.Result {
        let ns = a.string as NSString
        var lines: [String] = []
        var sawMono = false, sawProse = false
        var loc = 0
        while loc < ns.length {
            let para = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            var content = para
            while content.length > 0, let u = Unicode.Scalar(ns.character(at: NSMaxRange(content) - 1)),
                  CharacterSet.newlines.contains(u) { content.length -= 1 }
            var prefix = ""
            // List marker text ("\t•\t", "•\t", "\t1.\t").
            let text = ns.substring(with: content)
            let style = content.length > 0 ? a.attribute(.paragraphStyle, at: content.location, effectiveRange: nil) as? NSParagraphStyle : nil
            let depth = max(1, style?.textLists.count ?? 0)
            if let m = text.range(of: #"^\t?([•◦▪‣·\-–*]|\d+[.)])\t"#, options: .regularExpression) {
                let marker = text[m].trimmingCharacters(in: .whitespaces)
                let ordered = marker.first?.isNumber == true
                prefix = String(repeating: "  ", count: depth - 1) + (ordered ? marker.replacingOccurrences(of: ")", with: ".") + " " : "- ")
                let n = (String(text[m]) as NSString).length
                content = NSRange(location: content.location + n, length: content.length - n)
            }
            var line = ""
            var run = ""
            var runKey: (HTMLToMarkdown.Styles, String?)? = nil
            func close() {
                guard let k = runKey else { return }
                var t = HTMLToMarkdown.wrap(run, k.0.subtracting(k.1 != nil ? [.code] : []))
                if let url = k.1 {
                    let label = run.trimmingCharacters(in: .whitespaces)
                    t = label.isEmpty || label == url ? url : HTMLToMarkdown.wrap("[" + label + "](" + url + ")", k.0.subtracting(.code))
                }
                line += t
                run = ""; runKey = nil
            }
            a.enumerateAttributes(in: content) { attrs, r, _ in
                let s = ns.substring(with: r)
                var st: HTMLToMarkdown.Styles = []
                if let f = attrs[.font] as? NSFont {
                    let traits = NSFontManager.shared.traits(of: f)
                    if traits.contains(.boldFontMask) || EditorTheme.weight(of: f) >= 0.3 { st.insert(.bold) }
                    if traits.contains(.italicFontMask) { st.insert(.italic) }
                    if f.isFixedPitch || f.fontDescriptor.symbolicTraits.contains(.monoSpace) { st.insert(.code) }
                }
                if (attrs[.obliqueness] as? CGFloat ?? 0) > 0 { st.insert(.italic) }
                if (attrs[.strikethroughStyle] as? Int ?? 0) != 0 { st.insert(.strike) }
                let link = (attrs[.link] as? URL)?.absoluteString ?? (attrs[.link] as? String)
                if !s.trimmingCharacters(in: .whitespaces).isEmpty { if st.contains(.code) { sawMono = true } else { sawProse = true } }
                if let k = runKey, k.0 == st, k.1 == link { run += s } else { close(); runKey = (st, link); run = s }
            }
            close()
            lines.append(prefix + line.replacingOccurrences(of: "\u{2028}", with: "\n"))
            loc = NSMaxRange(para)
        }
        return HTMLToMarkdown.Result(markdown: HTMLToMarkdown.finish(lines), allMonospace: sawMono && !sawProse)
    }
}
