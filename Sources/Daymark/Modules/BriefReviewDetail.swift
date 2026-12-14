import DaymarkCore
import SwiftUI

struct BriefReviewDetail: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    @Environment(\.narrowPage) private var narrow
    let reading: BriefReading
    @State private var expanded = false

    private var scope: (filter: BriefFilter, anchor: UUID?) {
        if case .briefRows(let filter, let anchor) = model.location.section { return (filter, anchor) }
        return (.all, nil)
    }

    private var group: BriefReading.Group? {
        guard let anchor = scope.anchor else { return nil }
        return reading.group(containing: anchor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbar
            PageScroll {
                VStack(alignment: .leading, spacing: 13) {
                    heading
                    if reading.text == nil {
                        BriefSourceNotice(reading: reading)
                    }
                    if let grant = model.briefGrant, grant.brief == reading.id {
                        BriefGrantBanner(grant: grant)
                    }
                    if scope.anchor != nil && group == nil {
                        BriefUnavailable(title: "The delivery changed", action: "Show all requirements") { model.showBrief(reading.id) }
                            .frame(height: 132)
                    } else {
                        list
                    }
                }.padding(.vertical, 2)
            }.id(model.location.section.briefIdentity)
        }
    }

    private var toolbar: some View {
        ModuleToolbar {
            Button("Briefs", systemImage: "chevron.left") { model.showBrief() }.buttonStyle(.plain)
            Spacer(minLength: 1)
            Button("Edit draft", systemImage: "square.and.pencil") { desk.open(.draft, reading: reading) }
            Button("Outside brief", systemImage: "text.magnifyingglass") {
                model.go(.briefReview, id: reading.id, section: .briefOutside)
            }.disabled(reading.text == nil)
                .help("Review text outside linked passages for unexpected promises")
            Menu {
                Button("Rename brief", systemImage: "pencil") { desk.open(.rename, reading: reading) }
                Button("Versions", systemImage: "clock.arrow.circlepath") { desk.open(.versions, reading: reading) }
                if let source = reading.review.draft.source, reading.text != nil {
                    Button("Open in Writing room", systemImage: "text.book.closed") {
                        model.go(.writing, id: source.manuscript, section: .writingSection(source.section))
                    }
                }
                Divider()
                Button("Share counts…", systemImage: "person.2") { desk.open(.sharing, reading: reading) }
                    .disabled(reading.text == nil || !model.briefPolicy.canShare)
                Divider()
                Button("Delete brief…", systemImage: "trash", role: .destructive) { desk.open(.remove(nil), reading: reading) }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 24, height: 26)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Brief options").help("Versions, count access and other actions")
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: reading.review.title)
                    .font(.system(size: 19, weight: .semibold)).lineLimit(2).help(reading.review.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                InfoTag("Draft \(reading.review.draftNumber)", symbol: "doc.text", color: .writingInk)
            }
            if case .linked(let book, let section) = reading.status {
                TagFlow {
                    InfoTag(book, symbol: "text.book.closed", color: .writingInk)
                    InfoTag(section, color: .mutedInk)
                }
            }
            if reading.groups.count > 1 || reading.groups.first?.name.isEmpty == false {
                deliveries
            }
            BriefMetrics(counts: group?.counts ?? reading.counts, selected: scope.filter) {
                model.showBrief(reading.id, filter: $0, group: scope.anchor)
            }
            HStack {
                Text("Linked includes checked requirements.").font(.callout).foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                Button {
                    model.showBrief(reading.id, filter: .awaiting, group: scope.anchor)
                } label: {
                    HStack(spacing: 6) {
                        Text("Ready to check")
                        Text((group?.counts ?? reading.counts).awaiting.formatted()).monospacedDigit()
                    }
                }.buttonStyle(.link).font(.callout)
            }
        }
    }

    private var deliveries: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption)
                            .frame(width: 10)
                        Text(verbatim: group.map { $0.name.isEmpty ? "General" : $0.name } ?? "All deliveries")
                            .lineLimit(1).fontWeight(.medium)
                        if group == nil { InfoTag(reading.groups.count.formatted(), color: .mutedInk, dense: true) }
                    }
                }.buttonStyle(.plain)
                Spacer(minLength: 2)
                if group != nil {
                    Button("Clear delivery") { model.showBrief(reading.id, filter: scope.filter) }
                }
            }
            if expanded {
                BriefColumns(delivery: nil, dense: narrow, withinBrief: true)
                ForEach(BriefDelivery.groups(reading)) { delivery in
                    Divider()
                    BriefColumns(delivery: delivery, dense: narrow, withinBrief: true)
                }
            }
        }.panel(padding: 12)
        .onChange(of: model.location.section) { expanded = false }
    }

    private var list: some View {
        let rows = reading.filtered(scope.filter, group: group?.id)
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text(scope.filter == .all ? "Requirements" : scope.filter.label).font(.headline)
                InfoTag(rows.count.formatted(), color: .mutedInk, dense: true)
                if scope.filter != .all {
                    Button("Show all") { model.showBrief(reading.id, group: scope.anchor) }.buttonStyle(.link)
                }
                Spacer(minLength: 0)
                Button("Add requirements", systemImage: "plus") { desk.open(.add, reading: reading) }
                    .buttonStyle(.borderedProminent)
            }
            if rows.isEmpty {
                BriefNotice("No requirements in this view. Choose another count or add a new requirement.")
                    .padding(.vertical, 10)
            } else {
                LazyVStack(alignment: .leading, spacing: 11) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider() }
                        BriefListRow(reading: reading, row: row)
                    }
                }.panel()
            }
        }
    }
}

