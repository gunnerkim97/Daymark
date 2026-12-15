import SwiftUI
import DaymarkCore

/// Only the current field is examined. Never substitute a search term
/// until the person picks an exact word from the menu.
struct LayoutRepairMenu: View {
    @Binding var text: String
    var focus: () -> Void
    @State private var prior: KeyboardLayoutRecovery.Suggestion?

    var body: some View {
        let choices = KeyboardLayoutRecovery.suggestions(for: text)
        let restored = prior?.restoring(text)
        if !choices.isEmpty || restored != nil {
            Menu {
                if let restored {
                    Button("Undo keyboard change") {
                        guard prior?.restoring(text) != nil else { return }
                        text = restored
                        prior = nil
                        focus()
                    }
                    Divider()
                }
                ForEach(choices) { choice in
                    Button {
                        guard let replacement = choice.applying(to: text) else { return }
                        prior = choice
                        text = replacement
                        focus()
                    } label: {
                        Text(verbatim: "\(choice.source.prefix(26)) → \(choice.replacement.prefix(26))")
                    }
                }
            } label: {
                Image(systemName: "keyboard")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Correct keyboard layout")
            .help("Typed with the wrong keyboard? Review Korean and English alternatives.")
            .onChange(of: text) {
                if prior?.restoring(text) == nil { prior = nil }
            }
        }
    }
}
