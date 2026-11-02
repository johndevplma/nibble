import AppKit
import SwiftUI

/// Settings has exactly one thing: the font used by every note (editor and popover).
struct SettingsView: View {
    @Bindable var fonts: FontSettings

    private var families: [String] {
        [FontSettings.systemFamily] + NSFontManager.shared.availableFontFamilies.sorted()
    }

    var body: some View {
        Form {
            Picker("Font", selection: $fonts.family) {
                ForEach(families, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Stepper(value: $fonts.size, in: 9...36, step: 1) {
                    Text("Size: \(Int(fonts.size)) pt")
                }
            }
            Text("The quick brown fox jumps over the lazy dog.")
                .font(Font(fonts.font))
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
