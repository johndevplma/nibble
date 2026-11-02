import AppKit
import JotCore
import SwiftUI

/// Settings: General (editor font, size, line width, theme) and Workspaces (color per workspace).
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
            }
            Section {
                Toggle("Open at Login", isOn: Binding(get: { model.loginItem.isEnabled },
                                                      set: { model.loginItem.setEnabled($0) }))
                if model.loginItem.needsApproval {
                    LabeledContent("Allow Jot in Login Items to finish turning this on.") {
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
                Text("Jot starts in the menu bar, ready for a quick note.")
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
                    Text("A workspace’s color marks it in the switcher and tints the caret, selection and checkboxes in its notes.")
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
            AccentSwatches(selection: workspace.resolvedAccent) { accent in
                model.store.setAccent(accent, forWorkspace: workspace.id)
            }
            .accessibilityLabel("Color for \(workspace.name)")
        }
        .padding(.vertical, 2)
    }
}

/// The palette colors as selectable circles; the current one is ringed.
private struct AccentSwatches: View {
    let selection: WorkspaceAccent
    let select: (WorkspaceAccent) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(WorkspaceAccent.allCases, id: \.self) { accent in
                Swatch(accent: accent, selected: accent == selection) { select(accent) }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct Swatch: View {
    let accent: WorkspaceAccent
    let selected: Bool
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(accent.color)
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay {
                    Circle().strokeBorder(selected ? accent.color : .clear, lineWidth: 2)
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
        .help(accent.displayName)
        .accessibilityLabel(accent.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
