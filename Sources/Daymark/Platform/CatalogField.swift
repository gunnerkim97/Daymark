import SwiftUI

/// A local catalog filter. It stays above the scroll area when results change.
struct CatalogField: View {
    let prompt: String
    @Binding var query: String
    let focused: FocusState<Bool>.Binding
    var arrow: ((KeyEquivalent) -> KeyPress.Result)?
    var submit: (() -> Void)?

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.callout).foregroundStyle(.mutedInk)
                .accessibilityHidden(true)
            TextField(prompt, text: $query).textFieldStyle(.plain).focused(focused)
                .onSubmit { submit?() }
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                    arrow?(key.key) ?? .ignored
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.mutedInk)
                        .frame(width: 19, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
            }
        }.padding(.horizontal, 10).frame(height: 30)
            .background(.paper, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused.wrappedValue ? Color.brand : .line))
            .background {
                Button(prompt) { focused.wrappedValue = true }.keyboardShortcut("f").hidden()
            }
            .help("\(prompt) (⌘F)")
    }
}
