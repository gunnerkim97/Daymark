import SwiftUI
import DaymarkCore

extension Workspace {
    var recentDesks: [WorkDesk] {
        items(WorkDesk.self).sorted { left, right in
            if left.lastOpened != right.lastOpened {
                return (left.lastOpened ?? .distantPast) > (right.lastOpened ?? .distantPast)
            }
            return left.title.localizedStandardCompare(right.title) == .orderedAscending
        }
    }
}

struct DeskPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var editing: DeskDraft?
    @State private var reviewing: WorkDesk?
    @State private var deleting: WorkDesk?
    @State private var query = ""
    @State private var newest = true
    @FocusState private var finding: Bool

    var body: some View {
        let desks = model.recentDesks
        let matches = desks.filter { desk in
            query.isEmpty || desk.title.localizedCaseInsensitiveContains(query)
                || desk.intent.localizedCaseInsensitiveContains(query)
                || desk.resources.contains { $0.title.localizedCaseInsensitiveContains(query) }
        }
        let ordered = newest ? matches : matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return Group {
            if desks.isEmpty {
                VStack(spacing: 15) {
                    EmptyPanel("Set up a desk for a project", symbol: ModuleID.desks.symbol,
                               message: "Gather your working files, websites and Daymark view. Choose what opens when you come back.")
                        .frame(height: 112)
                    addButton.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    ModuleToolbar {
                        Picker("Sort desks", selection: $newest) {
                            Text("Recently used").tag(true)
                            Text("Name").tag(false)
                        }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        Spacer()
                        TextField("Find desks or resources", text: $query).focused($finding)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 238)
                            .background {
                                Button("Find desks") { finding = true }.keyboardShortcut("f").hidden()
                            }
                        addButton.fixedSize()
                    }
                    if ordered.isEmpty {
                        VStack(spacing: 10) {
                            EmptyPanel("No desks found", symbol: "magnifyingglass", message: "Try a different name or resource.")
                                .frame(height: 90)
                            Button("Clear search") { query = "" }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
                    } else {
                        GeometryReader { area in
                            let gap: CGFloat = 16
                            let columns = min(3, max(1, Int((area.size.width + gap) / (330 + gap))))
                            let width = max(0, (area.size.width + gap) / CGFloat(columns) - gap)
                            let batches = Array(stride(from: 0, to: ordered.count, by: columns))
                            PageScroll {
                                LazyVStack(alignment: .leading, spacing: gap) {
                                    ForEach(batches, id: \.self) { i in
                                        HStack(alignment: .top, spacing: gap) {
                                            ForEach(ordered[i..<min(ordered.count, i + columns)]) { desk in
                                                card(desk).frame(width: width)
                                            }
                                        }.fixedSize(horizontal: false, vertical: true)
                                    }
                                }.padding(.bottom, 9)
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $reviewing) { DeskReviewSheet(DeskSession(model, desk: $0)) }
        .sheet(item: $editing) { input in
            DeskEditor(input) { _ in query = "" }
        }
        .onChange(of: model.location, initial: true) { _, location in
            guard location.page == .desks else { return }
            if location.section == .deskNew {
                editing = DeskDraft()
                model.location = Location(page: .desks)
            } else if let id = location.id {
                model.location = Location(page: .desks)
                if let desk = model.item(WorkDesk.self, id: id) { reviewing = desk }
                else { model.toast("This desk is no longer available") }
            }
        }
        .confirmationDialog("Delete this desk?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { value in
            Button("Delete desk", role: .destructive) {
                do { try model.changeDesk(value, nil, notice: "Desk deleted") }
                catch { model.reload(); model.report(error) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Files, linked records and dashboard layouts will stay in place.") }
    }

    private var addButton: some View {
        Button("New desk", systemImage: "plus") { editing = DeskDraft() }.keyboardShortcut("n", modifiers: [.option, .command])
    }

    private func card(_ desk: WorkDesk) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 11) {
                DeskGlyph(desk: desk)
                VStack(alignment: .leading, spacing: 4) {
                    Text(desk.title).font(.system(size: 16, weight: .semibold)).lineLimit(1).help(desk.title)
                    if let date = desk.lastOpened {
                        Text("Opened \(date.formatted(.relative(presentation: .named)))").font(.callout).foregroundStyle(.mutedInk)
                    } else {
                        Text("Ready to review").font(.callout).foregroundStyle(.mutedInk)
                    }
                }
                Spacer(minLength: 0)
                IconButton("Edit desk", "pencil") { editing = DeskDraft(original: desk) }
                Menu {
                    Button("Edit desk…", systemImage: "pencil") { editing = DeskDraft(original: desk) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(desk) }
                    Divider()
                    Button("Delete desk…", systemImage: "trash", role: .destructive) { deleting = desk }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(.mutedInk)
                }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden).accessibilityLabel("Desk options")
            }
            if !desk.intent.isEmpty {
                Text(desk.intent).font(.system(size: 13.5)).lineLimit(2).lineSpacing(2).help(desk.intent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let target = desk.start {
                    link(target.kind.label, symbol: target.kind.symbol, title: model.deskTitle(target))
                }
                if desk.layout != nil {
                    link("Layout", symbol: "square.grid.2x2", title: model.deskLayout(desk)?.name)
                }
                if !desk.resources.isEmpty {
                    TagFlow(gap: 6) {
                        ForEach(DeskResource.Kind.allCases, id: \.self) { kind in
                            let count = desk.count(kind)
                            if count > 0 {
                                let type = kind.rawValue + (count == 1 ? "" : "s")
                                InfoTag("\(count) \(type)", symbol: kind.symbol, color: desk.tint.color)
                            }
                        }
                    }.padding(.top, desk.layout != nil || desk.start != nil ? 3 : 0)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            Divider()
            HStack {
                if desk.discloseSummary {
                    InfoTag("Shared summary", symbol: "eye", color: .iris, dense: true)
                } else { Label("Private", systemImage: "lock").font(.callout).foregroundStyle(.mutedInk) }
                Spacer()
                Button("Review desk", systemImage: "arrow.up.forward.app") { reviewing = desk }
                    .controlSize(.regular).help("Choose what to open")
            }
        }.panel()
    }

    private func link(_ kind: String, symbol: String, title: String?) -> some View {
        HStack(spacing: 12) {
            Label(kind, systemImage: symbol).font(.callout).foregroundStyle(.mutedInk).frame(width: 93, alignment: .leading)
            Text(title ?? "Unavailable").foregroundStyle(title == nil ? Color.coral : .ink).lineLimit(1)
                .help(title ?? "Choose a new starting point or enable its module.")
        }
    }
    private func duplicate(_ desk: WorkDesk) {
        var copy = WorkDesk(title: String(desk.title.prefix(93)) + " copy", intent: desk.intent, tint: desk.tint,
                            start: desk.start, layout: desk.layout, resources: desk.resources)
        let known = Set(model.items(WorkDesk.self).map(\.title))
        if known.contains(copy.title) {
            var number = 2
            while known.contains(String(desk.title.prefix(82)) + " copy \(number)") { number += 1 }
            copy.title = String(desk.title.prefix(82)) + " copy \(number)"
        }
        do {
            try model.changeDesk(nil, copy, notice: "Desk duplicated privately")
            query = ""
        } catch { model.report(error) }
    }
}

struct DeskGlyph: View {
    let desk: WorkDesk
    var small = false
    var body: some View {
        let color = desk.tint.color
        let size: CGFloat = small ? 32 : 42
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(color.opacity(0.09))
            RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.29))
                .frame(width: size * 0.49, height: size * 0.41).offset(x: size * 0.082, y: -size * 0.085)
            RoundedRectangle(cornerRadius: 3).fill(color)
                .frame(width: size * 0.51, height: size * 0.43)
                .overlay {
                    Image(systemName: desk.start?.kind.symbol ?? desk.resources.first?.kind.symbol ?? "square.grid.2x2")
                        .font(.system(size: size * 0.26, weight: .semibold)).foregroundStyle(.paper)
                }.offset(x: -size * 0.056, y: size * 0.055)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}
