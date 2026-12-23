import Foundation

/// Guesses the language of a code block whose fence names none. Conservative: a language
/// wins only with a clear score (at least 3 and 1.5× the runner-up); otherwise the block stays
/// plain. Looks at the first lines only.
public enum LanguageDetect {
    static let maxLines = 40
    static let maxChars = 2000

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: String] = [:]   // sample → language name ("" = none)

    /// Language name (an `aliases` key) or nil.
    public static func detect(_ content: String) -> String? {
        let sample = String(content.prefix(maxChars))
        lock.lock(); let hit = cache[sample]; lock.unlock()
        if let hit { return hit.isEmpty ? nil : hit }
        let found = score(sample)
        lock.lock()
        if cache.count > 64 { cache.removeAll() }
        cache[sample] = found ?? ""
        lock.unlock()
        return found
    }

    static func score(_ sample: String) -> String? {
        let lines = sample.split(separator: "\n", omittingEmptySubsequences: true).prefix(maxLines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.isEmpty else { return nil }
        let text = lines.joined(separator: "\n")
        var s: [String: Int] = [:]
        func add(_ lang: String, _ n: Int) { s[lang, default: 0] += n }
        func has(_ needle: String) -> Bool { text.contains(needle) }
        func count(_ pred: (String) -> Bool) -> Int { lines.reduce(0) { $0 + (pred($1) ? 1 : 0) } }

        // Whole-shape checks.
        if let f = lines.first, let l = lines.last,
           (f.hasPrefix("{") && l.hasSuffix("}")) || (f.hasPrefix("[") && l.hasSuffix("]")),
           has("\":"), !has(";"), !has("function") { add("json", 6) }
        if let f = lines.first, f.hasPrefix("<"), has("</") || has("/>") { add("html", 5) }
        if let f = lines.first, f.hasPrefix("#!"), f.contains("sh") { add("bash", 6) }
        if let f = lines.first, f.hasPrefix("#!"), f.contains("python") { add("python", 6) }

        // JavaScript (incl. Google Apps Script) / TypeScript.
        add("javascript", count { $0.hasPrefix("function ") || $0.contains(" function(") || $0.contains("= function") } * 2)
        add("javascript", count { $0.hasPrefix("const ") || $0.hasPrefix("var ") } )
        if has("=>") { add("javascript", 1) }
        if has("===") || has("!==") { add("javascript", 2) }
        if has("console.log") || has("require(") || has("document.") || has("module.exports") { add("javascript", 2) }
        if has("SpreadsheetApp") || has("DriveApp") || has("Session.get") || has("UrlFetchApp") { add("javascript", 4) }
        let tsTypes = count { $0.contains(": string") || $0.contains(": number") || $0.contains(": boolean") || $0.hasPrefix("interface ") || $0.hasPrefix("type ") && $0.contains("=") }
        if tsTypes > 0 { add("typescript", tsTypes * 2 + (s["javascript"] ?? 0)) }

        // Swift.
        add("swift", count { $0.hasPrefix("func ") || $0.contains(" func ") } * 2)
        add("swift", count { $0.hasPrefix("guard ") || $0.hasPrefix("@State") || $0.hasPrefix("@MainActor") || $0.hasPrefix("@Observable") } * 2)
        if has("import SwiftUI") || has("import Foundation") || has("import UIKit") || has("import AppKit") { add("swift", 5) }
        if has("let ") && has("var ") && !has(";") { add("swift", 1) }

        // Python.
        add("python", count { $0.hasPrefix("def ") && $0.hasSuffix(":") } * 3)
        add("python", count { $0.hasPrefix("elif ") || $0.hasPrefix("from ") && $0.contains(" import ") || $0.hasPrefix("import ") && !$0.hasSuffix(";") && !$0.contains("{") } )
        if has("self.") || has("print(") && !has(";") { add("python", 1) }
        if has("__init__") || has("None") && has("True") { add("python", 2) }

        // Shell.
        add("bash", count { $0.hasPrefix("$ ") || $0.hasPrefix("echo ") || $0.hasPrefix("export ") || $0.hasPrefix("sudo ")
            || $0.hasPrefix("cd ") || $0.hasPrefix("brew ") || $0.hasPrefix("git ") || $0.hasPrefix("npm ") || $0.hasPrefix("curl ") } * 2)
        if has("fi\n") || text.hasSuffix("fi") || has("; then") || has("done\n") { add("bash", 2) }

        // Go, Rust, Java, Kotlin, C/C++.
        if has("package ") && (has("func ") || has("import (")) { add("go", 5) }
        if has(":=") { add("go", 2) }
        if has("fmt.") { add("go", 2) }
        add("rust", count { $0.hasPrefix("fn ") || $0.hasPrefix("pub fn ") || $0.hasPrefix("impl ") || $0.hasPrefix("use ") && $0.contains("::") } * 2)
        if has("let mut ") || has("println!") || has("Vec<") { add("rust", 3) }
        if has("public class ") || has("public static void") || has("System.out.") { add("java", 5) }
        add("kotlin", count { $0.hasPrefix("fun ") || $0.hasPrefix("val ") } * 2)
        if has("#include") { add("cpp", 4) }
        if has("std::") || has("cout <<") { add("cpp", 3) }
        if has("int main(") || has("printf(") { add("c", 3) }

        // SQL, Ruby, CSS, YAML.
        let upper = text.uppercased()
        if upper.contains("SELECT ") && upper.contains(" FROM ") { add("sql", 5) }
        if upper.contains("INSERT INTO") || upper.contains("CREATE TABLE") || upper.contains("UPDATE ") && upper.contains(" SET ") { add("sql", 5) }
        if count({ $0 == "end" }) > 0 && count({ $0.hasPrefix("def ") && !$0.hasSuffix(":") }) > 0 { add("ruby", 5) }
        if has("puts ") || has("require '") { add("ruby", 2) }
        let cssRules = count { ($0.hasSuffix("{") && !$0.contains("(") && !$0.contains("=")) }
        let cssProps = count { $0.hasSuffix(";") && $0.contains(": ") && !$0.contains("(") && !$0.contains("=") }
        if cssRules > 0 && cssProps >= 2 && !has("function") { add("css", cssRules + cssProps) }
        let yamlPairs = count { l in
            guard let i = l.firstIndex(of: ":"), i != l.startIndex else { return false }
            let key = l[..<i]
            return !l.hasSuffix(";") && !l.contains("{") && !l.contains("(") && key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == " " }
        }
        if yamlPairs >= 3 && yamlPairs * 2 >= lines.count && !has(";") { add("yaml", yamlPairs) }

        let ranked = s.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= 3 else { return nil }
        if ranked.count > 1, Double(best.value) < Double(ranked[1].value) * 1.5 { return nil }
        return best.key
    }
}
