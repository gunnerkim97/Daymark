import SwiftUI
import DaymarkCore

struct FocusCueBanner: View {
    let text: String
    let recent: Bool
    let edit: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "bookmark.fill").foregroundStyle(.iris)
            VStack(alignment: .leading, spacing: 5) {
                Text(recent ? "From last session" : "Pick up here").fontWeight(.semibold)
                Text(verbatim: text).lineLimit(3).textSelection(.enabled).help(text)
            }
            Spacer(minLength: 10)
            Button("Edit note", action: edit).buttonStyle(.plain).foregroundStyle(.brand)
        }.padding(15).background(Color.iris.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
    }
}

struct FocusCueEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let session: FocusSession
    @State private var text: String
    @State private var issue: String?
    @FocusState private var typing: Bool
    init(session: FocusSession) {
        self.session = session
        _text = State(initialValue: session.cue ?? "")
    }
    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Pick up here", systemImage: "bookmark").font(.system(size: 16, weight: .semibold))
            Text(verbatim: session.title).fontWeight(.medium).lineLimit(2)
            TextField("Where should you pick up next time?", text: $text, axis: .vertical)
                .lineLimit(4...7).focused($typing)
            HStack(alignment: .top) {
                Text("Saved with this session and shown when you return to \(session.taskID == nil ? "open focus" : "this task").")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text("\(clean.count)/\(FocusSession.cueLimit)").monospacedDigit()
                    .foregroundStyle(clean.count > FocusSession.cueLimit ? Color.coral : .mutedInk)
            }.font(.system(size: 12)).foregroundStyle(.mutedInk)
            if let issue { Text(issue).foregroundStyle(.coral) }
            HStack {
                if session.cue != nil {
                    Button("Remove note", role: .destructive) { save("") }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save note") { save(clean) }.keyboardShortcut(.defaultAction)
                    .disabled(clean.isEmpty || clean == session.cue || clean.count > FocusSession.cueLimit)
            }
        }.padding(21).frame(width: 435).foregroundStyle(.ink)
            .onAppear { typing = true }
    }
    private func save(_ value: String) {
        do {
            let row = try FocusService(database: model.db).mark(session, text: value)
            model.reload()
            dismiss()
            let prior = session.cue ?? ""
            model.toast(row.cue == nil ? "Note removed" : "Session note saved") { [weak model] in
                model?.write { try FocusService(database: $0).mark(row, text: prior) }
            }
        } catch {
            model.reload()
            issue = error.localizedDescription
        }
    }
}

