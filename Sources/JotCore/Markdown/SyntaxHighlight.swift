import Foundation

/// What a code token is colored as.
public enum CodeTokenKind: Int, Equatable, Sendable, CaseIterable { case keyword = 1, string, comment, number, type }

public struct CodeToken: Equatable, Sendable {
    public var kind: CodeTokenKind
    /// Absolute range in the document.
    public var range: NSRange
    public init(_ kind: CodeTokenKind, _ range: NSRange) { self.kind = kind; self.range = range }
}

/// A lightweight per-language lexer description (no grammar, no external dependencies).
public struct CodeLanguage: Sendable {
    public var name: String
    var keywords: Set<String>
    var caseInsensitive = false
    var lineComments: [String] = []
    var blockComment: (open: String, close: String)? = nil
    /// Quote characters that start a string; strings end at the line end unless in `multilineQuotes`.
    var quotes: Set<unichar> = [0x22]
    var multilineQuotes: Set<unichar> = []
    /// `"""` / `'''` strings spanning lines (Swift, Python, Kotlin).
    var tripleQuotes = false
    /// Capitalized identifiers are colored as types (C family, Swift, Rust, Go, Java, Kotlin, TS).
    var capitalizedTypes = false
    /// Extra identifier characters (`$` in JS, `-`/`@` in CSS).
    var identExtra: Set<unichar> = []
    /// HTML/XML: tag names after `<` / `</` are keywords.
    var tagNames = false
    /// `#` starts a comment only at a word boundary (shell `$#`, `a#b`).
    var hashNeedsBoundary = false
}

public enum SyntaxHighlight {
    // MARK: Languages

    static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    static let cKeywords = "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false NULL"

