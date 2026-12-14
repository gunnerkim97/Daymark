import SwiftUI
import DaymarkCore

enum PeopleSheet: Identifiable {
    case person(PersonRecord?)
    case conversation(PersonRecord, PersonRecord.Conversation?)
    case followUp(PersonRecord, PersonRecord.FollowUp?, PersonRecord.Direction)
    case link(PersonRecord, PersonRecord.FollowUp?)
    case prepare(PersonRecord)
    case meetingActions(PeopleMeetingPlan)

    var id: String {
        switch self {
        case .person: return "profile"
        case .conversation: return "conversation"
        case .followUp: return "followUp"
        case .link: return "link"
        case .prepare: return "prepare"
        case .meetingActions: return "actions"
        }
    }
}

typealias PeopleFilter = PeopleReport.Scope

extension PeopleReport.Scope {
    init(_ section: PageSection) {
        switch section {
        case .peopleDue: self = .due
        case .peoplePromised: self = .promised
        case .peopleWaiting: self = .waiting
        default: self = .all
        }
    }
    var section: PageSection {
        switch self {
        case .all: return .main
        case .due: return .peopleDue
        case .promised: return .peoplePromised
        case .waiting: return .peopleWaiting
        }
    }
}

struct PeoplePage: View {
    @EnvironmentObject private var model: Workspace
    @State private var query = ""
    @State private var sheet: PeopleSheet?
    @State private var pendingDraft: MeetingDraft?
    @State private var deleting: PersonRecord?
    private var filter: PeopleFilter { PeopleFilter(model.location.section) }

