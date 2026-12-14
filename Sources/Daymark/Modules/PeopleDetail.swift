import SwiftUI
import DaymarkCore

struct PeopleDetail: View {
    enum Tab: String, CaseIterable {
        case followUps = "Follow-ups", conversations = "History", links = "Links"
    }
    @EnvironmentObject private var model: Workspace
    let row: PeopleReport.Row
    let today: Date
    let filter: PeopleFilter
    let day: Date
    let present: (PeopleSheet) -> Void
    let remove: () -> Void
    @State var tab: Tab = .followUps
    private var person: PersonRecord { row.person }
    private var hasLinks: Bool { model.enabled(.library) || model.enabled(.tasks) }
    private var active: Tab { tab == .links && !hasLinks ? .followUps : tab }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 13) {
                header
                HStack(spacing: 10) {
                    Picker("Person details", selection: Binding(get: { active }, set: { tab = $0 })) {
                        Text("Follow-ups \(row.open)").tag(Tab.followUps)
                        Text("History").tag(Tab.conversations)
                        if hasLinks { Text("Links").tag(Tab.links) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer(minLength: 0)
                    switch active {
                    case .followUps:
                        Button("Follow-up", systemImage: "plus") {
                            present(.followUp(person, nil, filter.direction ?? .promised))
                        }
                    case .conversations:
                        Button("Conversation", systemImage: "plus") { present(.conversation(person, nil)) }
                    case .links:
                        Button("Link", systemImage: "plus") { present(.link(person, nil)) }
                    }
                }.frame(minHeight: 29)
                switch active {
                case .followUps: followUps
                case .conversations: history
                case .links: PeopleReferences(person: person, present: present)
                }
            }.padding(.bottom, 18)
        }
        .onChange(of: filter) { tab = .followUps }
        .onChange(of: day) { tab = .followUps }
        .onChange(of: row.open) { previous, count in
            if tab == .links && count > previous { tab = .followUps }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                PeopleAvatar(person: person, side: 50)
                VStack(alignment: .leading, spacing: 5) {
                    Text(person.name).font(.system(size: 20, weight: .semibold)).lineLimit(2).help(person.name)
                    if !person.role.isEmpty {
                        Text(person.role).foregroundStyle(.mutedInk).lineLimit(2).help(person.role)
                    }
                }
                Spacer(minLength: 1)
                Button("Edit") { present(.person(person)) }
                Menu {
                    Button("Snooze check-in for a week", systemImage: "calendar.badge.clock") {
                        model.updatePerson(person, message: "Check-in moved") { value in
                            value.nextContact = Planner().addingDays(7, to: today)
                        }
                    }.disabled(row.contact.map { $0 > today } ?? true)
                    Divider()
                    Button("Delete person…", systemImage: "trash", role: .destructive, action: remove)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("More person actions")
            }
            if !person.context.isEmpty {
                PeopleExcerpt(text: person.context, lines: 2).foregroundStyle(.ink)
            }
            Divider()
            HStack(alignment: .top, spacing: 13) {
                Button { tab = .conversations } label: {
                    Fact(label: "Last conversation", value: row.last.map(stamp) ?? "None yet",
                         symbol: "bubble.left", color: .mutedInk).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open conversation history")
                Divider().frame(height: 35)
                Button { present(.person(person)) } label: {
                    Fact(label: "Check in", value: row.contact.map(stamp) ?? "Set date", symbol: "calendar",
                         color: row.contact.map { $0 <= today } == true ? .coral : .brand).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Set a check-in date")
                if let days = person.cadence {
                    Divider().frame(height: 35)
                    Button { present(.person(person)) } label: {
                        Fact(label: "Interval", value: days == 1 ? "Daily" : "Every \(days) days",
                             symbol: "repeat", color: .mutedInk).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Change the check-in interval")
                }
            }
            HStack(spacing: 10) {
                Button("Log conversation", systemImage: "bubble.left.and.text.bubble.right") {
                    present(.conversation(person, nil))
                }.buttonStyle(.borderedProminent)
                Button("Prepare meeting", systemImage: "list.clipboard") { present(.prepare(person)) }
                Spacer(minLength: 0)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func stamp(_ date: Date) -> String {
        if date == today { return "Today" }
        if date == Planner().addingDays(1, to: today) { return "Tomorrow" }
        if Calendar.current.isDate(date, equalTo: today, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(date: .numeric, time: .omitted)
    }

    @ViewBuilder private var followUps: some View {
        let all = person.unresolved
        let focus = all.filter { item in
            if let direction = filter.direction { return direction == item.direction }
            if filter == .due, let due = item.due { return day == today ? due <= today : due == day }
            return filter == .all
        }
        let ids = Set(focus.map(\.id))
        let remaining = all.filter { !ids.contains($0.id) }
        if all.isEmpty {
            Text("No open follow-ups").fontWeight(.medium).foregroundStyle(.mutedInk)
                .frame(maxWidth: .infinity).padding(.vertical, 7).panel(padding: 12)
        } else {
            LazyVStack(alignment: .leading, spacing: 9) {
                ForEach(focus) { followUp($0) }
                if !remaining.isEmpty {
                    Text("Other open items").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                        .padding(.top, 4)
                    ForEach(remaining) { followUp($0) }
                }
            }
        }
        if let latest = person.recentFirst.first {
            HStack {
                Text("Last conversation").font(.headline)
                Spacer()
                Button("History") { tab = .conversations }.buttonStyle(.plain).foregroundStyle(.brand)
            }.padding(.top, 3)
            PeopleConversationCard(person: person, log: latest) { present(.conversation(person, latest)) }
        }
    }

    private func followUp(_ value: PersonRecord.FollowUp) -> some View {
        PeopleFollowUpCard(person: person, item: value, today: today, present: present)
    }

    @ViewBuilder private var history: some View {
        let closed = person.followUps.filter { $0.resolvedAt != nil }
            .sorted { ($0.resolvedAt ?? .distantPast) > ($1.resolvedAt ?? .distantPast) }
        if person.conversations.isEmpty && closed.isEmpty {
            EmptyPanel("No history yet", symbol: "bubble.left",
                       message: "Log a conversation or resolve an open follow-up to find it here.").frame(height: 135).panel()
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !closed.isEmpty {
                    DisclosureGroup("Resolved follow-ups (\(closed.count))") {
                        LazyVStack(spacing: 8) { ForEach(closed) { followUp($0) } }.padding(.top, 8)
                    }
                }
                ForEach(person.recentFirst) { log in
                    PeopleConversationCard(person: person, log: log) { present(.conversation(person, log)) }
                }
            }
        }
    }
}

struct PeopleExcerpt: View {
    let text: String
    let lines: Int
    @State private var show = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: text).lineLimit(expanded ? nil : lines).fixedSize(horizontal: false, vertical: true)
                .background {
                    GeometryReader { size in
                        Text(verbatim: text).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .background {
                                GeometryReader { full in
                                    let clipped = full.size.height > size.size.height + 1
                                    Color.clear.onChange(of: clipped, initial: true) {
                                        if !expanded { show = clipped }
                                    }
                                }
                            }
                    }.accessibilityHidden(true)
                }
            if show || expanded {
                Button(expanded ? "Show less" : "Read more") { expanded.toggle() }
                    .buttonStyle(.plain).font(.callout).foregroundStyle(.brand)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
