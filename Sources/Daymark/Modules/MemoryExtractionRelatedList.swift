import SwiftUI
import DaymarkCore

struct MemoryExtractionRelatedList: View {
    @ObservedObject var flow: MemoryExtractionFlow

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 12) {
                Text("Other sources may mention the same people or ideas as the original claim. Check the wording before including a passage.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if flow.related.isEmpty && !flow.busy {
                    EmptyPanel("No related passages found", symbol: "link",
                               message: "Try Change source to browse every available source in this project.")
                        .frame(minHeight: 180)
                }
                ForEach(flow.related) { item in
                    row(item)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 14)
        }
    }

    private func row(_ item: MemoryExtraction.Related) -> some View {
        let passage = item.passage
        let selected = flow.selected.contains(passage)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                flow.toggle(passage)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(selected ? Color.brand : .mutedInk)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: passage.evidence.title)
                                .font(.headline).lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(passage.bytes.formatted() + " B").font(.caption)
                                .foregroundStyle(.mutedInk).monospacedDigit().frame(width: 55, alignment: .trailing)
                        }
                        Text(verbatim: passage.evidence.quote).lineSpacing(2)
                            .lineLimit(selected ? nil : 3).fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: passage.evidence.location).font(.caption).foregroundStyle(.mutedInk)
                    }
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint(selected ? "Remove this passage" : "Select and expand this passage")
            HStack(alignment: .top) {
                TagFlow {
                    ForEach(item.reasons, id: \.self) { reason in
                        InfoTag(reason.rawValue, color: reason == .meaning ? .iris : reason == .words ? .tide : .brand, dense: true)
                    }
                }
                Spacer(minLength: 6)
                Button("Open source") {
                    flow.choose(passage.evidence.source, title: passage.evidence.title)
                }.controlSize(.small).fixedSize()
            }.padding(.leading, 32)
        }.panel(padding: 13)
    }
}
