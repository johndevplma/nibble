import Foundation
import Testing
@testable import NibbleCore

/// "kind:text" for each token of the first block in `doc`.
private func toks(_ doc: String) -> [String] {
    let ns = doc as NSString
    guard let b = CodeBlocks.find(in: ns).first else { return [] }
    return SyntaxHighlight.tokens(in: ns, block: b).map { "\($0.kind):\(ns.substring(with: $0.range))" }
}
private func block(_ lang: String, _ body: String) -> String { "T\n```\(lang)\n\(body)\n```" }

@Suite struct SyntaxTokens {
    @Test func swift() {
        #expect(toks(block("swift", "let x: Int = 42 // answer\nfunc f() -> String { \"hi\" }")) ==
                ["keyword:let", "type:Int", "number:42", "comment:// answer", "keyword:func", "type:String", "string:\"hi\""])
    }
    @Test func swiftTripleQuoteAndBlockCommentCarry() {
        let t = toks(block("Swift", "let s = \"\"\"\nline \"one\"\n\"\"\"\n/* a\nb */ var y"))
        #expect(t == ["keyword:let", "string:\"\"\"\nline \"one\"\n\"\"\"", "comment:/* a\nb */", "keyword:var"])
    }
    @Test func javascriptTemplateAndAlias() {
        #expect(toks(block("js", "const a = `x\n${y}` // c")) == ["keyword:const", "string:`x\n${y}`", "comment:// c"])
        #expect(toks(block("javascript", "let $el = 'q'")) == ["keyword:let", "string:'q'"])
    }
    @Test func typescriptTypes() {
        #expect(toks(block("ts", "interface Foo { a: number }")) == ["keyword:interface", "type:Foo", "keyword:number"])
    }
    @Test func pythonTripleAndHash() {
        #expect(toks(block("py", "def f():\n    '''doc\n    more'''\n    return 0x1F  # hex")) ==
                ["keyword:def", "string:'''doc\n    more'''", "keyword:return", "number:0x1F", "comment:# hex"])
    }
    @Test func shell() {
        #expect(toks(block("bash", "if [ $# -gt 0 ]; then echo \"ok\"; fi # done")) ==
                ["keyword:if", "number:0", "keyword:then", "keyword:echo", "string:\"ok\"", "keyword:fi", "comment:# done"])
    }
    @Test func json() {
        #expect(toks(block("json", "{\"a\": [1, 2.5, true, null]}")) == ["string:\"a\"", "number:1", "number:2.5", "keyword:true", "keyword:null"])
    }
    @Test func goRustJavaKotlinC() {
        #expect(toks(block("go", "func main() { s := `raw\\n` }")) == ["keyword:func", "string:`raw\\n`"])
        #expect(toks(block("rs", "fn main() -> Result<(), Error> {}")) == ["keyword:fn", "type:Result", "type:Error"])
        #expect(toks(block("java", "public class A { int n = 1; }")) == ["keyword:public", "keyword:class", "type:A", "keyword:int", "number:1"])
        #expect(toks(block("kt", "val s = \"x\"")) == ["keyword:val", "string:\"x\""])
        #expect(toks(block("c", "#include <stdio.h>\nint main(void) { return 0; }")) ==
                ["keyword:#include", "keyword:int", "keyword:void", "keyword:return", "number:0"])
        #expect(toks(block("c++", "std::vector<int> v; // x")).contains("comment:// x"))
    }
    @Test func htmlCssSqlRubyYaml() {
        #expect(toks(block("html", "<!-- c --><a href=\"x\">t</a>")) == ["comment:<!-- c -->", "keyword:a", "string:\"x\"", "keyword:a"])
        #expect(toks(block("css", "@media screen { a { color: red !important; width: 10px } } /* c */")) ==
                ["keyword:@media", "keyword:!important", "number:10px", "comment:/* c */"])
        #expect(toks(block("sql", "SELECT * FROM t WHERE id = 3 -- c")) == ["keyword:SELECT", "keyword:FROM", "keyword:WHERE", "number:3", "comment:-- c"])
        #expect(toks(block("rb", "def x; puts 'y'; end")) == ["keyword:def", "keyword:puts", "string:'y'", "keyword:end"])
        #expect(toks(block("yml", "key: true # c\nn: 3")) == ["keyword:true", "comment:# c", "number:3"])
    }
    @Test func unknownOrNoLanguageIsPlain() {
        #expect(toks(block("brainfuck", "let x = 1")).isEmpty)
        #expect(toks(block("", "let x = 1")).isEmpty)
    }
    @Test func unclosedStringStopsAtLineEnd() {
        #expect(toks(block("swift", "let s = \"open\nlet t = 1")) == ["keyword:let", "string:\"open", "keyword:let", "number:1"])
    }
    @Test func unclosedBlockCommentRunsToBlockEnd() {
        let t = toks(block("swift", "/* open\nlet x"))
        #expect(t == ["comment:/* open\nlet x"])
    }
}

@Suite struct AppsScriptAliasTests {
    @Test func appsScriptNamesHighlightAsJavaScript() {
        for info in ["gs", "GAS", "appsscript", "apps-script", "google-apps-script"] {
            #expect(SyntaxHighlight.language(for: info)?.name == "javascript")
        }
    }
}
