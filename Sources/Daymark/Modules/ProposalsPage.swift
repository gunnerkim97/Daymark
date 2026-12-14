import DaymarkCore
import SwiftUI

struct ProposalsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var selected: UUID?
    @State private var showHistory = false
    @State private var search = ""
    @State private var importing = false
    @State private var preparing = false
    @State private var showingGuide = false
    @State private var confirmation: ProposalDecision?

    var body: some View {
        let items = ChangeProposal.sorted(model.items(ChangeProposal.self))
        let pending = items.filter { $0.state == .pending }
        let current = showHistory ? items.filter { $0.state != .pending } : pending
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = text.isEmpty ? current : current.filter { value in
            guard value.missingModule(in: model) == nil else { return false }
            return value.title.localizedStandardContains(text) || value.author.localizedStandardContains(text)
                || value.rows.contains { $0.title.localizedStandardContains(text) }
        }
        let chosen = matching.first { $0.id == selected } ?? matching.first
        GeometryReader { geometry in
            let width = geometry.size.width
            let narrow = width < 794
            VStack(alignment: .leading, spacing: 13) {
                toolbar(pending: pending.count, narrow: width < 660, allowSearch: current.count > 0)
                if let chosen {
                    if narrow {
                        chooser(matching, current: chosen)
                        detail(chosen)
                    } else {
                        HStack(alignment: .top, spacing: 16) {
                            list(matching, current: chosen)
                                .frame(width: max(231, min(303, floor(width * 0.289))))
                            detail(chosen)
                        }
                    }
                } else {
                    empty(searching: !text.isEmpty)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: model.location, initial: true) { _, location in
            guard location.page == .proposals else { return }
            selected = location.id
            search = ""
            if let item = items.first(where: { $0.id == location.id }) { showHistory = item.state != .pending }
            else { showHistory = false }
        }
        // Keep the record under review stable if another submission arrives.
        .onChange(of: chosen?.id, initial: true) { _, id in
            if selected == nil { selected = id }
        }
        .sheet(isPresented: $importing) {
            ProposalImportSheet { item in
                select(item)
                model.toast(item.state == .pending ? "Draft ready for review" : "Opened the existing decision")
            }
        }
        .sheet(isPresented: $preparing) { ProposalRequestSheet() }
        .sheet(isPresented: $showingGuide) { ProposalGuide() }
        .sheet(item: $confirmation) { request in
            ProposalDecisionSheet(request: request) { item in
                if let item { select(item) }
                else { selected = nil }
            }
        }
    }

    private func select(_ item: ChangeProposal) {
        search = ""
        selected = item.id
        showHistory = item.state != .pending
    }

    private func toolbar(pending: Int, narrow: Bool, allowSearch: Bool) -> some View {
        ModuleToolbar {
            Picker("Proposal queue", selection: Binding(get: { showHistory }, set: { state in
                showHistory = state
                selected = nil
                search = ""
            })) {
                Text("Pending  \(pending)").tag(false)
                Text("History").tag(true)
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
            if allowSearch || !search.isEmpty {
                TextField("Find a proposal", text: $search).textFieldStyle(.roundedBorder)
                    .frame(minWidth: 92, maxWidth: 245).accessibilityLabel("Search by title or submitter")
            }
            Spacer(minLength: 0)
            IconButton("About proposals", "questionmark.circle") { showingGuide = true }
            if narrow {
                Menu("Add") {
                    Button("Prepare request…", systemImage: "square.and.pencil") { preparing = true }
                    Button("Paste proposal…", systemImage: "doc.on.clipboard") { importing = true }
                }.fixedSize().accessibilityLabel("Add a proposal")
            } else {
                Button("Prepare request…", systemImage: "square.and.pencil") { preparing = true }
                    .fixedSize().help("Choose sources and preview a prompt for an agent")
                Button("Paste proposal…", systemImage: "doc.on.clipboard") { importing = true }
                    .fixedSize().help("Review a JSON draft without running an agent")
            }
        }
    }

    private func list(_ items: [ChangeProposal], current: ChangeProposal) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { item in
                        ProposalListCard(value: item, selected: item.id == current.id) { selected = item.id }
                            .id(item.id)
                    }
                }.padding(1)
            }
            .onChange(of: current.id, initial: true) { _, id in proxy.scrollTo(id) }
        }
    }

    private func chooser(_ items: [ChangeProposal], current: ChangeProposal) -> some View {
        let index = items.firstIndex { $0.id == current.id } ?? 0
        return HStack(spacing: 9) {
            Menu {
                ForEach(items) { item in
                    Button {
                        selected = item.id
                    } label: {
                        let title = item.missingModule(in: model) == nil ? item.title : "Module off"
                        Text(verbatim: title)
                    }
                }
            } label: {
                Text(showHistory ? "Decisions" : "Review queue").lineLimit(1)
            }.fixedSize().accessibilityLabel("Choose proposal")
            Spacer()
            Text("\(index + 1) of \(items.count)").monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
            Button { if index > 0 { selected = items[index - 1].id } } label: { Image(systemName: "chevron.left") }
                .disabled(index == 0).accessibilityLabel("Previous proposal")
            Button { if index + 1 < items.count { selected = items[index + 1].id } } label: { Image(systemName: "chevron.right") }
                .disabled(index + 1 >= items.count).accessibilityLabel("Next proposal")
        }
    }

    @ViewBuilder private func detail(_ item: ChangeProposal) -> some View {
        if let missing = item.missingModule(in: model) {
            VStack(spacing: 14) {
                EmptyPanel("This proposal uses \(missing.title)", symbol: "eye.slash",
                           message: "Turn the module on to review its details. The proposal stays saved.")
                    .frame(height: 135)
                Button("Open Modules") { model.go(.settings, section: .modules) }
            }.frame(maxWidth: .infinity).padding(.vertical, 20).panel()
        } else {
            ProposalInspector(value: item) { decision in confirmation = decision }
                .id(item.id)
        }
    }

    private func empty(searching: Bool) -> some View {
        VStack(spacing: 19) {
            Image(systemName: searching ? "magnifyingglass" : showHistory ? "clock" : "doc.text.magnifyingglass")
                .font(.system(size: 28)).foregroundStyle(.iris).frame(width: 58, height: 58)
                .background(.iris.opacity(0.09), in: RoundedRectangle(cornerRadius: 17))
            VStack(spacing: 8) {
                Text(searching ? "No matching proposals" : showHistory ? "No decisions yet" : "Review before anything changes")
                    .font(.system(size: 18, weight: .semibold))
                let copy = searching ? "Try a title, a change or the name supplied by the sender."
                    : showHistory ? "Approved and declined proposals appear here. Reopen a receipt to check exactly what changed."
                    : "Ask an agent for a draft or paste one here. Compare changes, choose what to keep and approve them together."
                Text(copy).font(.body).foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                    .frame(maxWidth: 375).fixedSize(horizontal: false, vertical: true)
            }
            if searching { Button("Clear search") { search = "" } }
            else if showHistory { Button("See pending proposals") { showHistory = false } }
            else {
                HStack(spacing: 10) {
                    Button("Prepare request…") { preparing = true }
                    Button("Try a draft…", systemImage: "doc.on.clipboard") { importing = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 29).panel()
    }
}

private struct ProposalListCard: View {
    @EnvironmentObject private var model: Workspace
    let value: ChangeProposal
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        let visible = value.missingModule(in: model) == nil
        let title = visible ? value.title : "Module off"
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(verbatim: title).font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(selected ? Color.brand : .mutedInk).font(.caption)
                }
                if visible {
                    HStack {
                        Text(verbatim: value.author).font(.callout).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 3)
                        Text((value.decidedAt ?? value.createdAt).formatted(.relative(presentation: .numeric,
                                                                                      unitsStyle: .abbreviated)))
                            .font(.caption).fixedSize()
                    }.foregroundStyle(.mutedInk)
                    if value.state == .pending { ProposalCounts(rows: value.rows) }
                    else { InfoTag(value.statusText, color: value.state.color, dense: true) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(selected ? Color.brand.opacity(0.075) : hovering ? .wash : .paper,
                            in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Color.brand.opacity(0.62) : .line,
                                                                        lineWidth: selected ? 1.2 : 0.8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).onHover { hovering = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
