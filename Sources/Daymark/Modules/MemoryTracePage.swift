import SwiftUI
import DaymarkCore

/// Resolve names in a separate view so typing never reruns the route query.
struct MemoryTracePage: View {
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    @State private var first: MemoryEntity?
    @State private var last: MemoryEntity?
    @State private var choosing: Endpoint?
    @State private var bound = 8
    @State private var trust: MemoryRouteTrust = .any
    @State private var forward = false
    @State private var alternate = false
    @State private var showFilters = false

    private var hasFilters: Bool { trust != .any || forward || alternate }

    private enum Endpoint: String { case first = "From", last = "To" }
    init(start: MemoryEntity? = nil, end: MemoryEntity? = nil) {
        _first = State(initialValue: start)
        _last = State(initialValue: end)
        _choosing = State(initialValue: start == nil ? .first : (end == nil ? .last : nil))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Find a path", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.headline)
                    Spacer()
                    Button {
                        showFilters.toggle()
                    } label: {
                        Label("Filters", systemImage: hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }.fixedSize().accessibilityValue(showFilters ? "Expanded" : "Collapsed")
                    Picker("Maximum steps", selection: $bound) {
                        ForEach([1, 2, 4, 8, 16], id: \.self) { steps in
                            Text(steps == 1 ? "Direct only" : "Up to \(steps) steps").tag(steps)
                        }
                    }.labelsHidden().fixedSize().accessibilityLabel("Maximum steps")
                }
                HStack(spacing: 9) {
                    endpoint(.first, first)
                    IconButton("Swap start and end", "arrow.left.arrow.right") {
                        (first, last) = (last, first)
                    }.disabled(first == nil || last == nil || choosing != nil)
                    endpoint(.last, last)
                }
                if showFilters {
                    MemoryRouteFilters(trust: $trust, forward: $forward, alternate: $alternate)
                } else if hasFilters {
                    TagFlow {
                        if trust != .any { InfoTag(trust == .confirmed ? "Confirmed only" : "Sourced", color: .tide) }
                        if forward { InfoTag("Forward only", symbol: "arrow.right", color: .iris) }
                        if alternate { InfoTag("Different records", symbol: "rectangle.on.rectangle", color: .memoryInk) }
                        Button("Reset") { trust = .any; forward = false; alternate = false }
                            .buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
                    }
                }
                if let choosing {
                    MemoryNameChoices(
                        prompt: choosing == .first ? "Choose a starting point" : "Choose a destination",
                        other: choosing == .first ? last?.id : first?.id,
                        cancel: (first != nil && last != nil) ? { self.choosing = nil } : nil
                    ) { value in
                        if choosing == .first { first = value } else { last = value }
                        self.choosing = first == nil ? .first : (last == nil ? .last : nil)
                    }.id(choosing)
                }
            }.panel()
            if choosing == nil, let first, let last {
                MemoryTraceResults(from: first.id, to: last.id, bound: bound, trust: trust,
                                   forward: forward, alternate: $alternate)
                    .id("\(first.id)/\(last.id)/\(bound)/\(trust.rawValue)/\(forward)/\(alternate)")
            } else {
                MemoryNotice("Choose two names to see the shortest chain of current claims. Use Filters to follow arrows or require confirmed claims. Open any step to read its evidence.", symbol: "info.circle", color: .memoryInk)
            }
        }
        .onChange(of: desk.project) { reset() }
        .onChange(of: shelf.revision) { reset() }
    }

    private func reset() {
        first = nil
        last = nil
        choosing = .first
        desk.entity = nil
    }

    private func endpoint(_ end: Endpoint, _ value: MemoryEntity?) -> some View {
        Button { choosing = end } label: {
            HStack(spacing: 9) {
                Image(systemName: value?.kind.atlasSymbol ?? "magnifyingglass")
                    .frame(width: 20).foregroundStyle(value?.kind.atlasColor ?? .memoryInk)
                VStack(alignment: .leading, spacing: 4) {
                    Text(end.rawValue).font(.caption).foregroundStyle(.mutedInk)
                    Text(value?.name ?? "Choose a name").fontWeight(.medium).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.mutedInk)
            }.padding(10).contentShape(Rectangle())
                .background(.memoryInk.opacity(choosing == end ? 0.095 : 0.045), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.memoryInk.opacity(choosing == end ? 0.65 : 0), lineWidth: 1.4))
        }.buttonStyle(.plain).help(value?.name ?? "Choose a name")
    }
}

struct MemoryNameChoices: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    let prompt: String
    let other: String?
    let cancel: (() -> Void)?
    let choose: (MemoryEntity) -> Void
    @State private var query = ""
    @State private var rows: [MemoryEntity]?
    @State private var failure: String?
    @FocusState private var focused: Bool
    private var term: String { String(query.prefix(400)).trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text(prompt).font(.callout.weight(.semibold))
                Spacer()
                if let cancel { Button("Cancel", action: cancel) }
            }
            TextField("Start typing a name or an alias", text: $query)
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused)
                .onSubmit { if let rows, rows.count == 1, let item = rows.first { choose(item) } }
            if let failure {
                MemoryNotice(failure)
            } else if let rows {
                if rows.isEmpty {
                    Text(term.isEmpty ? "There are no other recent names. Try a search or add a memory." : "No other current name begins with those characters.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(term.isEmpty ? "Recent names" : "Matching names").font(.caption).foregroundStyle(.mutedInk)
                    ForEach(rows) { item in
                        Button { choose(item) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.kind.atlasSymbol).foregroundStyle(item.kind.atlasColor)
                                    .frame(width: 26)
                                Text(item.name).lineLimit(1).fontWeight(.medium)
                                Spacer(minLength: 6)
                                if rows.contains(where: { $0.name == item.name && $0.kind == item.kind && $0.id != item.id }) {
                                    Text(String(item.id.suffix(8))).font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.mutedInk)
                                }
                                Text(item.kind.rawValue.capitalized).font(.callout).foregroundStyle(.mutedInk)
                                    .frame(width: 78, alignment: .trailing)
                                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.mutedInk)
                            }.frame(height: 27).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(item.name)
                    }
                }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 86) }
        }
        .onAppear { focused = true }
        .task(id: "\(desk.project?.uuidString ?? "all")/\(shelf.revision)/\(term)") {
            let scope = desk.project, prefix = term
            failure = nil
            rows = nil
            do {
                if !prefix.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
                let choices = try await model.memoryJob { try $0.nameChoices(prefix, project: scope, limit: 10) }
                rows = Array(choices.lazy.filter { $0.id != other }.prefix(8))
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}
