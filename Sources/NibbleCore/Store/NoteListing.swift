import Foundation

/// One row of the note list (main window middle column, popover recents, search results).
public struct NoteSummary: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public var url: URL
    public var title: String
    /// First line of body text after the title, Markdown markers stripped; or, for search,
    /// the line around the first match.
    public var snippet: String
    /// UTF-16 ranges in `title` / `snippet` matching the search query (empty outside search).
    public var titleMatches: [NSRange]
    public var snippetMatches: [NSRange]
    public var modified: Date
    public var created: Date
    /// Folder path relative to the workspace ("" for the top level).
    public var folder: String
    public var pinned: Bool
}

/// Note list order (View → Sort By, and the list header's menu). App-wide, not per folder.
public struct NoteSort: Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case edited, created, title
        public var displayName: String {
            switch self { case .edited: "Date Edited"; case .created: "Date Created"; case .title: "Title" }
        }
    }
    public var field: Field
    /// Dates: oldest first. Title: A to Z.
    public var ascending: Bool
    public init(field: Field, ascending: Bool) { self.field = field; self.ascending = ascending }

    /// Date Edited, newest first.
    public static let standard = NoteSort(field: .edited, ascending: false)
    /// What a field starts with when picked: dates newest first, titles A to Z.
    public static func defaultOrder(for field: Field) -> NoteSort { NoteSort(field: field, ascending: field == .title) }

    /// Labels for the two directions of the current field.
    public var directionNames: (ascending: String, descending: String) {
        field == .title ? ("A to Z", "Z to A") : ("Oldest First", "Newest First")
    }

    public static let fieldKey = "nibble.sortField"
    public static let ascendingKey = "nibble.sortAscending"

    /// Missing or unknown values read as `.standard`.
    public static func load(from defaults: UserDefaults) -> NoteSort {
        guard let f = defaults.string(forKey: fieldKey).flatMap(Field.init(rawValue:)) else { return .standard }
        return NoteSort(field: f, ascending: defaults.object(forKey: ascendingKey) as? Bool ?? defaultOrder(for: f).ascending)
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(field.rawValue, forKey: Self.fieldKey)
        defaults.set(ascending, forKey: Self.ascendingKey)
    }
}

/// What the note list shows.
public enum NoteScope: Hashable, Sendable {
    /// Every note in the workspace, newest first.
    case allNotes
    /// Notes directly in this folder (the workspace root = its top-level notes).
    case folder(URL)
}

public enum NoteListing {
    /// Plain-text preview line: skips the title line, blank lines, rules, column separators and code fence lines
    /// (```` ``` ````); strips list, checkbox, heading, quote and inline markers (a link keeps its text).
    public static func snippet(of text: String, maxLength: Int = 140) -> String {
        var out = ""
        forEachBodyLine(of: text) { line in
            // Long enough for the preview even when markers are dropped.
            let s = plain(String(line.prefix(4000)))
            if s.isEmpty { return true }
            out = String(s.prefix(maxLength))
            return false
        }
        return out
    }

    /// Calls `body` for each line after the title that can hold text (no blank lines, code fences
    /// or column separators) until it returns false. Reads no further than that.
    static func forEachBodyLine(of text: String, _ body: (Substring) -> Bool) {
        let u = text.utf8
        guard var start = u.firstIndex(of: 0x0A).map(u.index(after:)) else { return }
        while start < u.endIndex {
            let end = u[start...].firstIndex(of: 0x0A) ?? u.endIndex
            var stop = end
            if stop > start, u[u.index(before: stop)] == 0x0D { stop = u.index(before: stop) }
            let line = text[start..<stop]
            if !line.isEmpty, !line.hasPrefix("```"), !isColumnSeparator(line), !body(line) { return }
            guard end < u.endIndex else { return }
            start = u.index(after: end)
        }
    }

    /// A `<!-- column -->` line between panes is never preview text.
    static func isColumnSeparator(_ raw: Substring) -> Bool {
        (raw.hasSuffix("\r") ? raw.dropLast() : raw) == Substring(NoteColumns.separator)
    }