private extension PageSection {
    var briefIdentity: String {
        if case .briefRows(let filter, let id) = self { return filter.rawValue + (id?.uuidString ?? "") }
        return ""
    }
}

struct BriefListRow: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    let row: BriefReading.Row
    var options = true

    private var item: BriefRequirement { row.requirement }

    var body: some View {
        HStack(spacing: 9) {
            Button { model.selectRequirement(row.id, in: reading.id) } label: {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: item.text).fontWeight(.medium).lineLimit(3).help(item.text)
                            .multilineTextAlignment(.leading)
                        if let link = row.passage, let quote = reading.quote(link) {
                            Text(verbatim: quote).font(.callout).foregroundStyle(.mutedInk)
                                .lineLimit(2).multilineTextAlignment(.leading).help(quote)
                        }
                        if hasTags { tags }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    InfoTag(row.verdict.label, symbol: row.verdict.icon, color: row.verdict.color)
                        .frame(width: 94, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 11)
                }
                .frame(minHeight: 38).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if options { menu }
        }
    }

    private var hasTags: Bool {
        !item.deliverable.isEmpty || item.change != nil || row.needsNote || item.question != nil
    }

    private var tags: some View {
        TagFlow {
            if !item.deliverable.isEmpty { InfoTag(item.deliverable, color: .writingInk, dense: true) }
            if let change = item.change { InfoTag(change.label, color: .mutedInk, dense: true) }
            if row.shared { InfoTag("Shared passage", color: .amber, dense: true) }
            if row.passage?.copied == true { InfoTag("Copies request", color: .amber, dense: true) }
            if row.passage?.repeated == true { InfoTag("Repeated text", color: .amber, dense: true) }
            if item.question != nil { InfoTag("Question", symbol: "bubble.left", color: .brand, dense: true) }
        }
    }

    private var menu: some View {
        Menu {
            Button("Edit requirement", systemImage: "pencil") { desk.open(.edit(row.id), reading: reading) }
            Button(item.question == nil ? "Draft a question" : "Edit question", systemImage: "bubble.left") {
                desk.open(.question(row.id), reading: reading)
            }
            Divider()
            if let position = reading.rows.firstIndex(where: { $0.id == row.id }) {
                Button("Move earlier", systemImage: "arrow.up") {
                    model.applyBriefChange(reading, .move(row.id, to: position - 1))
                }.disabled(position == 0)
                Button("Move later", systemImage: "arrow.down") {
                    model.applyBriefChange(reading, .move(row.id, to: position + 1))
                }.disabled(position + 1 == reading.rows.count)
            }
            Divider()
            Button("Remove requirement…", systemImage: "trash", role: .destructive) {
                desk.open(.remove(row.id), reading: reading)
            }.disabled(reading.rows.count == 1)
        } label: {
            Image(systemName: "ellipsis").frame(width: 23, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Requirement options for \(item.text)")
    }
}

struct BriefSourceNotice: View {
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BriefNotice(reading.status == .changed
                        ? "The manuscript changed. Review the latest section before linking passages again."
                        : "The source is unavailable. Linked passages and checks stay hidden until you can open this exact version.",
                        symbol: "exclamationmark.circle", color: .amber)
            Button("Choose a draft") { desk.open(.draft, reading: reading) }
        }.panel(padding: 14)
    }
}
