import DaymarkCore
import SwiftUI

struct BriefReviewLibrary: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let shelf: BriefShelf
    @State private var search = ""

    private var filter: BriefFilter {
        if case .briefRows(let value, _) = model.location.section { return value }
        return .all
    }

    var body: some View {
        if shelf.items.isEmpty {
            welcome
        } else {
            VStack(alignment: .leading, spacing: 13) {
                ModuleToolbar {
                    Text("Briefs").font(.title3.weight(.semibold))
                    InfoTag(shelf.items.count.formatted(), color: .writingInk)
                    Spacer(minLength: 4)
                    if filter == .all {
                        TextField("Find a brief", text: $search).textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 210).accessibilityLabel("Find a brief by title")
                    } else {
                        Button("All briefs") { model.showBrief() }
                    }
                    Button("New brief", systemImage: "plus") { desk.open(.draft) }
                        .buttonStyle(.borderedProminent)
                }
                BriefMetrics(counts: shelf.counts, selected: filter) { value in
                    search = ""
                    model.showBrief(filter: value)
                }
                if let grant = model.briefGrant {
                    BriefGrantBanner(grant: grant)
                }
                PageScroll {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if filter == .all { allBriefs }
                        else { filtered }
                    }.padding(.vertical, 2)
                }.id(filter)
            }
            .onChange(of: filter) { search = "" }
        }
    }

    private var welcome: some View {
        PageScroll {
            VStack(alignment: .center, spacing: 19) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16).fill(Color.writingInk.opacity(0.09))
                    Image(systemName: "checklist.checked").font(.system(size: 30)).foregroundStyle(.writingInk)
                }.frame(width: 62, height: 62)
                VStack(spacing: 7) {
                    Text("What did the editor ask for?").font(.system(size: 20, weight: .semibold))
                    Text("Paste the requirements and a draft. Link each one to its exact wording, then look for anything the draft promised on its own.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 369)
                }.multilineTextAlignment(.center)
                Button("New brief", systemImage: "plus") { desk.open(.draft) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                Label("Your text stays on this Mac.", systemImage: "lock").foregroundStyle(.mutedInk).font(.callout)
            }
            .frame(maxWidth: .infinity, minHeight: 305)
            .panel().padding(.top, 2)
        }
    }

    @ViewBuilder private var allBriefs: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = shelf.items.filter { query.isEmpty || $0.review.title.localizedCaseInsensitiveContains(query) }
        if shown.isEmpty {
            BriefUnavailable(title: "No matching brief", action: "Clear search") { search = "" }
                .frame(minHeight: 155)
        } else {
            BriefNotice(query.isEmpty ? "Linked includes checked requirements. Select a count to open those rows." :
                            "The totals above include every brief. Search filters the titles below.")
            VStack(alignment: .leading, spacing: 10) {
                BriefColumns(delivery: nil)
                ForEach(shown) { reading in
                    Divider()
                    BriefColumns(delivery: BriefDelivery(reading: reading))
                    if reading.text == nil {
                        InfoTag("Draft unavailable", symbol: "link.badge.plus", color: .amber, dense: true)
                    }
                }
            }.panel()
        }
    }

    @ViewBuilder private var filtered: some View {
        HStack {
            Text(filter == .awaiting ? filter.label : "\(filter.label) requirements").font(.headline)
            Spacer()
            InfoTag(shelf.counts[filter].formatted(), color: filter.color)
        }
        if shelf.counts[filter] == 0 {
            BriefUnavailable(title: "No requirements in this view", action: "Show briefs") { model.showBrief() }
                .frame(minHeight: 155)
        } else {
            ForEach(shelf.items.filter { $0.counts[filter] > 0 }) { reading in
                VStack(alignment: .leading, spacing: 10) {
                    Button { model.showBrief(reading.id, filter: filter) } label: {
                        HStack(spacing: 8) {
                            Text(verbatim: reading.review.title).font(.headline).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(reading.counts[filter].formatted()).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    ForEach(reading.filtered(filter)) { row in
                        Divider()
                        BriefListRow(reading: reading, row: row, options: false)
                    }
                }.panel()
            }
        }
    }
}

struct BriefGrantBanner: View {
    @EnvironmentObject private var model: Workspace
    let grant: BriefAccess
    @State private var live = false

    var body: some View {
        HStack(spacing: 14) {
            BriefNotice(description, symbol: "clock.badge.checkmark", color: .writingInk)
            Button("Revoke") {
                do {
                    try model.briefService.revoke(grant)
                    model.reload()
                    model.toast("Count access removed")
                } catch {
                    model.reload()
                    model.report(error)
                }
            }
        }.panel(padding: 12)
        .task(id: "\(grant.revision)-\(model.revision)-\(model.now)") {
            let url = model.db.url
            let active = await Task.detached(priority: .utility) {
                (try? BriefReviewService(database: Database(url: url)).sharedCounts()) != nil
            }.value
            if !Task.isCancelled { live = active }
        }
    }

    private var description: String {
        let time = grant.ends.formatted(date: .omitted, time: .shortened)
        guard let sheet = model.item(BriefReview.self, id: grant.brief) else { return "A previous count permission is saved." }
        if model.now >= grant.ends { return "Count access for \(sheet.title) has expired." }
        if !live { return "Previous permission for \(sheet.title). Revoke to remove this grant." }
        return "Count access for \(sheet.title) ends at \(time) or sooner if the draft or settings change."
    }
}
