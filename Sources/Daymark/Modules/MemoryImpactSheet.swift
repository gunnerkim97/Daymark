import SwiftUI
import DaymarkCore

/// Review retained agent sessions in bounded pages. Current content is
/// loaded only for the selected session and discarded on a workspace change.
struct MemoryImpactSheet: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    let claim: String?
    @State private var page: MemoryImpactPage?
    @State private var loaded: String?
    @State private var cursor = [UUID]()
    @State private var refresh = UUID()
    @State private var selected: MemoryImpact?
    @State private var check: MemoryReceiptCheck?
    @State private var evidence: MemoryFact?
    @State private var error: String?
    @State private var saving = false
    @State private var pending = false
    @State private var notice: String?

    private var key: String {
        "\(desk.project?.uuidString ?? "all")/\(shelf.revision)/\(model.revision)/\(cursor.last?.uuidString ?? "")/\(refresh)"
    }
    private var current: MemoryImpactPage? { loaded == key ? page : nil }
    private var heading: String {
        if selected != nil { return "Check a session" }
        return claim == nil ? "Session review" : "Sessions with this claim"
    }

    var body: some View {
        MemorySheetFrame(heading, busy: saving, error: error) {
            if let current {
                if let selected {
                    if let check {
                        detail(selected, check)
                    } else if error == nil {
                        ProgressView("Checking changes").frame(maxWidth: .infinity, minHeight: 120)
                    }
                } else {
                    list(current)
                }
            } else if error == nil {
                ProgressView("Checking earlier briefings").frame(maxWidth: .infinity, minHeight: 140)
            }
        } actions: {
            if selected != nil {
                Button("Sessions", systemImage: "chevron.left") { selected = nil; check = nil; error = nil }
                Spacer()
            } else if let current {
                Button("Newer") { if !cursor.isEmpty { cursor.removeLast(); notice = nil } }.disabled(cursor.isEmpty)
                Button("Older") { if let next = current.next { cursor.append(next); notice = nil } }
                    .disabled(current.next == nil)
                Text("Page \(cursor.count + 1)").monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
                Spacer()
            }
            if let selected, check != nil, current != nil, !selected.changes.isEmpty {
                Button(selected.reviewed ? "Reopen review" : "Mark reviewed") { mark(selected) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Newest", systemImage: "arrow.clockwise") {
                    cursor = []
                    refresh = UUID()
                    notice = nil
                }
            }
        }
        .task(id: key) { await load() }
        .task(id: selected?.id) {
            if let selected { await open(selected) }
        }
        .task(id: page?.transition) {
            guard let transition = page?.transition else { return }
            do {
                while transition > Date() {
                    try await Task.sleep(for: .seconds(min(300, max(0.05, transition.timeIntervalSinceNow))))
                }
                try Task.checkCancellation()
                if !saving { refresh = UUID() }
            } catch {}
        }
        .sheet(item: $evidence) { item in
            MemoryInspector(id: item.id).frame(width: 536, height: 485)
                .environmentObject(model).environmentObject(desk).environmentObject(shelf)
        }
    }

    @ViewBuilder private func list(_ batch: MemoryImpactPage) -> some View {
        if let notice {
            Label(notice, systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.tide)
        }
        Text("A session records what Daymark prepared. It cannot tell you whether an agent read or used it.")
            .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
        if claim != nil {
            Text("Matches show the original position of this claim. The change count covers the whole briefing.")
                .foregroundStyle(.memoryInk).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        if batch.items.isEmpty {
            EmptyPanel("No matching sessions", symbol: "doc.text.magnifyingglass",
                       message: "Only retained session briefings in this scope appear here. Ordinary searches stay in agent history.")
        } else {
            HStack(spacing: 10) {
                Text("On this page").font(.headline)
                Spacer()
                Toggle("Needs review (\(batch.pending))", isOn: $pending).toggleStyle(.checkbox)
            }
            let rows = batch.items.filter { !pending || $0.needsReview }
            if rows.isEmpty {
                Text("No pending reviews on this page.").foregroundStyle(.mutedInk)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 9) {
                        Text("Prepared")
                        Spacer(minLength: 1)
                        Text("Claims").frame(width: 50, alignment: .trailing)
                        Text("Changed").frame(width: 59, alignment: .trailing)
                        Text("Status").frame(width: 92, alignment: .leading)
                        Color.clear.frame(width: 13, height: 1)
                    }.font(.caption.weight(.medium)).foregroundStyle(.mutedInk).padding(.bottom, 6)
                    ForEach(rows) { item in
                        Divider()
                        Button { check = nil; selected = item; error = nil; notice = nil } label: {
                            row(item)
                        }.buttonStyle(.plain)
                    }
                }.panel()
            }
        }
    }

    private func row(_ item: MemoryImpact) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.date, format: .dateTime.month().day().hour().minute().second())
                    .lineLimit(1).fontWeight(.medium).monospacedDigit()
                if let position = item.positions.first {
                    Text("Here at #\(position)").foregroundStyle(.memoryInk).font(.caption).monospacedDigit()
                } else {
                    Text(verbatim: String(item.id.uuidString.prefix(8))).font(.caption.monospaced())
                        .foregroundStyle(.mutedInk)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(item.selected.formatted()).monospacedDigit().frame(width: 50, alignment: .trailing)
            Text(item.changes.count.formatted()).monospacedDigit().fontWeight(.medium)
                .frame(width: 59, alignment: .trailing)
            Group {
                if item.reviewed { InfoTag("Reviewed", color: .tide, dense: true) }
                else if item.changes.isEmpty { InfoTag("Current", color: .mutedInk, dense: true) }
                else if item.conflicts > 0 { InfoTag("Disputed", color: .coral, dense: true) }
                else if item.unavailable > 0 { InfoTag("Unavailable", color: .amber, dense: true) }
                else { InfoTag("Changed", color: .memoryInk, dense: true) }
            }.frame(width: 92, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 13)
        }.padding(.vertical, 10).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Review current evidence for all changed lines in this session")
    }

    @ViewBuilder private func detail(_ item: MemoryImpact, _ value: MemoryReceiptCheck) -> some View {
        HStack {
            Text(item.date, format: .dateTime.year().month().day().hour().minute().second()).font(.headline)
            Spacer()
            Text(verbatim: String(item.id.uuidString.prefix(8))).font(.callout.monospaced()).foregroundStyle(.mutedInk)
        }
        if !item.changes.isEmpty {
            Label("A review covers these changes only. If the evidence changes again, check it again. No update is sent.",
                  systemImage: "person.crop.circle.badge.checkmark")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
        MemoryReceiptChanges(check: value) { evidence = $0 }
        if !value.remaining.facts.isEmpty {
            DisclosureGroup("Unchanged evidence") {
                ForEach(value.remaining.facts) { fact in
                    MemoryClaimRow(fact: fact) { evidence = fact }
                }
            }
        }
    }

    private func load() async {
        let identity = key, scope = desk.project, id = claim, after = cursor.last
        page = nil
        error = nil
        selected = nil
        check = nil
        evidence = nil
        do {
            let value = try await model.memoryJob {
                try $0.affectedSessions(factID: id, project: scope, after: after)
            }
            guard !Task.isCancelled, identity == key else { return }
            loaded = identity
            page = value
        } catch {
            if !Task.isCancelled, identity == key { self.error = error.localizedDescription }
        }
    }

    private func open(_ item: MemoryImpact) async {
        let identity = key
        do {
            let value = try await model.memoryJob { try $0.impactDetail(item) }
            guard identity == key, !Task.isCancelled, selected?.id == item.id else { return }
            check = value
        } catch {
            if identity == key && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func mark(_ item: MemoryImpact) {
        guard !saving, current != nil, check != nil else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.memoryJob { try $0.reviewImpact(item, reviewed: !item.reviewed) }
                notice = item.reviewed ? "Review reopened." : "Reviewed on this Mac."
                refresh = UUID()
            } catch {
                check = nil
                self.error = error.localizedDescription
            }
        }
    }
}
