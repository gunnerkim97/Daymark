import SwiftUI
import DaymarkCore

struct MemoryRouteFilters: View {
    @Binding var trust: MemoryRouteTrust
    @Binding var forward: Bool
    @Binding var alternate: Bool

    private var explanation: String {
        switch trust {
        case .any: "Includes proposals, denials and conflicting accounts. Check the labels on each step."
        case .sourced: "Uses statements and confirmations. Skips denials, conflicting claims and unreviewed suggestions."
        case .confirmed: "Every step must be confirmed. Denials and conflicting claims stay out."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Picker("Claims", selection: $trust) {
                Text("All current").tag(MemoryRouteTrust.any)
                Text("Sourced").tag(MemoryRouteTrust.sourced)
                Text("Confirmed").tag(MemoryRouteTrust.confirmed)
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Allowed claims")
            Text(explanation).foregroundStyle(.mutedInk).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Follow arrows forward only", isOn: $forward).toggleStyle(.checkbox)
            Toggle("Look for a second path using different records", isOn: $alternate).toggleStyle(.checkbox)
        }
    }
}
