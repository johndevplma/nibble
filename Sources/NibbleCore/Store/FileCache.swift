import Foundation

/// What lists show of a note.
public struct NotePreview: Equatable, Sendable {
    public var title: String
    public var snippet: String
    init(_ text: String) {
        title = TitleSanitizer.displayTitle(forText: text)
        snippet = NoteListing.snippet(of: text)
    }
}

/// One version (modification date) of a note file, as lists and search use it.
final class CachedFile: @unchecked Sendable {   // `body` is guarded by `lock`; the rest is constant
    let path: String
    let modified: Date
    let preview: NotePreview
    private let text: String
    private let lock = NSLock()
    private var body: SearchBody?

    init(url: URL, modified: Date) {
        path = url.path
        self.modified = modified
        text = NoteFile.displayText(url)
        preview = NotePreview(text)
    }

    var hasSearchBody: Bool { lock.withLock { body != nil } }
    var searchBody: SearchBody {
        lock.withLock {
            if let body { return body }
            let b = SearchBody(text); body = b; return b
        }
    }
}

/// A search term, prepared once for many notes.
struct SearchQuery {
    let text: String
    /// Lowercased bytes when the term is plain ASCII (nil otherwise).
    let ascii: [UInt8]?
    init(_ text: String) {
        self.text = text
        ascii = text.utf8.allSatisfy { $0 < 128 } ? Array(text.lowercased().utf8) : nil
    }
}

/// A note's body as search sees it: its lines without the title and Markdown markers.
struct SearchBody: Sendable {
    private let plain: String
    /// Lowercased bytes when the body is plain ASCII: those can be scanned directly. Other text
    /// needs the slower case- and accent-insensitive comparison.
    private let ascii: [UInt8]?

    init(_ text: String) {
        var lines: [String] = []
        NoteListing.forEachBodyLine(of: text) { raw in
            let s = NoteListing.plain(String(raw))
            if !s.isEmpty { lines.append(s) }
            return true
        }
        var joined = lines.joined(separator: "\n")
        joined.makeContiguousUTF8()
        plain = joined
        ascii = joined.utf8.allSatisfy { $0 < 128 } ? joined.utf8.map { (0x41...0x5A).contains($0) ? $0 | 0x20 : $0 } : nil
    }

    /// The first line with a match, with a little lead-in so the match stays visible in a one-line row.
    func snippet(for q: SearchQuery) -> String? {
        guard !plain.isEmpty, !q.text.isEmpty else { return nil }
        if let ascii, let needle = q.ascii {
            let found = ascii.withUnsafeBytes { h in needle.withUnsafeBytes { memmem(h.baseAddress!, h.count, $0.baseAddress!, $0.count) } != nil }
            if !found { return nil }
        } else if ascii != nil, !q.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8.allSatisfy({ $0 < 128 }) {
            return nil   // letters that no ASCII text can match
        }
        let ns = plain as NSString
        let hit = ns.range(of: q.text, options: [.caseInsensitive, .diacriticInsensitive])
        guard hit.location != NSNotFound else { return nil }
        let line = ns.substring(with: TextLines.lineRange(in: ns, at: hit.location).range) as NSString
        let inLine = line.range(of: q.text, options: [.caseInsensitive, .diacriticInsensitive])
        guard inLine.location != NSNotFound else { return nil }
        let start = max(0, inLine.location - 12)
        let safeStart = start == 0 ? 0 : line.rangeOfComposedCharacterSequence(at: start).location
        return (safeStart > 0 ? "…" : "") + String(line.substring(from: safeStart).prefix(140))
    }
}

/// Runs `body` for every item, on all cores when there are enough of them to be worth it.
func concurrentForEach<T: Sendable>(_ items: [T], _ body: @Sendable (T) -> Void) {
    guard items.count > 16 else { items.forEach(body); return }
    let chunk = 16
    DispatchQueue.concurrentPerform(iterations: (items.count + chunk - 1) / chunk) { c in
        for i in (c * chunk)..<min(items.count, (c + 1) * chunk) { autoreleasepool { body(items[i]) } }
    }
}

func concurrentMap<T: Sendable, R: Sendable>(_ items: [T], _ transform: @Sendable (T) -> R) -> [R] {
    let lock = NSLock()
    nonisolated(unsafe) var out = [R?](repeating: nil, count: items.count)
    concurrentForEach(Array(items.indices)) { i in
        let r = transform(items[i])
        lock.withLock { out[i] = r }
    }
    return out.compactMap { $0 }
}