    var body: some View {
        PeopleData { report in
            if report.rows.isEmpty { welcome }
            else {
                GeometryReader { space in
                    let compact = space.size.width < 817
                    let day = model.selectedDate ?? report.today
                    let matching = report.matching(filter, on: day, query: query)
                    let selected = model.selection.flatMap { id in matching.first { $0.id == id } }
                    let displayed = selected ?? (compact || model.selection != nil ? nil : matching.first)
                    VStack(alignment: .leading, spacing: 13) {
                        if compact, let displayed {
                            ModuleToolbar {
                                Button("Directory", systemImage: "chevron.left") { select(nil) }
                                Spacer()
                                if matching.count > 1 { switcher(matching, row: displayed) }
                            }
                            detail(displayed, report: report, day: day)
                        } else {
                            toolbar(report, width: space.size.width)
                            if compact {
                                PeopleDirectory(report: report, rows: matching, filter: filter, day: day,
                                                selection: nil, searching: !query.isEmpty, choose: { select($0, push: true) },
                                                open: { selectDay($0, today: report.today) }, clear: reset)
                            } else {
                                HStack(alignment: .top, spacing: 17) {
                                    PeopleDirectory(report: report, rows: matching, filter: filter, day: day,
                                                    selection: displayed?.id, searching: !query.isEmpty, choose: { select($0) },
                                                    open: { selectDay($0, today: report.today) }, clear: reset)
                                        .frame(width: min(335, max(267, space.size.width * 0.307)))
                                    if let displayed {
                                        detail(displayed, report: report, day: day)
                                    } else {
                                        VStack(spacing: 14) {
                                            EmptyPanel("No person selected", symbol: "person.2",
                                                       message: "Choose someone from the directory or show all people.")
                                                .frame(height: 100)
                                            Button("Show everyone", action: reset)
                                        }.frame(maxWidth: .infinity).padding(.vertical, 23).panel()
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: matching.map(\.id)) { _, ids in
                        if let id = model.selection, !ids.contains(id) { select(nil) }
                    }
                    .onChange(of: model.location) {
                        if let id = model.selection, !matching.contains(where: { $0.id == id }) { query = "" }
                    }
                }
            }
        }
        .sheet(item: $sheet, onDismiss: {
            if let draft = pendingDraft {
                pendingDraft = nil
                if model.enabled(.library), model.enabled(.people), model.modal == nil { model.modal = .meeting(draft) }
            }
        }) { item in
            switch item {
            case .person(let value):
                PersonEditor(original: value) { id in
                    query = ""
                    model.location = Location(page: .people, id: id)
                }
            case .followUp(let person, let item, let direction):
                PeopleFollowUpEditor(person: person, original: item, direction: direction)
            case .conversation(let person, let log): PeopleConversationEditor(person: person, original: log)
            case .link(let person, let item): PeopleLinkPicker(person: person, followUp: item)
            case .prepare(let person): PeoplePreparation(person: person) { pendingDraft = $0 }
            case .meetingActions(let plan): PeopleMeetingReview(plan: plan)
            }
        }
        .confirmationDialog("Delete this person?", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), presenting: deleting) { person in
                Button("Delete person", role: .destructive) {
                    do {
                        try model.changePeople("Person deleted") { try $0.remove(person) }
                        select(nil)
                    } catch { model.report(error) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { person in
                Text("Delete \(person.name), their conversations and follow-ups? All linked tasks and notes will remain.")
            }
    }

    private var welcome: some View {
        VStack(spacing: 15) {
            Image(systemName: "person.2").font(.system(size: 32)).foregroundStyle(.coral)
            Text("Who do you want to keep up with?").font(.title3.weight(.semibold))
            Text("Save the last conversation, track promises and choose a day to check in. Daymark never imports contacts or sends messages.")
                .frame(maxWidth: 363).multilineTextAlignment(.center).foregroundStyle(.mutedInk)
            newPerson
        }.frame(maxWidth: .infinity).padding(.vertical, 44).panel()
    }

    private var newPerson: some View {
        Button("New person", systemImage: "plus") { sheet = .person(nil) }
            .buttonStyle(.borderedProminent).fixedSize()
    }

    private func toolbar(_ report: PeopleReport, width: CGFloat) -> some View {
        let count = report.days.first?.count ?? 0
        return VStack(spacing: 9) {
            ModuleToolbar {
                Picker("People filter", selection: Binding(get: { filter }, set: { next in
                    query = ""
                    model.location = Location(page: .people, section: next.section)
                })) {
                    ForEach(PeopleFilter.allCases, id: \.self) { item in
                        if item == .due {
                            if filter == .due, let day = model.selectedDate, day != report.today {
                                Text(day, format: .dateTime.month(.abbreviated).day()).tag(item)
                            } else { Text("Due \(count)").tag(item) }
                        } else { Text(item.rawValue.capitalized).tag(item) }
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                if width >= 655 { search.frame(maxWidth: 215) }
                newPerson
            }
            if width < 655 { search }
        }
    }

    private var search: some View {
        TextField("Find a name or role", text: Binding(get: { query }, set: { text in
            query = text
            select(nil)
        })).accessibilityLabel("Find a person")
    }

    private func switcher(_ rows: [PeopleReport.Row], row: PeopleReport.Row) -> some View {
        let index = rows.firstIndex(where: { $0.id == row.id }) ?? 0
        return HStack(spacing: 8) {
            Text("\(index + 1) / \(rows.count)").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
            Button { select(rows[max(0, index - 1)].id) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous person").disabled(index == 0)
            Button { select(rows[min(rows.count - 1, index + 1)].id) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next person").disabled(index + 1 >= rows.count)
        }
    }

    private func detail(_ row: PeopleReport.Row, report: PeopleReport, day: Date) -> some View {
        PeopleDetail(row: row, today: report.today, filter: filter, day: day,
                     present: { sheet = $0 }, remove: { deleting = row.person })
            .id(row.id)
    }

    private func reset() {
        query = ""
        model.location = Location(page: .people)
    }

    private func select(_ id: UUID?, push: Bool = false) {
        if push { model.go(.people, id: id, date: model.selectedDate, section: filter.section) }
        else { model.location.id = id }
    }

    private func selectDay(_ day: Date, today: Date) {
        query = ""
        model.location = Location(page: .people, date: day == today ? nil : day, section: .peopleDue)
    }
}
