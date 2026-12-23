import Foundation
import Testing
@testable import NibbleCore

@Suite struct LanguageDetectTests {
    @Test func appsScriptIsJavaScript() {
        let code = """
        /**
        * CONFIG
        */
        const AUTHORIZED_EMAIL = 'someone@example.com';
        const BACKUP_FOLDER_ID = 'abc123';

        function createBackup() {
          // Security check
          const currentUser = Session.getActiveUser().getEmail();
          if (currentUser !== AUTHORIZED_EMAIL) {
            SpreadsheetApp.getUi().alert('You are not authorized to run this backup.');
            return;
          }
          const spreadsheet = SpreadsheetApp.getActiveSpreadsheet();
          const file = DriveApp.getFileById(spreadsheet.getId());
        }
        """
        #expect(LanguageDetect.score(code) == "javascript")
    }

    @Test(arguments: [
        ("def backup(path, retries=3):\n    for f in path.glob('*.md'):\n        print(f, None, True)", "python"),
        ("import SwiftUI\n\nstruct ContentView: View {\n    @State var n = 0\n    var body: some View { Text(\"hi\") }\n}", "swift"),
        ("{\n  \"name\": \"nibble\",\n  \"version\": 1\n}", "json"),
        ("#!/bin/zsh\nset -e\necho hello\ncd build", "bash"),
        ("$ brew install swiftlint\n$ git status", "bash"),
        ("SELECT id, title FROM notes WHERE id = 1;", "sql"),
        ("package main\n\nimport \"fmt\"\n\nfunc main() {\n\tfmt.Println(\"hi\")\n}", "go"),
        ("fn main() {\n    let mut v = Vec::new();\n    println!(\"{}\", v.len());\n}", "rust"),
        ("<div class=\"x\">\n  <p>Hello</p>\n</div>", "html"),
        ("interface Note { title: string }\nconst n: Note = { title: \"a\" };\nfunction f(x: number) { return x; }", "typescript"),
    ])
    func detectsCommonLanguages(_ code: String, _ expected: String) {
        #expect(LanguageDetect.score(code) == expected)
    }

    @Test func staysPlainWhenUnsure() {
        #expect(LanguageDetect.score("Remember to buy milk and eggs.\nCall the dentist.") == nil)
        #expect(LanguageDetect.score("x = 1") == nil)
        #expect(LanguageDetect.score("") == nil)
    }

    @Test func explicitFenceWinsAndUnlabeledIsDetected() {
        let doc = "T\n```python\nconst a = 1;\nfunction f() { return a === 1; }\n```\n```\nconst a = 1;\nfunction f() { return a === 1; }\n```" as NSString
        let blocks = CodeBlocks.find(in: doc)
        #expect(blocks.count == 2)
        #expect(SyntaxHighlight.language(for: blocks[0], in: doc)?.name == "python")
        #expect(SyntaxHighlight.language(for: blocks[1], in: doc)?.name == "javascript")
    }
}