    static let swift = CodeLanguage(name: "swift", keywords: words("associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as Any false is nil self Self super throws true try async await actor some any mutating nonmutating override final lazy weak unowned convenience required dynamic optional indirect get set willSet didSet macro consume borrowing consuming"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22], tripleQuotes: true, capitalizedTypes: true)
    static let javascript = CodeLanguage(name: "javascript", keywords: words("async await break case catch class const continue debugger default delete do else export extends false finally for from function get if import in instanceof let new null of return set static super switch this throw true try typeof undefined var void while with yield"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22, 0x27, 0x60], multilineQuotes: [0x60], identExtra: [0x24])
    static let typescript: CodeLanguage = {
        var l = javascript
        l.name = "typescript"
        l.keywords.formUnion(words("abstract any as asserts boolean declare enum implements interface is keyof namespace never number object private protected public readonly require satisfies string symbol type unique unknown"))
        l.capitalizedTypes = true
        return l
    }()
    static let python = CodeLanguage(name: "python", keywords: words("False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case self"),
        lineComments: ["#"], quotes: [0x22, 0x27], tripleQuotes: true)
    static let shell = CodeLanguage(name: "shell", keywords: words("if then else elif fi case esac for while until do done in function select time return exit export local readonly unset declare echo set shift source alias"),
        lineComments: ["#"], quotes: [0x22, 0x27], multilineQuotes: [0x22, 0x27], identExtra: [0x24], hashNeedsBoundary: true)
    static let json = CodeLanguage(name: "json", keywords: words("true false null"), quotes: [0x22])
    static let go = CodeLanguage(name: "go", keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var true false nil iota"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22, 0x27, 0x60], multilineQuotes: [0x60], capitalizedTypes: true)
    static let rust = CodeLanguage(name: "rust", keywords: words("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22], multilineQuotes: [0x22], capitalizedTypes: true)
    static let java = CodeLanguage(name: "java", keywords: words("abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for goto if implements import instanceof int interface long native new package private protected public return short static strictfp super switch synchronized this throw throws transient try void volatile while true false null var record yield sealed permits"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22, 0x27], tripleQuotes: true, capitalizedTypes: true)
    static let kotlin = CodeLanguage(name: "kotlin", keywords: words("as break class continue do else false for fun if in interface is null object package return super this throw true try typealias typeof val var when while by catch constructor delegate dynamic field file finally get import init param property receiver set setparam where actual abstract annotation companion const crossinline data enum expect external final infix inline inner internal lateinit noinline open operator out override private protected public reified sealed suspend tailrec vararg"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22, 0x27], tripleQuotes: true, capitalizedTypes: true)
    static let c = CodeLanguage(name: "c", keywords: words(cKeywords + " #include #define #ifdef #ifndef #endif #if #else #pragma"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22, 0x27], capitalizedTypes: true, identExtra: [0x23])
    static let cpp = CodeLanguage(name: "cpp", keywords: words(cKeywords + " #include #define #ifdef #ifndef #endif #if #else #pragma alignas alignof and asm catch class constexpr const_cast decltype delete dynamic_cast explicit export friend mutable namespace new noexcept not nullptr operator or private protected public reinterpret_cast static_assert static_cast template this thread_local throw try typeid typename using virtual wchar_t override final concept requires co_await co_return co_yield"),
        lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22, 0x27], capitalizedTypes: true, identExtra: [0x23])
    static let markup = CodeLanguage(name: "html", keywords: [], blockComment: ("<!--", "-->"), quotes: [0x22, 0x27], tagNames: true)
    static let css = CodeLanguage(name: "css", keywords: words("@media @import @font-face @keyframes @supports @layer @container !important inherit initial unset none auto"),
        blockComment: ("/*", "*/"), quotes: [0x22, 0x27], identExtra: [0x2D, 0x40, 0x21])
    static let sql = CodeLanguage(name: "sql", keywords: words("select from where insert into values update set delete create table drop alter add column index view join inner left right outer full on as and or not null is in exists between like order by group having limit offset union all distinct case when then else end primary key foreign references default unique check begin commit rollback transaction with returning true false"),
        caseInsensitive: true, lineComments: ["--"], blockComment: ("/*", "*/"), quotes: [0x27, 0x22])
    static let ruby = CodeLanguage(name: "ruby", keywords: words("BEGIN END alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield require attr_accessor attr_reader puts"),
        lineComments: ["#"], quotes: [0x22, 0x27], hashNeedsBoundary: false)
    static let yaml = CodeLanguage(name: "yaml", keywords: words("true false null yes no on off True False Null"),
        lineComments: ["#"], quotes: [0x22, 0x27], hashNeedsBoundary: true)

    static let aliases: [String: CodeLanguage] = {
        var m: [String: CodeLanguage] = [:]
        for (names, l) in [(["swift"], swift), (["javascript", "js", "jsx", "mjs", "cjs", "gs", "gas", "appsscript", "apps-script", "google-apps-script"], javascript),
                           (["typescript", "ts", "tsx"], typescript), (["python", "py", "python3"], python),
                           (["bash", "sh", "zsh", "shell", "console"], shell), (["json", "jsonc"], json),
                           (["go", "golang"], go), (["rust", "rs"], rust), (["java"], java), (["kotlin", "kt", "kts"], kotlin),
                           (["c"], c), (["cpp", "c++", "cc", "cxx", "h", "hpp", "hh"], cpp), (["html", "xml", "svg", "htm", "xhtml", "plist"], markup),
                           (["css", "scss"], css), (["sql", "postgres", "mysql", "sqlite"], sql), (["ruby", "rb"], ruby), (["yaml", "yml"], yaml)] {
            for n in names { m[n] = l }
        }
        return m
    }()

    /// The language for a fence's info word (case-insensitive, aliases), nil = plain.
    public static func language(for info: String?) -> CodeLanguage? {
        guard let info, !info.isEmpty else { return nil }
        return aliases[info.lowercased()]
    }

    /// The language a block is highlighted as: its fence's info word, or for an unlabeled fence
    /// a conservative guess from its content (`LanguageDetect`).
    public static func language(for block: CodeBlock, in ns: NSString) -> CodeLanguage? {
        if let info = block.language(in: ns), !info.isEmpty { return language(for: info) }
        guard let content = contentRange(of: block, in: ns) else { return nil }
        return LanguageDetect.detect(ns.substring(with: content)).flatMap { aliases[$0] }
    }

    // MARK: Tokenizing

    /// Content range of a block (between the fences, without the line break before the closing fence).
    public static func contentRange(of block: CodeBlock, in ns: NSString) -> NSRange? {
        let openLine = TextLines.lineRange(in: ns, at: block.open.location)
        let start = NSMaxRange(openLine.enclosingRange)
        guard openLine.enclosingRange.length > openLine.range.length else { return nil }
        var end = min(block.close?.location ?? ns.length, ns.length)
        if block.close != nil, end > start, ns.character(at: end - 1) == 0x0A { end -= 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// Tokens of a block's content (between the fences), in order. State (block comments,
    /// multi-line strings) is carried from the block start. Empty for unknown languages.
    public static func tokens(in ns: NSString, block: CodeBlock) -> [CodeToken] {
        guard let lexer = SyntaxLexer(ns, block: block) else { return [] }
        lexer.advance(to: Int.max, emitFrom: 0)
        return lexer.tokens
    }

    public static func tokens(in ns: NSString, range: NSRange, language lang: CodeLanguage) -> [CodeToken] {
        let lexer = SyntaxLexer(ns, range: range, language: lang)
        lexer.advance(to: Int.max, emitFrom: 0)
        return lexer.tokens
    }
}

/// A resumable lexer over one code block. `advance(to:emitFrom:)` scans up to a position; before
/// `emitFrom` it only tracks comments and strings (the state that carries across lines) and skips
/// everything else quickly, so styling one line late in a big block stays cheap. Tokens are
/// emitted from `emitFrom` on (plus any comment/string overlapping it).
public final class SyntaxLexer {
    public let language: CodeLanguage
    let base: Int
    let b: [unichar]
    var i = 0
    /// Absolute position from which tokens are complete (the first `emitFrom` asked for).
    public private(set) var emittingFrom: Int?
    public private(set) var tokens: [CodeToken] = []

    public convenience init?(_ ns: NSString, block: CodeBlock) {
        guard let lang = SyntaxHighlight.language(for: block, in: ns) else { return nil }
        self.init(ns, range: SyntaxHighlight.contentRange(of: block, in: ns) ?? NSRange(location: block.open.location, length: 0), language: lang)
    }

    public init(_ ns: NSString, range: NSRange, language: CodeLanguage) {
        self.language = language
        base = range.location
        var buf = [unichar](repeating: 0, count: range.length)
        ns.getCharacters(&buf, range: range)
        b = buf
        let lang = language
        lineComments = lang.lineComments.map { Array($0.utf16) }
        blockOpen = lang.blockComment.map { Array($0.open.utf16) }
        blockClose = lang.blockComment.map { Array($0.close.utf16) }
        maxKeyword = lang.keywords.map(\.utf16.count).max() ?? 0
        var starts = Set<unichar>(lang.quotes)
        for c in lineComments { if let f = c.first { starts.insert(f) } }
        if let o = blockOpen?.first { starts.insert(o) }
        if lang.tagNames { starts.insert(0x3C) }
        stateStarts = starts
    }

    /// Absolute end of the scanned part.
    public var scannedTo: Int { base + i }

    let lineComments: [[unichar]]
    let blockOpen: [unichar]?
    let blockClose: [unichar]?
    let maxKeyword: Int
    /// Characters that can start a comment or string (the state-tracking scan stops only on these).
    let stateStarts: Set<unichar>

    func has(_ s: [unichar], at k: Int) -> Bool {
        guard k + s.count <= b.count else { return false }
        for x in 0..<s.count where b[k + x] != s[x] { return false }
        return true
    }
    func find(_ s: [unichar], from k: Int) -> Int? {
        guard let f = s.first else { return nil }
        var j = k
        while j + s.count <= b.count {
            if b[j] == f, has(s, at: j) { return j }
            j += 1
        }
        return nil
    }
    static func isDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }
    static func isLetter(_ c: unichar) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c > 0x7F }
    func isIdent(_ c: unichar) -> Bool { Self.isLetter(c) || Self.isDigit(c) || language.identExtra.contains(c) }

    /// Scans until `target` (absolute; Int.max = the end), emitting tokens that end after `emitFrom`.
    public func advance(to target: Int, emitFrom: Int) {
        if emittingFrom == nil { emittingFrom = max(emitFrom, base) }
        let lang = language
        let n = b.count
        let stop = target == Int.max ? n : min(n, max(0, target - base))
        let from = max(0, emitFrom - base)
        func emit(_ k: CodeTokenKind, _ a: Int, _ z: Int) {
            if z > a, z > from { tokens.append(CodeToken(k, NSRange(location: base + a, length: z - a))) }
        }
        while i < stop {
            let c = b[i]
            let fast = i < from
            if fast, !stateStarts.contains(c) {
                // Skip a whole identifier at once so a quote inside one (rare) isn't misread.
                if isIdent(c) { var z = i + 1; while z < n, isIdent(b[z]) { z += 1 }; i = z } else { i += 1 }
                continue
            }
            if let open = blockOpen, let close = blockClose, has(open, at: i) {
                let z = find(close, from: i + open.count).map { $0 + close.count } ?? n
                emit(.comment, i, z); i = z; continue
            }
            if let lc = lineComments.first(where: { has($0, at: i) }),
               !(lang.hashNeedsBoundary && lc == [0x23] && i > 0 && !(b[i - 1] == 0x20 || b[i - 1] == 0x09 || b[i - 1] == 0x0A)) {
                var z = i
                while z < n, b[z] != 0x0A { z += 1 }
                emit(.comment, i, z); i = z; continue
            }
            if lang.tripleQuotes, c == 0x22 || c == 0x27, has([c, c, c], at: i) {
                let z = find([c, c, c], from: i + 3).map { $0 + 3 } ?? n
                emit(.string, i, z); i = z; continue
            }
            if lang.quotes.contains(c) {
                let multi = lang.multilineQuotes.contains(c)
                var z = i + 1
                while z < n {
                    if b[z] == 0x5C /* \ */, c != 0x60 || lang.name != "go" { z += 2; continue }
                    if b[z] == c { z += 1; break }
                    if b[z] == 0x0A, !multi { break }
                    z += 1
                }
                z = min(z, n)
                emit(.string, i, z); i = z; continue
            }
            if lang.tagNames, c == 0x3C /* < */ {
                var j = i + 1
                if j < n, b[j] == 0x2F || b[j] == 0x3F || b[j] == 0x21 { j += 1 }
                let s = j
                while j < n, isIdent(b[j]) || b[j] == 0x3A || b[j] == 0x2D { j += 1 }
                if j > s { emit(.keyword, s, j); i = j; continue }
                i += 1; continue
            }
            if fast { i += 1; continue }
            if Self.isDigit(c), i == 0 || !isIdent(b[i - 1]) {
                var z = i + 1
                while z < n, isIdent(b[z]) || (b[z] == 0x2E && z + 1 < n && Self.isDigit(b[z + 1])) { z += 1 }
                emit(.number, i, z); i = z; continue
            }
            if Self.isLetter(c) || lang.identExtra.contains(c) {
                var z = i + 1
                while z < n, isIdent(b[z]) || (lang.name == "ruby" && b[z] == 0x3F) { z += 1 }
                // Only build a String when the word could be a keyword.
                if z - i <= maxKeyword {
                    let w = String(utf16CodeUnits: Array(b[i..<z]), count: z - i)
                    if lang.keywords.contains(lang.caseInsensitive ? w.lowercased() : w) { emit(.keyword, i, z); i = z; continue }
                }
                if lang.capitalizedTypes, c >= 0x41, c <= 0x5A { emit(.type, i, z) }
                i = z; continue
            }
            i += 1
        }
    }
}
