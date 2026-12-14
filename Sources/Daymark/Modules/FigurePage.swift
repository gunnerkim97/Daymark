import SwiftUI
import DaymarkCore

struct FigurePage: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        if model.enabled(.figures) { FigurePane(desk: model.figureDesk) }
        else { EmptyPanel("Bilingual figures is off", symbol: "number.square", message: "Enable this module in Settings.") }
    }
}

struct FigurePane: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var desk: FigureDesk
    @State private var pendingDelete: FigureReview?

    private var libraryFilter: FigureFilter {
        if case .figureRows(let filter) = model.location.section { return filter }
        return .all
    }
    private var stale: Bool {
        guard let base = desk.base else { return false }
        return model.item(FigureReview.self, id: base.id)?.revision != base.revision
    }

    var body: some View {
        Group {
            if (model.selection != nil || model.location.section == .figureNew) && !desk.canOpen(model.selection) {
                keepWork
            } else if let id = model.selection {
                if let active = desk.active, active.review.id == id {
                    FigureDetail(value: active, stale: stale, remove: { pendingDelete = desk.base })
                } else if let failure = desk.failure {
                    VStack(spacing: 12) {
                        Text(failure).foregroundStyle(.mutedInk)
                        Button("Show reviews") { model.openFigures() }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView("Reading figures").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                let values = model.items(FigureReview.self)
                if values.isEmpty && !desk.dirty { welcome }
                else {
                    WidgetProjection(key: model.stamp(FigureReview.self), compute: { FigureShelf(values) }) { shelf in
                        FigureLibrary(shelf: shelf, filter: libraryFilter, remove: { pendingDelete = $0 })
                    }
                }
            }
        }
        .environmentObject(desk)
        .task(id: model.pageVisit) { await desk.follow(model.location, in: model) }
        .onChange(of: model.stamp(FigureReview.self)) {
            guard !desk.dirty, desk.form == nil, let id = model.selection,
                  model.item(FigureReview.self, id: id)?.revision != desk.active?.review.revision else { return }
            desk.clear()
            Task { await desk.follow(model.location, in: model) }
        }
        .sheet(item: $desk.form) { form in
            if model.enabled(.figures) {
                FigureForm(item: form).environmentObject(desk).environmentObject(model)
            }
        }
        .alert("Remove this private review?", isPresented: Binding(get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { saved in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { desk.remove(saved, in: model) }
        } message: { saved in
            Text("“\(saved.title)” and its passages, decisions and current edits will be removed. Earlier backups can still contain them.")
        }
    }

    private var keepWork: some View {
        VStack(spacing: 15) {
            Image(systemName: "pencil.and.list.clipboard").font(.system(size: 25)).foregroundStyle(.tide)
            Text("One comparison has unsaved changes").font(.headline)
            Text(verbatim: desk.active?.review.title ?? "").lineLimit(3)
            Text("Return to save it, or discard the edits and continue.").foregroundStyle(.mutedInk)
            HStack(spacing: 12) {
                Button("Discard and continue", role: .destructive) {
                    desk.clear()
                    Task { await desk.follow(model.location, in: model) }
                }
                Button("Return to edits") { model.openFigures(desk.active?.review.id) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var welcome: some View {
        PageScroll {
            VStack(alignment: .center, spacing: 17) {
                HStack(alignment: .center, spacing: 16) {
                    sample("2만 5천 부", label: "Original")
                    Image(systemName: "notequal").foregroundStyle(.coral).font(.title2)
                    sample("2,500 copies", label: "Draft")
                }
                VStack(spacing: 7) {
                    Text("Did a zero go missing?").font(.system(size: 20, weight: .semibold))
                    Text("Compare the figures in two passages. Check the units, follow the arithmetic and correct a number where it appears.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 365)
                }.multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Try print order") { desk.open(.sample) }
                    Button("Compare passages", systemImage: "plus") { desk.open(.passages) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }.controlSize(.large)
                Label("Only Save writes your text to this Mac.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.mutedInk)
            }.frame(maxWidth: .infinity, minHeight: 300).panel().padding(.vertical, 2)
        }
    }

    private func sample(_ text: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout).foregroundStyle(.mutedInk)
            Text(verbatim: text).font(.system(size: 17, weight: .semibold)).monospacedDigit()
        }.padding(13).frame(width: 146).background(Color.tide.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct FigureLibrary: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: FigureDesk
    let shelf: FigureShelf
    let filter: FigureFilter
    let remove: (FigureReview) -> Void
    @State private var search = ""

    private var visible: [FigureShelf.Summary] {
        shelf.items.filter {
            $0.counts[filter] > 0 && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Text("Reviews").font(.title3.weight(.semibold))
                InfoTag(visible.count.formatted(), color: .tide)
                Spacer()
                if filter != .all {
                    Button("Show all") { search = ""; model.openFigures() }
                } else {
                    TextField("Find a review", text: $search).textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 210).accessibilityLabel("Find a review by title")
                }
                Button("New comparison", systemImage: "plus") { model.go(.figures, section: .figureNew) }
                    .buttonStyle(.borderedProminent)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    if desk.dirty, let current = desk.active {
                        HStack(spacing: 10) {
                            InfoTag("Unsaved", symbol: "pencil", color: .amber)
                            Text(verbatim: current.review.title).fontWeight(.medium).lineLimit(1)
                            Spacer()
                            Button("Continue") { model.openFigures(current.review.id) }
                        }.panel(padding: 13)
                    }
                    if !shelf.items.isEmpty {
                        Text(filter == .all ? "Saved comparisons" : "Reviews with figures to check").font(.headline)
                        if visible.isEmpty {
                            EmptyPanel("No matching reviews", symbol: "number.square", message: "Try a different title or view all reviews.")
                                .frame(minHeight: 155)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                FigureColumns(summary: nil, filter: filter)
                                ForEach(visible) { item in
                                    Divider()
                                    FigureColumns(summary: item, filter: filter)
                                }
                            }.panel()
                        }
                    }
                    if !shelf.unavailable.isEmpty {
                        Text("These saved comparisons cannot be read. Keep a backup before removing them.")
                            .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                        ForEach(shelf.unavailable) { item in
                            HStack {
                                Text(verbatim: item.title).lineLimit(2)
                                Spacer()
                                Button("Remove…", role: .destructive) { remove(item) }
                            }.panel()
                        }
                    }
                    Label("Only saved reviews appear on the dashboard. Titles stay out of global search.",
                          systemImage: "lock").foregroundStyle(.mutedInk).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 2)
            }
        }
    }
}

struct FigureColumns: View {
    @Environment(\.narrowPage) private var narrow
    @EnvironmentObject private var model: Workspace
    let summary: FigureShelf.Summary?
    var filter: FigureFilter = .all
    var widget = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: widget ? 9 : 12) {
            if let summary {
                Button { model.openFigures(summary.id, filter: filter) } label: {
                    Text(verbatim: summary.title).font(widget ? .callout.weight(.medium) : .body.weight(.medium))
                        .multilineTextAlignment(.leading).lineLimit(widget ? 1 : 3)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(summary.title)
            } else {
                Text("Review").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !narrow, !widget {
                Group {
                    if let summary {
                        Text(summary.updated, format: .dateTime.month(.abbreviated).day().year())
                            .accessibilityLabel("Last edited").accessibilityValue(summary.updated.formatted())
                    } else {
                        Text("Last edited").fontWeight(.medium)
                    }
                }.font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    .lineLimit(1).frame(width: 115, alignment: .trailing)
            }
            ForEach([FigureFilter.unmatched, .different, .pending], id: \.self) { kind in
                let width: CGFloat = widget ? 60 : 72
                if let summary {
                    Button { model.openFigures(summary.id, filter: kind) } label: {
                        Text(summary.counts[kind].formatted()).font(.body.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(summary.counts[kind] == 0 ? Color.mutedInk : kind.color)
                            .frame(width: width, alignment: .trailing).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(summary.title + ", " + kind.title)
                        .accessibilityValue(summary.counts[kind].formatted()).help(kind.explanation)
                } else {
                    Text(kind.title).font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                        .lineLimit(1).frame(width: width, alignment: .trailing).help(kind.explanation)
                }
            }
        }
    }
}
