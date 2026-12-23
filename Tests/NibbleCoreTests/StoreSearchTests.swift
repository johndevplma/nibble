import Foundation
import Testing
@testable import NibbleCore

@MainActor
struct StoreSearchTests {
    @Test func searchesTitlesBodiesAndUnsavedText() throws {
        let f = Fixture()
        _ = f.write("Groceries.md", "Groceries\nmilk")
        _ = f.write("Sub/Ideas.md", "Ideas\nBuy a BANANA boat")
        let t = f.write("x.md", "x")
        try f.store.trash(t)
        _ = f.write("Open.md", "Open")
        let d = f.store.document(for: f.root.appendingPathComponent("Open.md"))
        d.setText("Open\nzebra unsaved", from: nil)
        #expect(f.store.search("grocer", in: f.ws.id).map(\.title) == ["Groceries"])
        let b = f.store.search("banana", in: f.ws.id)
        #expect(b.map(\.title) == ["Ideas"] && b[0].snippet.contains("BANANA"))
        #expect(f.store.search("ZEBRA", in: f.ws.id).map(\.title) == ["Open"])
        #expect(f.store.search("x", in: f.ws.id).isEmpty)
    }
}
