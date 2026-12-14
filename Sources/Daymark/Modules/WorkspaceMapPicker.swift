import SwiftUI
import DaymarkCore

struct WorkspaceMapPicker: View {
    @EnvironmentObject private var model: Workspace
    let graph: WorkspaceGraph
    let title: String
    var excluding: WorkReference?
    let choose: (WorkReference) -> Void
    @State private var query = ""
    @State private var scope: WorkReference.Kind?
    @FocusState private var editing: Bool

    private var results: [WorkVertex] {
        graph.search(query, kind: scope, limit: 102).filter { $0.id != excluding }
    }

    var body: some View {
        let matches = results
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Picker("Kind", selection: $scope) {
                    Text("All kinds").tag(WorkReference.Kind?.none)
                    ForEach(WorkReference.Kind.allCases.filter { model.enabled($0.module) }, id: \.self) { kind in
                        Text(kind.label).tag(Optional(kind))
                    }
                }.frame(width: 124).labelsHidden()
            }
            TextField("Find by title", text: $query).focused($editing)
                .onSubmit { if let first = results.first { choose(first.id) } }
            if matches.isEmpty {
                EmptyPanel("No matches", symbol: "magnifyingglass", message: "Choose another kind or try a shorter title.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(matches.prefix(100)) { vertex in
                            Button { choose(vertex.id) } label: {
                                HStack(spacing: 10) {
                                    MapGlyph(kind: vertex.kind, size: 29)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(vertex.title).lineLimit(1).fontWeight(.medium)
                                        HStack {
                                            Text(vertex.kind.label).foregroundStyle(vertex.kind.tint)
                                            Text(vertex.detail).lineLimit(1).foregroundStyle(.mutedInk)
                                        }.font(.system(size: 12))
                                    }
                                    Spacer()
                                    if vertex.id == matches.first?.id && editing {
                                        Image(systemName: "return").foregroundStyle(.mutedInk)
                                    } else {
                                        Label("\(graph.degree(of: vertex.id))", systemImage: "link").font(.caption)
                                            .foregroundStyle(.mutedInk)
                                    }
                                }.padding(.vertical, 6).padding(.horizontal, 7)
                                    .background(vertex.id == matches.first?.id && editing ? Color.brand.opacity(0.07) : .clear,
                                                in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).help(vertex.title)
                        }
                        if matches.count > 100 {
                            Text("Showing the first 100. Type more to narrow the list.").font(.callout).foregroundStyle(.mutedInk)
                        }
                    }
                }.id(query)
            }
        }.padding(16).frame(width: 362, height: 370)
            .onAppear { editing = true }
    }
}

struct MapGlyph: View {
    let kind: WorkReference.Kind
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .frame(width: size, height: size)
            .background(kind.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.29))
            .foregroundStyle(kind.tint).accessibilityHidden(true)
    }
}
