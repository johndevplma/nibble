import NibbleCore
import SwiftUI

/// Under the editor while something is wrong with the note's file: it can't be edited, or the
/// last save failed (typing goes on; saving is retried).
struct NoteProblemBar: View {
    let document: NoteDocument

    var body: some View {
        if let text = document.readOnlyReason ?? document.saveError.map({ "Not saved. \($0) Nibble keeps trying; don’t quit yet." }) {
            Label(text, systemImage: document.isEditable ? "exclamationmark.triangle.fill" : "lock.fill")
                .font(.callout)
                .foregroundStyle(Color.ink)
                // Not fixedSize: at the window's minimum-size pass it would wrap to one letter per
                // line and stretch the window.
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.paper)
                .overlay(alignment: .top) { Divider() }
                .layoutPriority(1)
                .accessibilityElement(children: .combine)
        }
    }
}
