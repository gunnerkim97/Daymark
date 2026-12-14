import DaymarkCore
import SwiftUI

struct FigureDetail: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: FigureDesk
    @Environment(\.narrowPage) private var narrow
    let value: FigureComparison
    let stale: Bool
    let remove: () -> Void
    @State private var discard = false

    private var selected: FigureRow? { desk.selected.flatMap(value.row) }
    private var shown: [FigureRow] { value.rows(in: desk.filter) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbar
            if stale {
                HStack {
                    Label("Saved version changed. Your edits are still here.", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if !desk.dirty {
                        Button("Reload") { Task { await desk.follow(model.location, in: model) } }
                    }
                    Button("Save a copy…") { desk.open(.recover, using: value) }
                }.panel(padding: 12)
            }
            if let message = desk.failure ?? desk.notice {
                HStack {
                    Text(verbatim: message).font(.callout).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(desk.failure == nil ? Color.tide : .coral)
                    Spacer()
                    IconButton("Dismiss message", "xmark") { desk.failure = nil; desk.notice = nil }
                }
            }
            if let selected {
                FigureReader(value: value, row: selected, shown: shown)
            } else {
                metrics
                PageScroll {
                    VStack(alignment: .leading, spacing: 12) {
                        if !value.translationChoices.isEmpty || !value.review.approvals.isEmpty { units }
                        if shown.isEmpty {
                            EmptyPanel("No figures in this view", symbol: "checkmark.circle",
                                       message: "Choose All to see every count, including your checked pairs.")
                                .frame(minHeight: 150).panel()
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(desk.filter.title).font(.headline)
                                    InfoTag(shown.count.formatted(), color: desk.filter.color)
                                    Spacer(minLength: 6)
                                    Button("Review first", systemImage: "arrow.right") {
                                        desk.selected = shown.first?.id
                                    }.keyboardShortcut(.return, modifiers: [.command])
                                }
                                FigureListRow(value: value, row: nil, open: {})
                                LazyVStack(spacing: 10) {
                                    ForEach(shown) { row in
                                        Divider()
                                        FigureListRow(value: value, row: row) { desk.selected = row.id }
                                    }
                                }
                            }.panel()
                        }
                        Text("Pairings start in reading order. Check the wording before accepting equal values. Checked rows stay visible in All.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 2)
                }.id(desk.filter)
            }
        }
        .alert("Discard this comparison’s edits?", isPresented: $discard) {
            Button("Cancel", role: .cancel) {}
            Button("Discard edits", role: .destructive) {
                desk.clear()
                model.openFigures()
            }
        } message: { Text("Saved reviews stay on this Mac. Unsaved text and decisions will be lost.") }
    }

    private var toolbar: some View {
        ModuleToolbar {
            IconButton(selected == nil ? "All reviews" : "Back to figures", "chevron.left") {
                if selected != nil { desk.selected = nil }
                else { model.openFigures() }
            }
            Text(verbatim: value.review.title).font(.title3.weight(.semibold)).lineLimit(1).help(value.review.title)
            if desk.dirty { InfoTag("Unsaved", color: .amber, dense: true) }
            Spacer(minLength: 2)
            if narrow {
                IconButton("Edit passages", "square.and.pencil") { desk.open(.passages, using: value) }
            } else {
                Button("Edit passages", systemImage: "square.and.pencil") { desk.open(.passages, using: value) }
            }
            Menu {
                Button("Edit passages…") { desk.open(.passages, using: value) }
                if !value.translationChoices.isEmpty || !value.review.approvals.isEmpty {
                    Button("Count units…") { desk.open(.units, using: value) }
                }
                Button("Supported figures…") { desk.open(.guide) }
                Divider()
                Button("Reuse unit choices…") { desk.open(.duplicate, using: value) }.disabled(desk.dirty)
                if desk.dirty {
                    Button("Save a copy…") { desk.open(.recover, using: value) }
                    Button("Discard edits…", role: .destructive) { discard = true }
                }
                if desk.base != nil {
                    Button("Remove review…", role: .destructive, action: remove)
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Comparison options").help("Comparison options")
            Button("Save") { desk.save(in: model) }.buttonStyle(.borderedProminent)
                .disabled(!desk.dirty || stale).keyboardShortcut("s", modifiers: [.command])
                .help("Save this private comparison on this Mac")
        }
    }

    private var metrics: some View {
        HStack(spacing: 5) {
            ForEach(FigureFilter.allCases, id: \.self) { filter in
                Button { desk.filter = filter } label: {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(filter.title).font(.callout.weight(.medium))
                            .foregroundStyle(desk.filter == filter ? filter.color : .mutedInk)
                            .lineLimit(1).minimumScaleFactor(0.9)
                        Text(value.counts[filter].formatted()).font(.system(size: 19, weight: .semibold))
                            .monospacedDigit().foregroundStyle(filter.color)
                    }
                    .padding(.horizontal, narrow ? 5 : 10).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .background(desk.filter == filter ? filter.color.opacity(0.1) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(filter.explanation)
                    .accessibilityLabel(filter.title).accessibilityValue(value.counts[filter].formatted())
                    .accessibilityAddTraits(desk.filter == filter ? .isSelected : [])
            }
        }.panel(padding: 6)
    }

    private var units: some View {
        HStack(spacing: 10) {
            Image(systemName: "character.book.closed").foregroundStyle(.tide)
            if value.review.approvals.isEmpty {
                Text("Which count words mean the same thing here?")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            } else {
                TagFlow {
                    ForEach(FigureUnit.allCases.filter(value.review.approvals.contains), id: \.self) { unit in
                        InfoTag(unit.translation ?? "", symbol: "checkmark", color: .tide)
                    }
                }
            }
            Spacer()
            Button("Count units…") { desk.open(.units, using: value) }.fixedSize()
        }.panel(padding: 12)
    }
}

struct FigureListRow: View {
    @Environment(\.narrowPage) private var narrow
    let value: FigureComparison
    let row: FigureRow?
    let open: () -> Void

    var body: some View {
        if let row {
            Button(action: open) {
                HStack(alignment: .center, spacing: 14) {
                    if !narrow, let occurrence = row.original ?? row.draft {
                        FigureContext(text: row.original == nil ? value.draft : value.original, item: occurrence,
                                      tint: row.original == nil ? .brand : .tide)
                            .lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    cell(row.original)
                    cell(row.draft)
                    HStack {
                        InfoTag(row.state, symbol: row.icon, color: row.tint, dense: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }.frame(width: 127)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .help("Check the two passages, their units and any other matching occurrences")
        } else {
            HStack(spacing: 14) {
                if !narrow { Text("Passage").frame(maxWidth: .infinity, alignment: .leading) }
                Text("Original").frame(maxWidth: .infinity, alignment: .trailing)
                Text("Draft").frame(maxWidth: .infinity, alignment: .trailing)
                Text("Review").frame(width: 127, alignment: .leading)
            }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
        }
    }

    @ViewBuilder private func cell(_ item: FigureOccurrence?) -> some View {
        if let item {
            VStack(alignment: .trailing, spacing: 3) {
                Text(verbatim: item.literal).fontWeight(.medium).monospacedDigit().lineLimit(1).help(item.literal)
                HStack(spacing: 6) {
                    if !narrow, item.ordinalInLine > 0 {
                        Text("Figure \(item.ordinalInLine + 1)")
                    }
                    Text("Line \(item.line)")
                }.monospacedDigit().font(.caption).foregroundStyle(.mutedInk)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            Text("Missing").font(.callout).foregroundStyle(.amber)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
