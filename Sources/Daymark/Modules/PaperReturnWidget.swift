import DaymarkCore
import SwiftUI

struct PaperReturnWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var history = false

    var body: some View {
        let shelf = PaperShelf(model.paperPages)
        let empty = history ? shelf.completed.isEmpty : shelf.waiting.isEmpty
        let count = history ? shelf.totals.confirmedTasks : shelf.totals.waitingPages
        let title = history ? "Tasks confirmed" : "Waiting pages"
        let symbol = history ? "checkmark.rectangle.stack" : "doc.viewfinder"
        if !model.canUsePaper {
            GlanceRecord("Turn on Tasks", detail: "Open Settings", symbol: "checklist", color: .tide) {
                model.go(.settings)
            }
        } else if glance {
            if empty {
                GlanceRecord(history ? "View pages" : "New checklist", detail: history ? "No confirmations" : "Choose tasks",
                             symbol: symbol, color: .tide) { start() }
            } else {
                GlanceLabel(title, value: count.formatted(), symbol: symbol, color: .tide) { filter() }
            }
        } else if empty {
            prompt
        } else {
            GeometryReader { area in
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 8) {
                        Button { filter() } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Text(count.formatted()).monospacedDigit().font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(.tide).lineLimit(1).minimumScaleFactor(0.7)
                                Text(title).font(.callout).foregroundStyle(.mutedInk)
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(count.formatted())
                        if !history {
                            IconButton("New checklist", "plus") { start() }
                        }
                    }
                    if history { receipts(shelf, width: area.size.width) }
                    else { waiting(shelf, width: area.size.width) }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private func filter() { model.go(.paperReturn, section: history ? .paperConfirmed : .paperPending) }

    private func start() {
        if history { model.go(.paperReturn) }
        else { model.go(.paperReturn, date: model.now, section: .newPaper) }
    }

    private var prompt: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: history ? "checkmark.rectangle.stack" : "doc.viewfinder")
                .font(.system(size: 24)).foregroundStyle(.tide)
            Text(history ? "No confirmations yet" : "A checklist for the road").font(.headline)
            Text(history ? "Review the marks on a scan to record completed tasks." :
                    "Print up to twelve tasks. Bring a scan back to check your work.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Button(history ? "Show pages" : "Choose tasks") { start() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func waiting(_ shelf: PaperShelf, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(shelf.waiting.prefix(3)) { page in
                Divider()
                Button { model.openPaper(page.id) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "doc").foregroundStyle(.mutedInk).frame(width: 16)
                        stamp(page, when: page.day, width: width)
                        if width >= 420 { meter(page) }
                        Text("\(page.confirmed.count) of \(page.slots.count)").monospacedDigit()
                            .font(.callout.weight(.medium)).frame(width: 60, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 12)
                    }.frame(height: 46).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Page \(page.label) for \(page.day.formatted(date: .abbreviated, time: .omitted))")
                    .accessibilityValue("\(page.confirmed.count) of \(page.slots.count) tasks confirmed")
            }
        }
    }

    private func meter(_ page: PaperChecklist) -> some View {
        let done = page.confirmed
        return HStack(spacing: 3) {
            ForEach(page.slots) { slot in
                RoundedRectangle(cornerRadius: 2).fill(done.contains(slot.id) ? Color.tide : Color.mutedInk.opacity(0.18))
                    .frame(width: 8, height: 12)
            }
        }.frame(width: 129, alignment: .trailing).accessibilityHidden(true)
    }

    private func receipts(_ shelf: PaperShelf, width: CGFloat) -> some View {
        let values = shelf.completed.flatMap { page in
            page.batches.filter { $0.undone == nil }.map { (page: page, batch: $0) }
        }.sorted { $0.batch.submitted > $1.batch.submitted }
        return VStack(spacing: 0) {
            ForEach(values.prefix(3), id: \.batch.id) { item in
                Divider()
                Button { model.openPaper(item.page.id, batch: item.batch.id) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tide).frame(width: 16)
                        stamp(item.page, when: item.batch.completed, width: width)
                        if width >= 420 {
                            Text(item.batch.completed.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                                .font(.callout).foregroundStyle(.mutedInk).frame(width: 129, alignment: .trailing)
                        }
                        let value = item.batch.changes.count
                        Text(value == 1 ? "1 task" : "\(value) tasks").monospacedDigit()
                            .font(.callout.weight(.medium)).frame(width: 60, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 12)
                    }.frame(height: 46).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func stamp(_ page: PaperChecklist, when date: Date, width: CGFloat) -> some View {
        let code = Text(page.label).font(.system(.caption, design: .monospaced)).foregroundStyle(.mutedInk)
        if width >= 420 {
            Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.body.weight(.medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            code.frame(width: 73, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.body.weight(.medium)).lineLimit(1)
                code
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
