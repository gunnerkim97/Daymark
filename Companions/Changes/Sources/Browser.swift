import SwiftUI

struct Browser: View {
    @ObservedObject var reader: Reader

    var body: some View {
        Group {
            if let comparison = reader.comparison {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        FileButton(reader: reader, side: .earlier)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        FileButton(reader: reader, side: .later)
                        Spacer(minLength: 6)
                        Button(reader.revealed ? "Hide earlier text" : "Show earlier text",
                               systemImage: reader.revealed ? "eye.slash" : "eye") {
                            reader.toggleEarlier()
                        }
                        .frame(width: 160)
                        .help("Reveals earlier claims, titles and sources for this pair. Earlier exports may include withdrawn text.")
                        Button("Clear") { reader.clear() }
                            .help("Close both files and clear the comparison")
                    }
                    .padding(.horizontal, 18).padding(.top, 12)
                    HStack(spacing: 8) {
                        ForEach(ChangeFilter.allCases) { mode in
                            filter(mode, total: comparison.counts[mode, default: 0])
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    if comparison.scopesDiffer {
                        Label(comparison.hasOverlap ?
                              "These files cover different sets of projects. Check the scope before interpreting changes." :
                              "These files have no project in common. Check your exports before comparing.",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(Color.ochre)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18).padding(.bottom, 12)
                    }
                    Divider()
                    GeometryReader { size in
                        HStack(spacing: 0) {
                            sideList
                                .frame(width: min(380, max(292, size.size.width * 0.34)))
                            Divider()
                            if let row = comparison.find(reader.selected) {
                                Details(reader: reader, comparison: comparison, row: row)
                                    .id(row.id)
                            } else {
                                empty
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: reader.revealed ? "eye" : "lock")
                        Text(reader.revealed ? "Earlier text can include withdrawn material." :
                             "Earlier text is hidden. The later file may contain historical claims.")
                        Spacer()
                        Text("\(reader.results.count.formatted()) shown").monospacedDigit()
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 19).padding(.vertical, 9)
                }
            } else {
                Entrance(reader: reader)
            }
        }
        .background(Color.field)
        .alert("Couldn’t compare files", isPresented: Binding(get: { reader.error != nil },
                                                            set: { if !$0 { reader.error = nil } })) {
            Button("OK") {}
        } message: { Text(reader.error ?? "") }
    }

    func filter(_ mode: ChangeFilter, total: Int) -> some View {
        let current = mode == reader.filter
        return Button { reader.select(mode) } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.symbol).foregroundStyle(mode.color)
                Text(mode.rawValue).fontWeight(current ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 1)
                Text(total.formatted()).fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 36)
            .contentShape(Rectangle())
            .background(current ? Color.ocean.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(current ? Color.ocean : .rule) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    var empty: some View {
        VStack(spacing: 9) {
            Image(systemName: reader.query.isEmpty ? "rectangle.stack" : "magnifyingglass").font(.title)
                .foregroundStyle(Color.ocean)
            Text(reader.query.isEmpty ? "No relationships in this group" : "No matches")
                .font(.headline)
            if !reader.query.isEmpty {
                Button("Clear search") { reader.query = "" }
            } else if reader.filter != .same {
                Button("View unchanged") { reader.select(.same) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sideList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a name or relationship", text: $reader.query)
                    .textFieldStyle(.plain)
                    .disabled(reader.filter == .absent && !reader.revealed)
                if !reader.query.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { reader.query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32).tile(radius: 8)
            .padding(12)
            if reader.filter == .absent && !reader.revealed {
                Text("Earlier text may include withdrawn material. Choose Show earlier text to search it.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.bottom, 10)
            }
            Divider()
            ScrollViewReader { proxy in
                List(reader.results, selection: $reader.selected) { row in
                    ChangeRow(row: row, revealed: reader.revealed, countWidth: reader.comparison?.countWidth ?? 14)
                        .tag(row.id)
                        .listRowInsets(EdgeInsets(top: 9, leading: 8, bottom: 9, trailing: 8))
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
                .onChange(of: reader.selected) { _, key in
                    if let key { proxy.scrollTo(key) }
                }
            }
        }
        .background(Color.paper.opacity(0.58))
    }
}

struct ChangeRow: View {
    let row: Change
    let revealed: Bool
    let countWidth: CGFloat
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: row.state.symbol)
                .font(.system(size: 16, weight: .medium)).frame(width: 20)
                .accessibilityLabel(row.state.rawValue)
            VStack(alignment: .leading, spacing: 4) {
                if let fact = row.visible(revealed) {
                    Text(verbatim: fact.subject.name).font(.headline).lineLimit(1)
                    Text(verbatim: (fact.negated ? "Denied claim — " : "") + fact.verb + " " + fact.object.name)
                        .lineLimit(2)
                } else {
                    Text("Earlier relationship").font(.headline)
                    Text("Text hidden")
                }
                HStack(spacing: 6) {
                    Text(row.differences.first ?? row.state.rawValue)
                        .fontWeight(.medium)
                    Spacer()
                    if let total = row.visible(revealed)?.evidenceCount {
                        Image(systemName: "text.quote").accessibilityHidden(true)
                        Text(total.formatted()).monospacedDigit()
                            .frame(width: countWidth, alignment: .trailing)
                            .accessibilityLabel("\(total) supporting passages")
                    }
                }
                .foregroundStyle(.secondary).font(.callout)
            }
        }
        .padding(.vertical, 2).contentShape(Rectangle())
    }
}
