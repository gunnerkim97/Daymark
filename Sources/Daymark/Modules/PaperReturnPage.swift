import AppKit
import DaymarkCore
import SwiftUI

enum PaperReturnSheet: Identifiable {
    case prepare(Date)
    case preview(PaperReturnProof)
    case read(URL, UUID?)
    case sharing
    case removal(PaperReturnReview)
    case revert(PaperReturnReview, PaperChecklist.Batch)
    var id: String {
        switch self {
        case .prepare: "prepare"
        case .preview: "preview"
        case .read: "read"
        case .sharing: "sharing"
        case .removal: "removal"
        case .revert: "revert"
        }
    }
}

extension Workspace {
    var paperService: PaperReturnService { PaperReturnService(database: db) }

    var canUsePaper: Bool { enabled(.paperReturn) && enabled(.tasks) }

    var paperPolicy: PaperReturnPolicy {
        PaperReturnPolicy(disabled: Set(prefs.disabled.map(\.rawValue)),
                          exclusions: items(MemoryPolicy.self).first?.exclusions ?? [])
    }

    var paperAccess: PaperReturnAccess? { items(PaperReturnAccess.self).first }

    var paperPages: [PaperChecklist] {
        guard canUsePaper else { return [] }
        return items(PaperChecklist.self).sorted { a, b in
            if a.issued != b.issued { return a.issued > b.issued }
            return a.id.uuidString < b.id.uuidString
        }
    }

    func openPaper(_ id: UUID, batch: UUID? = nil) {
        guard canUsePaper else { return }
        go(.paperReturn, id: id, section: batch.map { .paperBatch($0) } ?? .main)
    }
}

struct PaperShelf {
    let pages: [PaperChecklist]
    let waiting: [PaperChecklist]
    let completed: [PaperChecklist]
    let totals: PaperReturnTotals

    init(_ source: [PaperChecklist]) {
        pages = source
        waiting = source.filter(\.waiting)
        completed = source.filter { !$0.confirmed.isEmpty }.sorted { $0.lastChange > $1.lastChange }
        totals = PaperReturnTotals(source)
    }
}