    /// One line with Markdown markers removed.
    public static func plain(_ line: String) -> String {
        let p = MarkdownParser.parse(line)
        guard !p.isRule else { return "" }
        let ns = line as NSString
        let start = p.contentStart
        guard start < ns.length else { return "" }
        guard !p.spans.isEmpty else { return ns.substring(from: start).trimmingCharacters(in: .whitespaces) }
        // Copy what lies between the hidden markers.
        let hidden = p.spans.flatMap { [$0.openRange, $0.closeRange] }.sorted { $0.location < $1.location }
        var out = ""
        var i = start
        for h in hidden where h.length > 0 {
            if h.location > i { out += ns.substring(with: NSRange(location: i, length: h.location - i)) }
            i = max(i, NSMaxRange(h))
        }
        if i < ns.length { out += ns.substring(from: i) }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Case- and diacritic-insensitive occurrences of `query` in `s`.
    public static func matches(of query: String, in s: String) -> [NSRange] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let ns = s as NSString
        var out: [NSRange] = []
        var from = 0
        while from < ns.length {
            let r = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: ns.length - from))
            guard r.location != NSNotFound else { break }
            out.append(r)
            from = NSMaxRange(r)
        }
        return out
    }

    /// Search snippet: the matching body line (markers stripped) with some context before the match.
    static func searchSnippet(_ text: String, query: String) -> String? {
        SearchBody(text).snippet(for: SearchQuery(query.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// In `sort` order; with `pinnedFirst`, pinned notes lead (in the same order among themselves).
    /// Ties: by title A to Z, then by date edited newest first.
    public static func sorted(_ notes: [NoteSummary], by sort: NoteSort = .standard, pinnedFirst: Bool = false) -> [NoteSummary] {
        func byTitle(_ a: NoteSummary, _ b: NoteSummary) -> ComparisonResult { a.title.localizedStandardCompare(b.title) }
        return notes.sorted { a, b in
            if pinnedFirst, a.pinned != b.pinned { return a.pinned }
            let primary: ComparisonResult
            switch sort.field {
            case .edited: primary = a.modified == b.modified ? .orderedSame : (a.modified < b.modified ? .orderedAscending : .orderedDescending)
            case .created: primary = a.created == b.created ? .orderedSame : (a.created < b.created ? .orderedAscending : .orderedDescending)
            case .title: primary = byTitle(a, b)
            }
            if primary != .orderedSame { return sort.ascending ? primary == .orderedAscending : primary == .orderedDescending }
            if sort.field != .title, byTitle(a, b) != .orderedSame { return byTitle(a, b) == .orderedAscending }
            return a.modified > b.modified
        }
    }
}

extension NoteStore {
    /// Notes for the list column in `sort` order, pinned notes first.
    public func notes(in scope: NoteScope, workspace id: UUID, sort: NoteSort = .standard) -> [NoteSummary] {
        guard let ws = workspace(id: id) else { return [] }
        let items: [NoteItem]
        switch scope {
        case .allNotes:
            items = allNoteItems(trees[ws.id] ?? [])
        case .folder(let url):
            let p = Self.norm(url).path
            if p == ws.url.path { items = directNotes(trees[ws.id] ?? []) }
            else { items = folderNode(p, in: trees[ws.id] ?? []).map { directNotes($0.children) } ?? [] }
        }
        let pins = pinnedPaths(in: ws)
        return NoteListing.sorted(items.map { summary($0, in: ws, pins: pins) }, by: sort, pinnedFirst: true)
    }

    /// The most recently modified notes in the workspace (popover; pins don't apply).
    public func recentNotes(in id: UUID, limit: Int = 50) -> [NoteSummary] {
        guard let ws = workspace(id: id) else { return [] }
        let pins = pinnedPaths(in: ws)
        let all = allNoteItems(trees[ws.id] ?? []).map { summary($0, in: ws, pins: pins) }
        return Array(NoteListing.sorted(all).prefix(limit))
    }

    /// Workspace-wide search in titles and bodies (including unsaved text), in `sort` order
    /// (pins don't apply), with match ranges for highlighting.
    public func searchNotes(_ query: String, in id: UUID, sort: NoteSort = .standard) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let ws = workspace(id: id) else { return [] }
        let pins = pinnedPaths(in: ws)
        let search = SearchQuery(q)
        let items = allNoteItems(trees[ws.id] ?? [])
        // Bodies are stripped of Markdown once per file version, in parallel, then kept.
        let files = items.map { cachedFile($0.url, modified: $0.modified) }
        concurrentForEach(files.filter { !$0.hasSearchBody }) { _ = $0.searchBody }
        var out: [NoteSummary] = []
        for (item, file) in zip(items, files) {
            var s = summary(item, in: ws, pins: pins)
            let body = openDocument(atPath: item.url.path)?.searchBody ?? file.searchBody
            let titleHits = NoteListing.matches(of: q, in: s.title)
            let bodySnippet = body.snippet(for: search)
            guard !titleHits.isEmpty || bodySnippet != nil else { continue }
            s.titleMatches = titleHits
            if let bodySnippet { s.snippet = bodySnippet }
            s.snippetMatches = NoteListing.matches(of: q, in: s.snippet)
            out.append(s)
        }
        return NoteListing.sorted(out, by: sort)
    }

    // MARK: Helpers

    /// Uses the open document's title and preview when there is one, so unsaved edits show. The
    /// title is the first line (`TitleSanitizer.displayTitle`), never the file name.
    private func summary(_ n: NoteItem, in ws: Workspace, pins: Set<String>) -> NoteSummary {
        let path = n.url.path
        let preview = openDocument(atPath: path)?.preview ?? cachedFile(n.url, modified: n.modified).preview
        let rel = path.dropFirst(ws.url.path.count + 1)
        let folder = rel.lastIndex(of: "/").map { String(rel[..<$0]) } ?? ""
        return NoteSummary(url: n.url, title: preview.title, snippet: preview.snippet,
                           titleMatches: [], snippetMatches: [], modified: n.modified, created: n.created,
                           folder: folder, pinned: !pins.isEmpty && pins.contains(String(rel)))
    }

    private func directNotes(_ nodes: [TreeNode]) -> [NoteItem] {
        nodes.compactMap { if case .note(let n) = $0 { return n }; return nil }
    }

    private func allNoteItems(_ nodes: [TreeNode]) -> [NoteItem] {
        nodes.flatMap { node -> [NoteItem] in
            switch node {
            case .note(let n): return [n]
            case .folder(let f): return allNoteItems(f.children)
            }
        }
    }

    private func folderNode(_ path: String, in nodes: [TreeNode]) -> FolderItem? {
        for case .folder(let f) in nodes {
            if f.url.path == path { return f }
            if path.hasPrefix(f.url.path + "/"), let hit = folderNode(path, in: f.children) { return hit }
        }
        return nil
    }
}
