import SwiftUI
import DaymarkCore

struct PeoplePreparation: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let person: PersonRecord
    let open: (MeetingDraft) -> Void
    @State private var selected = Set<UUID>()
    @State private var named = false
    @State private var issue = ""

    var body: some View {
        let unresolved = person.unresolved
        let ready = model.enabled(.library)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                PeopleAvatar(person: person, side: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Prepare meeting").font(.title3.weight(.semibold))
                    Text(person.name).fontWeight(.medium).lineLimit(1).help(person.name)
                }
                Spacer()
                InfoTag("\(unresolved.count) open", symbol: "checklist", color: .tide)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    if !person.context.isEmpty || !person.role.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            if !person.role.isEmpty {
                                Text(person.role).font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                            }
                            if !person.context.isEmpty { PeopleExcerpt(text: person.context, lines: 3) }
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                    }
                    if !unresolved.isEmpty {
                        HStack {
                            Text("Open topics").font(.headline)
                            Spacer()
                            if ready {
                                Button(selected.count == unresolved.count ? "Clear" : "Select all") {
                                    selected = selected.count == unresolved.count ? [] : Set(unresolved.map(\.id))
                                }.buttonStyle(.plain).foregroundStyle(.brand)
                            }
                        }
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(unresolved) { value in
                                Group {
                                    if ready {
                                        Toggle(isOn: Binding(get: { selected.contains(value.id) }, set: { state in
                                            if state { selected.insert(value.id) } else { selected.remove(value.id) }
                                        })) { topic(value) }
                                    } else { topic(value) }
                                }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 11)
                            }
                        }
                    }
                    if !person.conversations.isEmpty {
                        HStack {
                            Text("Recent conversations").font(.headline)
                            Spacer()
                            InfoTag("Stays here", symbol: "lock", color: .mutedInk, dense: true)
                        }
                        ForEach(person.recentFirst.prefix(3)) { conversation in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    InfoTag(conversation.channel.label, symbol: conversation.channel.symbol,
                                            color: person.tint.color, dense: true)
                                    Text(conversation.day, format: .dateTime.month(.abbreviated).day().year())
                                        .font(.callout).foregroundStyle(.mutedInk)
                                }
                                if !conversation.text.isEmpty { PeopleExcerpt(text: conversation.text, lines: 3) }
                            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                        }
                    }
                    if unresolved.isEmpty && person.conversations.isEmpty {
                        EmptyPanel("No open topics yet", symbol: "checklist",
                                   message: "Record a conversation or add a follow-up to prepare for the next meeting.")
                            .frame(height: 134).panel(padding: 15)
                    }
                }
            }.frame(height: ready ? 279 : 329)
            if ready {
                Toggle("Include name in the meeting title", isOn: $named)
                Text("Only your selected topics and optional name go into a new Library draft. Nothing is sent.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if !issue.isEmpty { Text(issue).font(.callout).foregroundStyle(.coral) }
            Divider()
            HStack {
                if ready {
                    Text("\(selected.count) selected").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if ready {
                    Button("Draft meeting", systemImage: "square.and.pencil") { makeDraft() }
                        .keyboardShortcut(.return, modifiers: [.command]).buttonStyle(.borderedProminent)
                }
            }
        }.padding(20).frame(width: 514).background(.canvas)
    }

    private func topic(_ value: PersonRecord.FollowUp) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value.title).fixedSize(horizontal: false, vertical: true)
            TagFlow {
                InfoTag(value.direction.label, symbol: value.direction.symbol, color: value.direction.color, dense: true)
                if let due = value.due {
                    PeopleDate(date: due, today: Calendar.current.startOfDay(for: model.now), dense: true)
                }
            }
        }.padding(.leading, 4).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func makeDraft() {
        guard model.enabled(.library), model.enabled(.people) else { return }
        do {
            guard try model.db.get(PersonRecord.self, id: person.id) == person else {
                throw DaymarkError("This profile changed. Close and reopen to review the current topics.")
            }
            let draft = try person.draftMeeting(selected: selected, named: named, day: model.now)
            open(draft)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