struct PaperReturnPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var sheet: PaperReturnSheet?
    @State private var over = false

    var body: some View {
        Group {
            if !model.canUsePaper {
                VStack(spacing: 13) {
                    EmptyPanel("Turn on Tasks", symbol: "checklist",
                               message: "This checklist uses your saved tasks. Your existing pages will be here when you turn Tasks back on.")
                        .frame(maxHeight: 130)
                    Button("Open Settings") { model.go(.settings) }
                    if model.paperAccess?.shareTotals == true {
                        Button("Stop sharing totals") { stopSharing() }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let id = model.selection {
                PaperReturnDetail(id: id, form: present, scan: chooseFile).id(id)
            } else {
                PaperReturnBrowser(shelf: PaperShelf(model.paperPages), form: present, scan: chooseFile)
            }
        }
        .overlay {
            if over {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.brand, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Color.brand.opacity(0.07)).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.isPreview, model.canUsePaper, sheet == nil, urls.count == 1,
                  let file = urls.first, file.isFileURL else { return false }
            present(.read(file, model.selection))
            return true
        } isTargeted: { over = $0 && model.canUsePaper }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            guard visit.location.page == .paperReturn, model.canUsePaper else { return }
            if visit.location.section == .newPaper {
                model.location.section = .main
                present(.prepare(visit.location.date ?? model.now))
            }
        }
        .onChange(of: model.prefs.disabled) { _, _ in sheet = nil }
        .sheet(item: $sheet) { item in
            switch item {
            case .prepare(let day): PaperReturnComposer(day: day)
            case .preview(let proof): PaperReturnComposer(proof: proof)
            case .read(let file, let expected): PaperReturnImport(file: file, expected: expected)
            case .sharing: PaperReturnSharing()
            case .removal(let review): PaperReturnRemoval(review: review)
            case .revert(let review, let batch): PaperReturnRevert(review: review, batch: batch)
            }
        }
    }

    private func chooseFile() {
        guard model.canUsePaper, !model.isPreview else { return }
        let chooser = NSOpenPanel()
        chooser.title = "Read one checklist"
        chooser.message = "Use a full-page image or single-page PDF. Daymark checks the page and shows the marks before you make changes."
        chooser.allowsMultipleSelection = false
        chooser.canChooseDirectories = false
        chooser.allowedContentTypes = PaperReturnFile.allowed
        chooser.prompt = "Read checklist"
        if chooser.runModal() == .OK, let url = chooser.url { present(.read(url, model.selection)) }
    }

    private func present(_ sheet: PaperReturnSheet) {
        guard model.canUsePaper else { return }
        self.sheet = sheet
    }

    private func stopSharing() {
        model.write { db in try PaperReturnService(database: db).setSharing(false, replacing: model.paperAccess) }
    }
}

private struct PaperReturnBrowser: View {
    @EnvironmentObject private var model: Workspace
    let shelf: PaperShelf
    let form: (PaperReturnSheet) -> Void
    let scan: () -> Void

    private var selected: PageSection { model.location.section }
    private var filtered: [PaperChecklist] {
        switch selected {
        case .paperPending: shelf.waiting
        case .paperConfirmed: shelf.completed
        default: shelf.pages
        }
    }

    var body: some View {
        VStack(spacing: 13) {
            ModuleToolbar {
                if !shelf.pages.isEmpty {
                    Button("New page", systemImage: "plus") { form(.prepare(model.now)) }
                }
                Spacer(minLength: 6)
                if !shelf.pages.isEmpty {
                    Button("Read scan…", systemImage: "doc.viewfinder", action: scan)
                        .buttonStyle(.borderedProminent).disabled(model.isPreview)
                        .help("Read a full-page scan or drop a local file on this page")
                }
                if shelf.pages.isEmpty {
                    Button("Sharing with tools", systemImage: "person.2") { form(.sharing) }
                } else {
                    IconButton("Sharing with tools", model.paperAccess?.shareTotals == true ? "person.2.fill" : "person.2") {
                        form(.sharing)
                    }
                }
            }
            if !shelf.pages.isEmpty {
                HStack(spacing: 8) {
                    tile("All pages", shelf.pages.count, .main, .brand)
                    tile("Waiting", shelf.waiting.count, .paperPending, .amber)
                    tile("Tasks confirmed", shelf.totals.confirmedTasks, .paperConfirmed, .tide)
                }
            }
            PageScroll {
                if shelf.pages.isEmpty {
                    PaperReturnWelcome { form(.prepare(model.now)) }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        if filtered.isEmpty {
                            EmptyPanel(selected == .paperPending ? "No open checklists" : "No confirmations yet",
                                       symbol: "tray", message: "Choose All pages to see your saved sheets.").frame(height: 145)
                        } else {
                            table
                        }
                        Label("Drop a checklist here to match its page code. The scan stays in memory until you close the review.",
                              systemImage: "lock")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }.padding(.bottom, 18)
                }
            }
        }
    }

    private func tile(_ title: String, _ count: Int, _ section: PageSection, _ color: Color) -> some View {
        let active = selected == section
        return Button { model.location.section = section } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.callout).lineLimit(1)
                Text(count.formatted()).monospacedDigit().font(.system(size: 20, weight: .semibold)).foregroundStyle(color)
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(active ? color : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Checklist date").frame(maxWidth: .infinity, alignment: .leading)
                Text("Page code").frame(width: 80, alignment: .leading)
                Text("Status").frame(width: 92, alignment: .leading)
                Text("Confirmed").frame(width: 78, alignment: .trailing)
                Color.clear.frame(width: 12, height: 1)
            }.font(.callout).foregroundStyle(.mutedInk)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(filtered) { page in
                    Divider()
                    Button { model.openPaper(page.id) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(page.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                                    .font(.headline).lineLimit(1)
                                Text("Saved " + page.issued.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                    .font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(page.label).font(.system(.callout, design: .monospaced)).frame(width: 80, alignment: .leading)
                            InfoTag(page.closed ? "Closed" : page.waiting ? "Waiting" : "Done",
                                    color: page.closed ? .mutedInk : page.waiting ? .amber : .tide, dense: true)
                                .frame(width: 92, alignment: .leading)
                            Text("\(page.confirmed.count) of \(page.slots.count)").monospacedDigit()
                                .frame(width: 78, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 12)
                        }.padding(.vertical, 12).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityElement(children: .combine)
                }
            }
        }.panel(padding: 15)
    }
}

private struct PaperReturnWelcome: View {
    let start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 22) {
                PaperArtwork().frame(width: 102, height: 114)
                VStack(alignment: .leading, spacing: 9) {
                    Text("Take a checklist with you").font(.system(size: 20, weight: .semibold)).tracking(-0.45)
                    Text("Choose up to twelve tasks. Print the page and tick off your work away from the Mac.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Button("Choose tasks", systemImage: "plus", action: start).buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.panel(padding: 20)
            VStack(alignment: .leading, spacing: 12) {
                Label("Bring the page back", systemImage: "doc.viewfinder").font(.headline)
                Text("Drop a scan or photo here. Keep the four corner squares and the page code visible. You’ll see each mark beside the original task before confirming.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Use a checklist made here. Ordinary daily plans don’t carry page codes.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
        }.padding(.bottom, 20)
    }
}

struct PaperArtwork: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color.tide.opacity(0.18)).rotationEffect(.degrees(-10))
            VStack(alignment: .leading, spacing: 9) {
                RoundedRectangle(cornerRadius: 2).fill(Color.tide).frame(width: 42, height: 5)
                ForEach(0..<3, id: \.self) { n in
                    HStack(spacing: 5) {
                        Image(systemName: n == 1 ? "checkmark.square.fill" : "square")
                            .font(.system(size: 12)).foregroundStyle(n == 1 ? Color.tide : .mutedInk)
                        Capsule().fill(Color.mutedInk.opacity(0.32)).frame(width: n == 0 ? 32 : 42, height: 4)
                    }
                }
            }.padding(12).background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line))
                .rotationEffect(.degrees(7))
        }.accessibilityHidden(true)
    }
}
