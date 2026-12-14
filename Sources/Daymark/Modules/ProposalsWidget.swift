import DaymarkCore
import SwiftUI

/// What is waiting for my decision? One row per proposal, independent
/// from the number of edits or the submitter's claimed identity.
struct ProposalsWidget: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        let queue = ChangeProposal.sorted(model.items(ChangeProposal.self).filter { $0.state == .pending })
        VStack(alignment: .leading, spacing: 9) {
            if queue.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass").font(.title).foregroundStyle(.iris)
                    Text("No proposals waiting").font(.headline)
                    Button("Review a draft") { model.go(.proposals) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Button { model.go(.proposals) } label: {
                    HStack {
                        Text("\(queue.count) pending").fontWeight(.semibold).monospacedDigit()
                        Spacer()
                        Text("View all").font(.callout).foregroundStyle(.brand)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open all pending proposals")
                ForEach(queue.prefix(3)) { item in
                    Button { model.go(.proposals, id: item.id) } label: {
                        HStack(spacing: 9) {
                            let visible = item.missingModule(in: model) == nil
                            let tint = visible ? item.primaryColor : Color.mutedInk
                            Image(systemName: visible ? item.primarySymbol : "eye.slash")
                                .font(.system(size: 14, weight: .medium)).foregroundStyle(tint)
                                .frame(width: 31, height: 31).background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: visible ? item.title : "Module off").fontWeight(.medium).lineLimit(1)
                                    .help(visible ? item.title : "Review your module settings")
                                HStack(spacing: 7) {
                                    Text(item.countText).font(.caption).foregroundStyle(.mutedInk).fixedSize()
                                    if visible {
                                        InfoTag(item.author, symbol: "person", color: .mutedInk, dense: true)
                                            .help("Reported by " + item.author)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.frame(height: 43).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
