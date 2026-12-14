import SwiftUI
import DaymarkCore

struct PrivateDraftWidget: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        PrivateDraftCard(session: model.privateDraft) { model.go(.drafts) }
    }
}

/// What needs my attention in this window? No sender, original, placeholder
/// text, request or answer is shown on the Dashboard.
private struct PrivateDraftCard: View {
    @ObservedObject var session: PrivateDraftSession
    let open: () -> Void

    var body: some View {
        if session.active {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        InfoTag(session.example ? "Example" : "In memory", symbol: "lock", color: .tide)
                        Spacer()
                        Text("\(session.stage.step + 1) of 4").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                    Text(session.stage.label).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        ForEach(0..<4) { step in
                            Capsule().fill(step <= session.stage.step ? Color.tide : Color.line).frame(height: 6)
                        }
                    }.accessibilityHidden(true)
                    Text(session.count == 1 ? "1 protected detail" : "\(session.count) protected details")
                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    Spacer(minLength: 1)
                    HStack {
                        Text(session.stage == .review ? "Review draft" : "Resume draft")
                        Spacer()
                        Image(systemName: "arrow.right")
                    }.font(.system(size: 13, weight: .semibold)).foregroundStyle(.tide)
                }.padding(15).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.tide.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open the current private draft")
        } else {
            VStack(spacing: 12) {
                EmptyPanel("Mask a draft", symbol: ModuleID.drafts.symbol,
                           message: "Keep selected details on this Mac during a rewrite.")
                    .frame(height: 99)
                Button("Start draft", systemImage: "square.and.pencil", action: open)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
