import SwiftUI

/// Shares only the comparison views with the main app. This sheet has its
/// own state and cannot read workspace records, grants or query history.
public struct DaymarkChangeSheet: View {
    @StateObject private var reader = Reader()
    @Environment(\.dismiss) private var dismiss
    public init() {}
    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Compare exports", systemImage: "rectangle.on.rectangle.angled").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 19).padding(.vertical, 10)
            Divider()
            Browser(reader: reader)
        }
        .frame(minWidth: 840, idealWidth: 964, maxWidth: 1120,
               minHeight: 564, idealHeight: 655, maxHeight: 820)
        .foregroundStyle(Color.ink)
        .onDisappear { reader.clear() }
    }
}
