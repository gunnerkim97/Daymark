import SwiftUI
import DaymarkCore

/// Compare saved evidence only on request. The candidate never enters the
/// index, an embedding job, a prompt or retrieval history during review.
struct MemoryCollectionQuotes: View {
    let plan: MemoryCollection.Plan
    let file: UUID
    @EnvironmentObject private var model: Workspace
    @State private var content: MemoryCollectionEvidence?
    @State private var offset = 0
    @State private var failed = false
    @State private var loaded: String?
    private let count = 6
    private var request: String { "\(plan.id)-\(file)-\(offset)-\(model.revision)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if loaded == request, let content {
                HStack {
                    Text(content.excerpts == 1 ? "1 indexed excerpt" : "\(content.excerpts.formatted()) indexed excerpts")
                        .fontWeight(.medium).monospacedDigit()
                    Spacer()
                    MemoryPager(offset: $offset, rows: content.items.count, page: count)
                }
                Text("Check each saved quotation in context. The same words can have a new meaning. Replacing this file changes its citation.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ForEach(content.items.prefix(count)) { item in
                    quote(item)
                }
            } else if loaded == request && failed {
                MemoryNotice("No current evidence to compare. This file may be unindexed or unavailable. Check the current source in Memory.")
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 90)
            }
        }.task(id: request) { await load() }
    }

    private func quote(_ item: MemoryCollectionEvidence.Item) -> some View {
        let tint: Color = item.match == .absent ? .amber : item.match == .present ? .tide : .mutedInk
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                InfoTag(item.match.rawValue, color: tint, dense: true)
                InfoTag(item.trust.label, color: .memoryInk, dense: true)
                Spacer(minLength: 0)
                if let location = item.location {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(verbatim: "Saved \(location)")
                        if let firstLine = item.firstLine { Text("First match on disk at line \(firstLine.formatted())") }
                    }.font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let claim = item.claim, item.quote != claim, item.quote != claim + "." {
                Text(verbatim: claim).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            }
            if let quote = item.quote {
                Text(verbatim: quote).lineSpacing(2).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("No literal quotation from this file is available in the relationship’s displayed evidence.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.panel(padding: 12)
    }

    private func load() async {
        let requestID = request, start = offset, amount = count + 1, document = file, review = plan
        content = nil
        failed = false
        loaded = nil
        do {
            let value = try await model.memoryJob {
                try $0.collectionEvidence(review, file: document, limit: amount, offset: start)
            }
            guard !Task.isCancelled, request == requestID else { return }
            if value.items.isEmpty && offset > 0 { offset = 0; return }
            content = value
            loaded = requestID
        } catch {
            guard !Task.isCancelled, request == requestID else { return }
            failed = true
            loaded = requestID
        }
    }
}
