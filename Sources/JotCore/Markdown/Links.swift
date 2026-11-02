import Foundation

/// Link lookup for ⌘-click.
public enum MarkdownLinks {
    /// Schemes ⌘-click may open.
    public static let openableSchemes: Set<String> = ["http", "https", "mailto"]

    /// The link (`[text](url)` or bare URL) at `location`: its absolute range (whole span) and the
    /// absolute range of the clickable part (the link text, or the bare URL), plus its URL text.
    /// Nil in code (blocks or inline code) or outside links.
    public static func link(at location: Int, in ns: NSString) -> (range: NSRange, text: NSRange, url: String)? {
        let line = TextLines.lineRange(in: ns, at: min(location, ns.length))
        guard CodeBlocks.role(ofLineAt: line.range.location, in: CodeBlocks.find(in: ns)) == nil else { return nil }
        let p = MarkdownParser.parse(ns.substring(with: line.range) as NSString)
        let rel = location - line.range.location
        for s in p.spans where (s.style == .link || s.style == .url) && rel >= s.range.location && rel < NSMaxRange(s.range) {
            guard let u = s.url else { continue }
            let base = line.range.location
            return (NSRange(location: base + s.range.location, length: s.range.length),
                    NSRange(location: base + s.contentRange.location, length: s.contentRange.length),
                    (ns.substring(with: line.range) as NSString).substring(with: u))
        }
        return nil
    }

    /// The URL to open for a link's url text, or nil when its scheme isn't openable.
    public static func openableURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), openableSchemes.contains(scheme) else { return nil }
        return url
    }
}
