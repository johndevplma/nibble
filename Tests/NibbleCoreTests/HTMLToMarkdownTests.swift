import Foundation
import Testing
@testable import NibbleCore

private func md(_ html: String) -> String { HTMLToMarkdown.convert(html)?.markdown ?? "<nil>" }

@Suite struct HTMLToMarkdownTests {
    @Test func googleDocs() {
        let html = """
        <meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-1"><h1 dir="ltr"><span style="font-size:20pt;font-weight:400;">Plan</span></h1><p dir="ltr"><span style="font-weight:400;">Ship the </span><span style="font-weight:700;">editor</span><span style="font-weight:400;"> and </span><span style="font-style:italic;font-weight:400;">polish</span><span style="font-weight:400;">, not </span><span style="text-decoration:line-through;font-weight:400;">rewrite</span><span style="font-weight:400;">.</span></p><ul><li dir="ltr"><p dir="ltr"><span style="font-weight:400;">First</span></p></li><li dir="ltr"><p dir="ltr"><span style="font-weight:400;">See </span><a href="https://docs.example.com/x"><span style="color:#1155cc;text-decoration:underline;">the docs</span></a></p></li></ul><p dir="ltr"><span style="font-family:'Courier New',monospace;font-weight:400;">run()</span><span style="font-weight:400;"> now</span></p></b>
        """
        #expect(md(html) == """
        # Plan

        Ship the **editor** and *polish*, not ~~rewrite~~.

        - First
        - See [the docs](https://docs.example.com/x)

        `run()` now
        """)
    }

    @Test func appleNotes() {
        let html = """
        <html><body><div><b>Groceries</b></div><div><br></div><div>Buy <i>fresh</i> bread</div><ul><li>milk</li><li>eggs<ul><li>brown</li></ul></li></ul><ol><li>one</li><li>two</li></ol><div><br></div><div>end</div></body></html>
        """
        #expect(md(html) == """
        **Groceries**

        Buy *fresh* bread

        - milk
        - eggs
          - brown

        1. one
        2. two

        end
        """)
    }

    @Test func webPageSnippet() {
        let html = """
        <article><h2>Install</h2><p>Use <code>brew install nibble</code> or read the <a href="https://nibble.example/guide">guide</a>.</p>
        <ul>
          <li>macOS
            <ul><li><strong>26</strong> or later</li><li><input type="checkbox" checked> signed</li></ul>
          </li>
          <li><input type="checkbox"> todo item</li>
        </ul>
        <pre><code>let x = 1
        print(x)</code></pre>
        <blockquote><p>Quoted <em>words</em></p></blockquote>
        <p><img src="a.png">After image<br>next line</p><hr><p>Bye</p></article>
        """
        #expect(md(html) == """
        ## Install

        Use `brew install nibble` or read the [guide](https://nibble.example/guide).

        - macOS
          - **26** or later
          - [x] signed
        - [ ] todo item

        ```
        let x = 1
        print(x)
        ```

        > Quoted *words*

        After image
        next line

        ---

        Bye
        """)
    }

    @Test func allMonospaceIsFlagged() {
        let r = HTMLToMarkdown.convert("<div style=\"font-family: Menlo, monospace\"><div>let a = 1</div><div>let b = 2</div></div>")!
        #expect(r.allMonospace)
        #expect(!HTMLToMarkdown.convert("<p>Use <code>x</code></p>")!.allMonospace)
    }

    @Test func dropsColorsFontsSizesAndCollapsesBlanks() {
        #expect(md("<p><font color=red size=7>Big</font> <span style=\"color:blue;font-size:30px\">blue</span></p><p></p><p></p><p>x</p>") == "Big blue\n\nx")
    }

    @Test func bareFragments() {
        #expect(md("<i>x</i>") == "*x*")
        #expect(md("<b>bold</b> tail") == "**bold** tail")
    }

    @Test func boldWrapperNormalAndNestedBold() {
        #expect(md("<b>a <i>b</i> c</b>") == "**a *b* c**")
        #expect(md("<span style=\"font-weight:bold\">x<b>y</b></span>") == "**xy**")
        #expect(md("<p>x<strong> y </strong>z</p>") == "x **y** z")
    }
}