struct FocusHistory: View {
    @EnvironmentObject private var model: Workspace
    let rows: [FocusSession]
    let edit: (FocusSession) -> Void
    @State private var limit = 30
    @State private var correcting: FocusSession?

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: model.now)
        let seconds = rows.reduce(0) { sum, row in
            guard let end = row.endedAt, calendar.isDate(end, inSameDayAs: today) else { return sum }
            return sum + row.accumulated
        }
        let alignControls = model.enabled(.tasks) && rows.prefix(limit).contains { $0.taskID != nil }
        let grouped = Dictionary(grouping: rows.prefix(limit)) { row in calendar.startOfDay(for: row.endedAt ?? row.startedAt) }
        HStack {
            Text("Recent sessions").font(.system(size: 16, weight: .semibold))
            Spacer()
            if model.enabled(.review), model.enabled(.tasks) {
                Button("Time log", systemImage: "clock") { model.go(.review, section: .reviewTime) }
                    .help("Compare recorded time against task estimates or add manual entries")
            }
            let total = seconds > 0 && seconds < 60 ? "\(seconds)s" : Display.minutes(seconds / 60)
            if model.enabled(.review) {
                Button { model.go(.review, date: today, section: .reviewFocus) } label: {
                    HStack(spacing: 6) {
                        Text("\(total) today")
                        Image(systemName: "arrow.up.right").imageScale(.small)
                    }
                }.buttonStyle(.plain).foregroundStyle(.brand).help("Review today")
            } else { Text("\(total) today").foregroundStyle(.mutedInk) }
        }.padding(.top, 4)
        .sheet(item: $correcting) { session in
            TimeEstimateEditor(taskID: session.taskID, end: session.endedAt ?? model.now, original: session)
        }
        if rows.isEmpty {
            Text("Finished sessions will appear here.").foregroundStyle(.mutedInk)
                .frame(maxWidth: .infinity, alignment: .leading).panel()
        } else {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        let dayLabel = day == today ? "Today" : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
                        if model.enabled(.review), day != today {
                            Button { model.go(.review, date: day, section: .reviewFocus) } label: {
                                HStack(spacing: 5) {
                                    Text(dayLabel)
                                    Image(systemName: "arrow.up.right").imageScale(.small)
                                }.font(.system(size: 12, weight: .semibold))
                            }.buttonStyle(.plain).foregroundStyle(.mutedInk)
                                .accessibilityLabel("Review " + dayLabel).help("Review " + dayLabel)
                        } else {
                            Text(dayLabel).font(.system(size: 12, weight: .semibold)).foregroundStyle(.mutedInk)
                        }
                        ForEach(grouped[day] ?? []) { row in
                            if row.id != grouped[day]?.first?.id { Divider() }
                            historyRow(row, alignControls: alignControls)
                        }
                    }.panel(padding: 15)
                }
                if rows.count > limit { Button("Show more sessions") { limit += 30 } }
            }
        }
    }

    @ViewBuilder private func historyRow(_ row: FocusSession, alignControls: Bool) -> some View {
        let linked = model.enabled(.tasks) ? row.taskID.flatMap { model.dependencies.items[$0] } : nil
        let finished = row.accumulated >= row.targetSeconds
        let length = row.accumulated < 60 ? "\(row.accumulated)s" : Display.minutes(row.accumulated / 60)
        HStack(spacing: 10) {
            Image(systemName: row.isManual ? "pencil" : "timer").foregroundStyle(row.isManual ? Color.tide : .iris)
                .help(row.isManual ? "Manual entry" : "Timer recording")
                .accessibilityLabel(row.isManual ? "Manual entry" : "Timer recording")
            VStack(alignment: .leading, spacing: 4) {
                if let linked {
                    Button { model.editTask(linked) } label: {
                        Text(verbatim: row.title).lineLimit(1).fontWeight(.medium)
                    }.buttonStyle(.plain).help("Open \(linked.title)")
                } else {
                    Text(verbatim: row.title).lineLimit(1).fontWeight(.medium).help(row.title)
                }
                if let cue = row.cue {
                    Button { edit(row) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bookmark.fill").imageScale(.small).foregroundStyle(.iris)
                            Text(verbatim: cue).lineLimit(1).foregroundStyle(.mutedInk)
                        }
                    }.buttonStyle(.plain).help(cue)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(row.startedAt, style: .time).monospacedDigit().foregroundStyle(.mutedInk)
                .help("Started " + row.startedAt.formatted())
                .accessibilityLabel("Started " + row.startedAt.formatted())
            InfoTag(length, symbol: finished && !row.isManual ? "checkmark" : nil,
                    color: row.isManual ? .tide : (finished ? .good : .mutedInk), dense: true)
                .frame(width: 76, alignment: .trailing)
                .help(row.isManual ? "\(length) logged by hand" : "\(length) of \(Display.minutes(row.targetSeconds / 60))")
            if let linked { TaskCheck(task: linked) }
            else if alignControls { Color.clear.frame(width: 23, height: 28) }
            Menu {
                if row.isManual, linked != nil, model.enabled(.review) {
                    Button("Correct time…", systemImage: "pencil") { correcting = row }
                }
                Button(row.cue == nil ? "Add session note" : "Edit session note", systemImage: "bookmark") { edit(row) }
                if !row.isManual, model.currentSession == nil, row.taskID == nil || linked?.isDone == false {
                    Button("Repeat session", systemImage: "repeat") {
                        model.startFocus(task: linked, minutes: row.targetSeconds / 60)
                    }
                }
                Divider()
                Button("Delete session", systemImage: "trash", role: .destructive) { model.removeSession(row) }
            } label: { Image(systemName: "ellipsis").frame(width: 22, height: 26) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Session actions for \(row.title)").help("Session actions")
        }.frame(minHeight: 28)
    }
}
