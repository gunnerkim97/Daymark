import SwiftUI

/// Each choice only changes a draft in this sheet. Undo waits for an exact
/// match, so a later edit or an IME composition cannot be overwritten.
struct PocketQuickLayout: View {
    @Binding var text: String
    @State private var applied: [KeyboardLayoutRecovery.Suggestion] = []
    @State private var expanded = false

    var body: some View {
        controls.onChange(of: text) {
            if let recent = applied.last, recent.restoring(text) == nil { applied.removeAll() }
            expanded = false
        }
    }

    @ViewBuilder private var controls: some View {
        let choices = KeyboardLayoutRecovery.suggestions(for: text)
        if let recent = applied.last, recent.restoring(text) != nil {
            Button("Undo keyboard change", systemImage: "arrow.uturn.backward") {
                if applied.last == recent, let previous = recent.restoring(text) {
                    applied.removeLast()
                    text = previous
                }
            }
            .accessibilityIdentifier("quickAdd.restore")
        }
        if !choices.isEmpty {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(choices) { change in
                    Button {
                        guard let result = change.applying(to: text) else { return }
                        applied.append(change)
                        if applied.count > 8 { applied.removeFirst() }
                        expanded = false
                        text = result
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label("Use \(change.replacement)", systemImage: "arrow.turn.down.right")
                                .font(.subheadline.weight(.medium)).foregroundStyle(.tint)
                            Text(verbatim: change.result)
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Replace \(change.source) with \(change.replacement)")
                    .accessibilityHint(change.result)
                    .accessibilityIdentifier("quickAdd.repair.\(change.id)")
                }
            } label: {
                Label("Wrong keyboard?", systemImage: "keyboard")
            }
            .accessibilityIdentifier("quickAdd.layout")
        }
    }
}
