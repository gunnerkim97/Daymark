import SwiftUI
import DaymarkCore

struct MemoryExtractionPicker: View {
    @ObservedObject var flow: MemoryExtractionFlow
    private var choosing: Bool { flow.stage == .sources }
    private var visible: [MemoryExtraction.Passage] {
        flow.onlySelected ? flow.selected : (flow.page?.passages ?? [])
    }
    private var length: Int { MemoryExtraction.pageLength }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !choosing {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text").foregroundStyle(.tide).accessibilityHidden(true)
                    Text(verbatim: flow.onlySelected ? "Selected passages" : flow.sourceTitle)
                        .font(.headline).lineLimit(1).help(flow.sourceTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Related", systemImage: "link") { flow.findRelated() }
                        .help("Look for related passages in other sources using the original claim")
                    Button("Change source") { flow.browse() }
                }.padding(.horizontal, 18)
            }
            if !flow.onlySelected {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk).imageScale(.small)
                        TextField(choosing ? "Find a source" : "Find text in this source",
                                  text: Binding(get: { flow.query }, set: { flow.search($0) }))
                            .textFieldStyle(.plain)
                        if !flow.query.isEmpty {
                            Button("Clear search", systemImage: "xmark.circle.fill") { flow.search("") }
                                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.mutedInk)
                        }
                    }.padding(.horizontal, 10).frame(height: 30)
                        .background(.paper, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.line).allowsHitTesting(false))
                    if flow.hasNext || flow.offset > 0 { pager }
                }.padding(.horizontal, 18)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    if choosing { listSources }
                    else { listPassages }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
            }.id("\(choosing)-\(flow.source?.key ?? "")-\(flow.offset)-\(flow.onlySelected)")
            if !choosing {
                HStack(spacing: 10) {
                    let count = "\(flow.selected.count) of \(MemoryExtraction.passageLimit) selected"
                    if flow.selected.isEmpty {
                        Text(count).monospacedDigit().foregroundStyle(.mutedInk)
                    } else {
                        Button {
                            flow.onlySelected.toggle()
                        } label: {
                            Text(flow.onlySelected ? "Show source" : count).monospacedDigit()
                        }.buttonStyle(.plain).foregroundStyle(.brand)
                    }
                    Spacer()
                    Text("\(flow.bytes.formatted()) of \(MemoryExtraction.byteLimit.formatted()) bytes")
                        .monospacedDigit().foregroundStyle(.mutedInk)
                }.font(.callout).padding(.horizontal, 18)
            }
        }.padding(.vertical, 12)
    }

    private var pager: some View {
        HStack(spacing: 5) {
            let count = choosing ? min(flow.sources.count, length) : visible.count
            if count > 0 {
                Text("\(flow.offset + 1)–\(flow.offset + count)").font(.callout)
                    .foregroundStyle(.mutedInk).monospacedDigit()
            }
            Button("Previous results", systemImage: "chevron.left") { flow.turn(-1) }
                .disabled(flow.offset == 0 || flow.busy).help("Previous results")
            Button("More results", systemImage: "chevron.right") { flow.turn(1) }
                .disabled(!flow.hasNext || flow.busy).help("More results")
        }.labelStyle(.iconOnly)
    }

    @ViewBuilder private var listSources: some View {
        if flow.sources.isEmpty {
            if !flow.busy {
                EmptyPanel("No available sources", symbol: "books.vertical",
                           message: "Try another title or check the source choices in Memory settings.").frame(height: 165)
            }
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text("Source")
                    Spacer()
                    Text("Passages")
                        .frame(width: 72, alignment: .trailing)
                        .padding(.trailing, 20)
                }.font(.caption).foregroundStyle(.mutedInk).padding(.vertical, 6)
                ForEach(flow.sources.prefix(length)) { row in
                    Divider()
                    Button {
                        flow.choose(row.key, title: row.title)
                    } label: {
                        HStack(spacing: 9) {
                            Text(verbatim: row.title).lineLimit(2).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if row.key == flow.source { InfoTag("Current", color: .tide, dense: true) }
                            Text(row.count.formatted()).monospacedDigit().fontWeight(.medium)
                                .frame(width: 72, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                .frame(width: 11)
                        }.padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(row.title)
                }
            }.panel(padding: 12)
        }
    }

    @ViewBuilder private var listPassages: some View {
        if visible.isEmpty {
            if !flow.busy {
                EmptyPanel("No matching passages", symbol: "text.magnifyingglass",
                           message: "Try another phrase or choose a different source with current readable text.")
                    .frame(height: 130)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visible) { row in
                    if row.id != visible.first?.id { Divider().padding(.leading, 32) }
                    let selected = flow.selected.contains(row)
                    Button {
                        flow.toggle(row)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(selected ? Color.brand : .mutedInk)
                                .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 6) {
                                if flow.onlySelected {
                                    Text(verbatim: row.evidence.title).fontWeight(.semibold).lineLimit(2)
                                }
                                if row.selectable {
                                    Text(verbatim: row.evidence.quote).lineSpacing(2)
                                        .lineLimit(selected ? nil : 3).fixedSize(horizontal: false, vertical: true)
                                } else {
                                    Label("This passage is too large or contains hidden controls.", systemImage: "lock")
                                        .foregroundStyle(.mutedInk)
                                }
                                Text(verbatim: row.evidence.location).font(.caption).foregroundStyle(.mutedInk)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.bytes.formatted() + " B").font(.caption).monospacedDigit()
                                .foregroundStyle(.mutedInk).frame(width: 55, alignment: .trailing)
                        }.multilineTextAlignment(.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!row.selectable).padding(.vertical, 10)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityHint(selected ? "Remove this passage" : "Select and expand this passage")
                }
            }.panel(padding: 13)
        }
    }
}
