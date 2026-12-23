import Foundation

/// Throwaway preferences in the temp folder. (A plain suite name leaves a file in
/// ~/Library/Preferences for every test, even after its domain is removed.)
func testDefaults(_ name: String = "NibbleTests") -> UserDefaults {
    UserDefaults(suiteName: testDefaultsPath(name))!
}

func testDefaultsPath(_ name: String = "NibbleTests") -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)").path
}
