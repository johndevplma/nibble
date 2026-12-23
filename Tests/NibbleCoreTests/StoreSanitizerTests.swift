import Testing
@testable import NibbleCore

struct StoreSanitizerTests {
    @Test func sanitizes() {
        #expect(TitleSanitizer.baseName(forTitle: "a/b:c") == "a-b-c")
        #expect(TitleSanitizer.baseName(forTitle: "..hidden") == "hidden")
        #expect(TitleSanitizer.baseName(forTitle: "  . spaced  ") == "spaced")
        #expect(TitleSanitizer.baseName(forTitle: "tab\there\u{7}x") == "tab here x")
        #expect(TitleSanitizer.baseName(forTitle: "") == "Untitled")
        #expect(TitleSanitizer.baseName(forTitle: " ... ") == "Untitled")
        #expect(TitleSanitizer.baseName(forTitle: String(repeating: "x", count: 300)).count == 100)
        #expect(TitleSanitizer.baseName(forText: "First\nsecond") == "First")
        #expect(TitleSanitizer.baseName(forText: "\nbody") == "Untitled")
        #expect(TitleSanitizer.baseName(forTitle: "# Heading") == "Heading")
    }
}
