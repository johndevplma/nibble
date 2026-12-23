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

    public static let fieldKey = "jot.sortField"
    public static let ascendingKey = "jot.sortAscending"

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
        var first = true
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if first { first = false; continue }
            if raw.hasPrefix("```") || isColumnSeparator(raw) { continue }
            let s = plain(String(raw))
            if !s.isEmpty { return String(s.prefix(maxLength)) }
        }
        return ""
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
        var hidden = IndexSet()
        for s in p.spans {
            hidden.insert(integersIn: s.openRange.location..<NSMaxRange(s.openRange))
            hidden.insert(integersIn: s.closeRange.location..<NSMaxRange(s.closeRange))
        }
        var out = ""
        var i = start
        while i < ns.length {
            let r = ns.rangeOfComposedCharacterSequence(at: i)
            if !hidden.contains(i) { out += ns.substring(with: r) }
            i = NSMaxRange(r)
        }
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
        var first = true
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            defer { first = false }
            if first || raw.hasPrefix("```") || isColumnSeparator(raw) { continue }
            let line = plain(String(raw))
            guard let r = matches(of: query, in: line).first else { continue }
            let ns = line as NSString
            // Little lead-in so the match stays visible in a one-line row.
            let start = max(0, r.location - 12)
            let safeStart = start == 0 ? 0 : ns.rangeOfComposedCharacterSequence(at: start).location
            let tail = ns.substring(from: safeStart)
            return (safeStart > 0 ? "…" : "") + String(tail.prefix(140))
        }
        return nil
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
        return NoteListing.sorted(items.map { summary($0, in: ws, text: text(for: $0)) }, by: sort, pinnedFirst: true)
    }

    /// The most recently modified notes in the workspace (popover; pins don't apply).
    public func recentNotes(in id: UUID, limit: Int = 50) -> [NoteSummary] {
        guard let ws = workspace(id: id) else { return [] }
        let all = allNoteItems(trees[ws.id] ?? []).map { summary($0, in: ws, text: text(for: $0)) }
        return Array(NoteListing.sorted(all).prefix(limit))
    }

    /// Workspace-wide search in titles and bodies (including unsaved text), in `sort` order
    /// (pins don't apply), with match ranges for highlighting.
    public func searchNotes(_ query: String, in id: UUID, sort: NoteSort = .standard) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let ws = workspace(id: id) else { return [] }
        var out: [NoteSummary] = []
        for item in allNoteItems(trees[ws.id] ?? []) {
            let body = text(for: item)
            var s = summary(item, in: ws, text: body)
            let titleHits = NoteListing.matches(of: q, in: s.title)
            let bodySnippet = NoteListing.searchSnippet(body, query: q)
            guard !titleHits.isEmpty || bodySnippet != nil else { continue }
            s.titleMatches = titleHits
            if let bodySnippet { s.snippet = bodySnippet }
            s.snippetMatches = NoteListing.matches(of: q, in: s.snippet)
            out.append(s)
        }
        return NoteListing.sorted(out, by: sort)
    }

    // MARK: Helpers

    private func text(for item: NoteItem) -> String {
        openDocumentText(item.url) ?? cachedFileText(item.url, modified: item.modified)
    }

    /// `text` is the open document's text when there is one, so the title and snippet show unsaved
    /// edits. The title is the first line (`TitleSanitizer.displayTitle`), never the file name.
    private func summary(_ n: NoteItem, in ws: Workspace, text: String) -> NoteSummary {
        let folderPath = n.url.deletingLastPathComponent().path
        let rel = folderPath == ws.url.path ? "" : String(folderPath.dropFirst(ws.url.path.count + 1))
        return NoteSummary(url: n.url, title: TitleSanitizer.displayTitle(forText: text), snippet: NoteListing.snippet(of: text),
                           titleMatches: [], snippetMatches: [], modified: n.modified, created: n.created,
                           folder: rel, pinned: isPinned(n.url))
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
