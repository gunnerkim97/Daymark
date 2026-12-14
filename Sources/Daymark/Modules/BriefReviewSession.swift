import DaymarkCore
import SwiftUI

struct BriefShelf: Sendable {
    let items: [BriefReading]
    let counts: BriefCounts
    init(inputs: BriefInputs) {
        let books = Dictionary(inputs.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        items = inputs.records.compactMap { brief in
            inputs.key.policy.resolve(brief, manuscript: brief.draft.source.flatMap { books[$0.manuscript] })
        }
        counts = .sum(items.map(\.counts))
    }
}

struct BriefInputs: Sendable {
    struct Key: Equatable, Sendable {
        let records: UUID?
        let books: UUID?
        let policy: BriefPolicy
    }
    let key: Key
    let records: [BriefReview]
    let books: [Manuscript]
}

extension Workspace {
    var briefService: BriefReviewService { BriefReviewService(database: db) }
    var briefPolicy: BriefPolicy {
        BriefPolicy(disabled: Set(prefs.disabled.map(\.rawValue)), exclusions: items(MemoryPolicy.self).first?.exclusions ?? [])
    }
    var briefGrant: BriefAccess? { items(BriefAccess.self).first { $0.id == BriefAccess.key } }
    var briefInputs: BriefInputs {
        let policy = briefPolicy
        let records = policy.enabled ? items(BriefReview.self) : []
        let linked = policy.canLink && records.contains { $0.draft.source != nil }
        let books = linked ? items(Manuscript.self) : []
        let key = BriefInputs.Key(records: policy.enabled ? stamp(BriefReview.self) : nil,
                                  books: linked ? stamp(Manuscript.self) : nil, policy: policy)
        return BriefInputs(key: key, records: records, books: books)
    }
    func briefReading(_ id: UUID) -> BriefReading? {
        let policy = briefPolicy
        guard policy.enabled, let brief = item(BriefReview.self, id: id) else { return nil }
        let book = policy.canLink ? brief.draft.source.flatMap { item(Manuscript.self, id: $0.manuscript) } : nil
        return policy.resolve(brief, manuscript: book)
    }

    @discardableResult
    func applyBriefChange(_ reading: BriefReading, _ change: BriefRevision, notice: String? = nil) -> Bool {
        do {
            try briefService.revise(reading, change)
            reload()
            if let notice { toast(notice) }
            return true
        } catch {
            reload()
            report(error)
            return false
        }
    }

    func showBrief(_ brief: UUID? = nil, filter: BriefFilter = .all, group: UUID? = nil) {
        go(.briefReview, id: brief, section: filter == .all && group == nil ? .main : .briefRows(filter, group))
    }

    func selectRequirement(_ row: UUID, in brief: UUID) {
        go(.briefReview, id: brief, section: .briefSelection(row))
    }
}

@MainActor
final class BriefDesk: ObservableObject {
    @Published var sheet: Presentation?

    enum Form {
        case draft, rename, add, edit(UUID), question(UUID), check(UUID), adopt(NSRange)
        case versions, sharing, remove(UUID?), clearLink(UUID)
    }

    struct Presentation: Identifiable {
        let id = UUID()
        let reading: BriefReading?
        let form: Form
    }

    func open(_ form: Form, reading: BriefReading? = nil) {
        sheet = Presentation(reading: reading, form: form)
    }
}

struct BriefReviewPage: View {
    @EnvironmentObject private var model: Workspace
    @StateObject private var desk = BriefDesk()

    var body: some View {
        Group {
            if model.enabled(.briefReview) {
                if let id = model.selection {
                    if let reading = model.briefReading(id) {
                        detail(reading)
                    } else {
                        BriefUnavailable(title: "This brief is no longer here", action: "Show briefs") { model.showBrief() }
                    }
                } else {
                    let inputs = model.briefInputs
                    WidgetProjection(key: inputs.key, compute: { BriefShelf(inputs: inputs) }) { shelf in
                        BriefReviewLibrary(shelf: shelf)
                    }
                }
            } else {
                BriefUnavailable(title: "Check the brief is off", action: "Open Settings") { model.go(.settings) }
            }
        }
        .environmentObject(desk)
        .sheet(item: $desk.sheet) { item in
            BriefReviewForm(item: item).environmentObject(desk)
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            if visit.location.page == .briefReview, visit.location.section == .briefNew {
                // Keep Back useful and allow the same shortcut to open a second brief.
                model.location.section = .main
                desk.open(.draft)
            }
        }
    }

    @ViewBuilder private func detail(_ reading: BriefReading) -> some View {
        switch model.location.section {
        case .briefSelection(let id):
            if let row = reading.row(id) {
                BriefReader(reading: reading, row: row)
                    .id("\(reading.review.draftRevision)-\(id)-\(reading.text != nil)-\(row.requirement.revision)")
            } else {
                BriefUnavailable(title: "This requirement was removed", action: "Show brief") { model.showBrief(reading.id) }
            }
        case .briefOutside:
            BriefOutside(reading: reading).id(reading.review.revision)
        default:
            BriefReviewDetail(reading: reading).id(reading.id)
        }
    }
}

struct BriefUnavailable: View {
    let title: String
    let action: String
    let perform: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.badge.ellipsis").font(.system(size: 26)).foregroundStyle(.writingInk)
            Text(title).font(.headline)
            Button(action, action: perform)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct BriefReviewForm: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let item: BriefDesk.Presentation

    var body: some View {
        Group {
            if let prior = item.reading {
                if let live = model.briefReading(prior.id), prior.review.revision == live.review.revision, prior.status == live.status {
                    form(live)
                } else {
                    BriefUnavailable(title: "The draft changed. Open it again to continue.", action: "Close") { desk.sheet = nil }
                        .frame(width: 430, height: 196)
                }
            } else if model.enabled(.briefReview) {
                BriefReviewEditor(reading: nil)
            } else {
                BriefUnavailable(title: "Check the brief is off", action: "Close") { desk.sheet = nil }
                    .frame(width: 430, height: 196)
            }
        }.foregroundStyle(.ink).tint(.brand)
    }

    @ViewBuilder private func form(_ reading: BriefReading) -> some View {
        switch item.form {
        case .draft:
            BriefReviewEditor(reading: reading)
        case .versions:
            BriefVersions(reading: reading)
        case .sharing:
            BriefSharing(reading: reading)
        case .remove(let id):
            BriefRemoval(reading: reading, id: id, unlink: false)
        case .clearLink(let id):
            BriefRemoval(reading: reading, id: id, unlink: true)
        case .check(let id):
            if let row = reading.row(id) { BriefVerification(reading: reading, row: row) }
        case .add, .rename, .edit, .question, .adopt:
            BriefRequirementEditor(reading: reading, action: item.form)
        }
    }
}
