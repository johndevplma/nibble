import AppKit
import SwiftUI

/// Interim Settings (font only); replaced by the redesigned pane.
struct SettingsView: View {
    let model: AppModel

    private var families: [String] {
        [AppSettings.systemFamily] + NSFontManager.shared.availableFontFamilies.sorted()
    }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Picker("Font", selection: $settings.family) {
                ForEach(families, id: \.self) { Text($0).tag($0) }
            }
            Stepper(value: $settings.size, in: 9...36, step: 1) {
                Text("Size: \(Int(settings.size)) pt")
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
