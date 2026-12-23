import AppKit
import NibbleCore
import SwiftUI

/// Settings: General (editor font, size, line width, theme, backgrounds), Workspaces
/// (color per workspace) and Shortcuts.
/// Everything applies live to the main window and the popover.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings(model: model)
            }
            Tab("Workspaces", systemImage: "folder") {
                WorkspaceSettings(model: model)
            }
            Tab("Shortcuts", systemImage: "keyboard") {
                ShortcutSettings(model: model)
            }
        }
        .scenePadding(.minimum)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    let model: AppModel

    private static let families = NSFontManager.shared.availableFontFamilies.sorted {
        $0.localizedStandardCompare($1) == .orderedAscending
    }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("Editor") {
                Picker("Font", selection: $settings.family) {
                    ForEach(AppSettings.systemFamilies, id: \.self) { Text($0).tag($0) }
                    Divider()
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                LabeledContent("Size") {
                    Stepper(value: $settings.size, in: 9...36, step: 1) {
                        Text("\(Int(settings.size)) pt").monospacedDigit()
                    }
                }
                Picker("Title size", selection: $settings.titleSize) {
                    ForEach(TitleSize.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityHint("The size of each note’s first line.")
                LabeledContent {
                    HStack(spacing: 10) {
                        Slider(value: $settings.editorWidth, in: EditorWidth.range, step: 20) {
                            EmptyView()
                        } minimumValueLabel: {
                            Text("Narrow")
                        } maximumValueLabel: {
                            Text("Wide")
                        }
                        .labelsHidden()
                        .frame(minWidth: 180)
                        Text("\(Int(settings.editorWidth)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                } label: {
                    Text("Line width")
                    Text("In the main window")
                }
                Picker("Tab size", selection: $settings.tabSize) {
                    Text("2 spaces").tag(2)
                    Text("4 spaces").tag(4)
                }
                .pickerStyle(.segmented)
                FontPreview(model: model)
            }
            Section("Appearance") {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(ThemePreference.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityHint("Auto follows your Mac’s appearance.")
                LabeledContent("Light background") {
                    PaperChoices(dark: false, palette: Brand.palette, ring: model.accentColor)
                }
                LabeledContent("Dark background") {
                    PaperChoices(dark: true, palette: Brand.palette, ring: model.accentColor)
                }
            }
            Section {
                Toggle("Open at Login", isOn: Binding(get: { model.loginItem.isEnabled },
                                                      set: { model.loginItem.setEnabled($0) }))
                if model.loginItem.needsApproval {
                    LabeledContent("Allow Nibble in Login Items to finish turning this on.") {
                        Button("Open Login Items…") { model.loginItem.openSystemSettings() }
                    }
                    .font(.callout)
                }
                if let error = model.loginItem.error {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
            } header: {
                Text("Startup")
            } footer: {
                Text("Nibble starts in the menu bar, ready for a quick note.")
            }
        }
        .onAppear { model.loginItem.refresh() }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A line of sample text on paper, in the chosen font and size.
private struct FontPreview: View {
    let model: AppModel

    var body: some View {
        Text("Write it down before it slips away.")
            .font(Font(model.settings.font))
            .foregroundStyle(Color(nsColor: Brand.ink))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(nsColor: Brand.paper), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator))
            .accessibilityLabel("Preview of the editor font")
    }
}

// MARK: - Workspaces

private struct WorkspaceSettings: View {
    let model: AppModel
    private var store: NoteStore { model.store }

    var body: some View {
        Form {
            if store.workspaces.isEmpty {
                Section {
                    Text("No workspaces yet. Add a folder from the main window.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(store.workspaces) { ws in
                        WorkspaceRow(model: model, workspace: ws)
                    }
                } footer: {
                    Text("A workspace’s color marks it in the switcher and tints the caret, selection and checkboxes in its notes. Use the color well for any color.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct WorkspaceRow: View {
    let model: AppModel
    let workspace: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(workspace.name)
                Text((workspace.url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(workspace.url.path)
            }
            HStack(spacing: 10) {
                AccentSwatches(selection: workspace.customColor == nil ? workspace.resolvedAccent : nil) { accent in
                    model.store.setAccent(accent, forWorkspace: workspace.id)
                }
                CustomColorWell(
                    color: Binding(get: { workspace.accentColor },
                                   set: { c in
                                       if let hex = NSColor(c).hexColor { model.store.setCustomColor(hex, forWorkspace: workspace.id) }
                                   }),
                    selected: workspace.customColor != nil, ring: workspace.accentColor)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Color for \(workspace.name)")
        }
        .padding(.vertical, 2)
    }
}

/// The palette colors as selectable circles; the current one is ringed (none when custom).
private struct AccentSwatches: View {
    let selection: WorkspaceAccent?
    let select: (WorkspaceAccent) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(WorkspaceAccent.allCases, id: \.self) { accent in
                Swatch(color: accent.color, name: accent.displayName, selected: accent == selection, ring: accent.color) { select(accent) }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Default + preset backgrounds for one appearance, then a custom color picker.
private struct PaperChoices: View {
    let dark: Bool
    @Bindable var palette: PaperPalette
    let ring: Color

    private var current: HexColor? { dark ? palette.dark : palette.light }
    private func set(_ c: HexColor?) { if dark { palette.dark = c } else { palette.light = c } }
    private var presets: [HexColor] { (dark ? PaperPreference.darkPresets : PaperPreference.lightPresets).compactMap(HexColor.init) }
    private var defaultColor: NSColor { Brand.defaultPaper(dark: dark) }

    var body: some View {
        HStack(spacing: 8) {
            Swatch(color: Color(nsColor: defaultColor), name: "Default", selected: current == nil, ring: ring, bordered: true) { set(nil) }
            ForEach(presets, id: \.self) { p in
                Swatch(color: Color(nsColor: NSColor(p)), name: p.hex, selected: current == p, ring: ring, bordered: true) { set(p) }
            }
            CustomColorWell(
                color: Binding(get: { Color(nsColor: current.map(NSColor.init) ?? defaultColor) },
                               set: { c in if let hex = NSColor(c).hexColor { set(hex) } }),
                selected: current.map { !presets.contains($0) } ?? false, ring: ring)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(dark ? "Dark mode background" : "Light mode background")
    }
}

/// A color well (opens the system color panel: wheel, sliders, eyedropper); ringed when its color is in use.
private struct CustomColorWell: View {
    @Binding var color: Color
    let selected: Bool
    let ring: Color

    var body: some View {
        ColorPicker("Custom", selection: $color, supportsOpacity: false)
            .labelsHidden()
            .padding(2)
            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(selected ? ring : .clear, lineWidth: 2) }
            .help("Custom color")
            .accessibilityLabel("Custom color")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Swatch: View {
    let color: Color
    let name: String
    let selected: Bool
    let ring: Color
    var bordered = false
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay { if bordered { Circle().strokeBorder(.separator) } }
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay {
                    Circle().strokeBorder(selected ? ring : .clear, lineWidth: 2)
                }
                .overlay {
                    if focused { Circle().strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.space) { action(); return .handled }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
