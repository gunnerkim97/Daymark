import SwiftUI
import DaymarkCore

/// Keep partially typed times intact when switching rows. Resolve all fields
/// together for Save, leaving untouched cue IDs stable across reorderings.
private struct CueDraft: Identifiable {
    var value: ShowCue
    var id: UUID { value.id }
    var length: String
    var minimum: String
    var fixed: String

    init(_ cue: ShowCue = ShowCue("")) {
        value = cue
        length = ShowText.length(cue.seconds)
        minimum = cue.minimum == cue.seconds ? "" : ShowText.length(cue.minimum)
        fixed = cue.fixedMinute.map(Self.clock) ?? ""
    }

    static func clock(_ minute: Int) -> String {
        Display.time(minute % 1440) + (minute >= 1440 ? "+1" : "")
    }

    func build() throws -> ShowCue {
        var result = value
        result.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.seconds = try ShowOutline.duration(length)
        result.minimum = minimum.isEmpty ? result.seconds : try ShowOutline.duration(minimum)
        result.fixedMinute = fixed.isEmpty ? nil : try ShowOutline.clock(fixed)
        return result
    }
}

struct ShowEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    private enum Field: Hashable { case title, cue, pasted }
    private let original: ShowOrder?
    @State private var title: String
    @State private var day: Date
    @State private var start: String
    @State private var finish: String
    @State private var cues: [CueDraft]
    @State private var selection: UUID?
    @State private var pasting: Bool
    @State private var pasted = ""
    @State private var defaultMinutes = 5
    @State private var issue: String?
    @State private var source: Note?
    @State private var previousPaste = ""

    init(original: ShowOrder?, selected: UUID? = nil, paste: Bool = false, copy: Bool = false) {
        let plan = original?.plan
        let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
        self.original = copy ? nil : original
        _title = State(initialValue: (plan?.title ?? "") + (copy ? " copy" : ""))
        _day = State(initialValue: plan?.day ?? Calendar.current.startOfDay(for: next))
        _start = State(initialValue: Display.time(plan?.minute ?? Calendar.current.component(.hour, from: next) * 60))
        _finish = State(initialValue: plan?.finishMinute.map(CueDraft.clock) ?? "")
        let rows = (plan?.cues ?? [ShowCue("")]).map { value in
            CueDraft(copy ? ShowCue(value.title, seconds: value.seconds, minimum: value.minimum,
                                    fixedMinute: value.fixedMinute, speaker: value.speaker,
                                    direction: value.direction) : value)
        }
        _cues = State(initialValue: rows)
        _selection = State(initialValue: selected ?? rows.first?.id)
        _pasting = State(initialValue: paste)
    }

    private var index: Int? { cues.firstIndex { $0.id == selection } }
    private var review: Bool { original?.needsReview == true }
    private var heading: String { review ? "Review draft" : original == nil ? "New running order" : "Edit running order" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(pasting ? "Paste cues" : heading).font(.title2).fontWeight(.semibold)
                Spacer()
                if !pasting { summary }
            }
            if pasting { bulk }
            else {
                basics
                HStack(alignment: .top, spacing: 13) {
                    cueList.frame(width: 186)
                    if let index {
                        let current = cues[index]
                        inspector(Binding(get: { cues.first { $0.id == current.id } ?? current },
                                          set: { value in
                            if let i = cues.firstIndex(where: { $0.id == value.id }) { cues[i] = value }
                        }))
                        .id(current.id)
                    } else {
                        EmptyPanel("Choose a cue", symbol: "list.number", message: "Use + to add the next cue.")
                    }
                }.frame(height: 259)
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.callout)
                    .foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                if pasting {
                    Button("Back") { pasting = false; issue = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Add to order") { insert() }.keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent).disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Review the new cues before saving (⌘Return)")
                } else {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Paste cues…", systemImage: "doc.on.clipboard") { pasting = true; issue = nil }
                    Spacer()
                    Button(review ? "Approve order" : "Save order", action: save)
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(.borderedProminent).disabled(!model.enabled(.show))
                        .help("Save this plan without starting the clock (⌘S)")
                }
            }
        }.padding(20).frame(width: 556).background(.canvas)
        .onAppear { focus = pasting ? .pasted : original == nil ? .title : .cue }
        .onChange(of: pasting) { if pasting { focus = .pasted } }
        .onChange(of: model.prefs.disabled) {
            if !model.enabled(.library), source != nil { source = nil; pasted = previousPaste }
        }
    }

    private var projected: ShowSchedule? {
        guard let rows = try? cues.map({ try $0.build() }),
              let plan = try? ShowPlan(title: title.isEmpty ? "Draft" : title, day: day,
                                       minute: ShowOutline.clock(start, allowTomorrow: false),
                                       finishMinute: finish.isEmpty ? nil : ShowOutline.clock(finish), cues: rows)
        else { return nil }
        return try? plan.schedule()
    }

    private var summary: some View {
        let forecast = projected.map(ShowTimeline.init(plan:))
        return HStack(spacing: 10) {
            Text(cues.count == 1 ? "1 cue" : "\(cues.count) cues")
            if let forecast {
                if let deadline = forecast.deadline, deadline.late > 0 {
                    InfoTag(ShowText.difference(deadline.difference), symbol: "exclamationmark.triangle", color: .coral)
                        .help(deadline.title + " is due at " + ShowText.time(deadline.time))
                } else {
                    InfoTag("Ends \(ShowText.time(forecast.end, from: day))", symbol: "flag", color: .showInk)
                }
            }
        }.font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
    }

    private var basics: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Running order title", text: $title).focused($focus, equals: .title)
                .textFieldStyle(.roundedBorder).accessibilityLabel("Running order title")
            HStack(spacing: 10) {
                DatePicker("Date", selection: $day, displayedComponents: .date).fixedSize()
                Spacer()
                Text("Start")
                TextField("HH:mm", text: $start).frame(width: 65).accessibilityLabel("Start time, 24-hour")
                Text("Finish by")
                TextField("Optional", text: $finish).frame(width: 87).accessibilityLabel("Fixed finish, optional")
                    .help("Use HH:mm or HH:mm+1 for tomorrow")
            }.monospacedDigit()
        }
    }

    private var cueList: some View {
        VStack(spacing: 5) {
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(Array(cues.enumerated()), id: \.element.id) { i, row in
                        HStack(spacing: 5) {
                            Text("\(i + 1)").monospacedDigit().font(.caption).frame(width: 20)
                            Text(row.value.title.isEmpty ? "New cue" : row.value.title).lineLimit(1)
                            Spacer(minLength: 0)
                            if !row.fixed.isEmpty { Image(systemName: "lock.fill").font(.caption) }
                        }.tag(row.id).id(row.id).help(row.value.title)
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden).accessibilityLabel("Cues in order")
                .onChange(of: selection, initial: true) { if let selection { proxy.scrollTo(selection) } }
            }
            Divider()
            HStack(spacing: 4) {
                IconButton("Add cue after selection (⌘Return)", "plus", action: add)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(cues.count >= ShowPlan.maximumCues)
                IconButton("Remove selected cue from draft", "minus", action: remove)
                    .disabled(index == nil)
                Spacer()
                IconButton("Move cue up (⌥⌘↑)", "chevron.up") { move(-1) }
                    .keyboardShortcut(.upArrow, modifiers: [.option, .command])
                    .disabled((index ?? 0) < 1)
                IconButton("Move cue down (⌥⌘↓)", "chevron.down") { move(1) }
                    .keyboardShortcut(.downArrow, modifiers: [.option, .command])
                    .disabled((index ?? cues.count) >= cues.count - 1)
            }.padding(.horizontal, 6).padding(.bottom, 5)
        }.background(.paper, in: RoundedRectangle(cornerRadius: 10))
    }

    private func inspector(_ cue: Binding<CueDraft>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField("Cue title", text: cue.value.title).focused($focus, equals: .cue)
                .accessibilityLabel("Cue title")
            HStack(alignment: .top, spacing: 9) {
                field("Duration", "m:ss", cue.length)
                field("Minimum", "Same", cue.minimum)
                field("Fixed start", "HH:mm", cue.fixed)
            }
            Text("Use minutes or m:ss. Leave Minimum blank to protect the full duration. For a fixed start after midnight add +1.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            TextField("Speaker or operator", text: cue.value.speaker).accessibilityLabel("Speaker or operator")
            TextField("Cue notes", text: cue.value.direction, axis: .vertical)
                .lineLimit(1...2).accessibilityLabel("Cue notes")
                .onChange(of: cue.wrappedValue.value.direction) {
                    let text = cue.wrappedValue.value.direction
                    if text.contains(where: \.isNewline) {
                        cue.wrappedValue.value.direction = text.split(whereSeparator: \.isNewline).joined(separator: " ")
                    }
                }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .textFieldStyle(.roundedBorder).padding(12)
            .background(.paper, in: RoundedRectangle(cornerRadius: 10))
    }

    private func field(_ title: String, _ prompt: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(.mutedInk)
            TextField(prompt, text: value).monospacedDigit().accessibilityLabel(title)
        }
    }

    private var bulk: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("One cue per line. Start with minutes and an optional minimum. Add @HH:mm to fix a start time.")
                .fixedSize(horizontal: false, vertical: true)
            Text("10/5 Questions | Host | Pass the mic\n4/2 Reset the room\n@19:30 25 Screening")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(.mutedInk)
                .textSelection(.enabled)
            if let source, model.enabled(.library) {
                HStack {
                    Label(source.title, systemImage: "books.vertical").lineLimit(1)
                    Spacer()
                    Button("Back to paste") { self.source = nil; pasted = previousPaste }
                }
                Text("Copies agenda lines only. Each gets the default duration.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            TextEditor(text: $pasted).font(.body).focused($focus, equals: .pasted)
                .frame(height: 150).padding(7).background(.paper, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel("Cues to add")
            HStack {
                Stepper("Default \(defaultMinutes) min", value: $defaultMinutes, in: 1...720)
                    .monospacedDigit().fixedSize()
                Spacer()
                if model.enabled(.library) {
                    let notes = model.items(Note.self).filter { $0.displayMeeting?.agenda.isEmpty == false }
                    if !notes.isEmpty {
                        Menu("Use meeting agenda") {
                            ForEach(notes) { note in
                                Button(note.title) {
                                    guard let agenda = note.displayMeeting?.agenda, model.enabled(.library) else { return }
                                    guard agenda.utf8.count <= 192_000 else { issue = "Copy a shorter excerpt from this agenda."; return }
                                    if source == nil { previousPaste = pasted }
                                    source = note
                                    pasted = agenda
                                    issue = nil
                                }
                            }
                        }.fixedSize().help("Use only the chosen meeting’s agenda")
                    }
                }
            }
        }
    }

    private func add() {
        let new = CueDraft()
        cues.insert(new, at: index.map { $0 + 1 } ?? cues.count)
        selection = new.id
        focus = .cue
    }

    private func remove() {
        guard let index else { return }
        cues.remove(at: index)
        selection = cues.isEmpty ? nil : cues[min(index, cues.count - 1)].id
    }

    private func move(_ by: Int) {
        guard let index, cues.indices.contains(index + by) else { return }
        cues.swapAt(index, index + by)
    }

    private func insert() {
        do {
            let additions = try ShowOutline.parse(pasted, defaultSeconds: defaultMinutes * 60, agenda: source != nil)
            let blank = cues.count == 1 && cues[0].value.title.isEmpty && cues[0].value.speaker.isEmpty && cues[0].value.direction.isEmpty
            guard (blank ? 0 : cues.count) + additions.count <= ShowPlan.maximumCues else {
                throw DaymarkError("Use up to \(ShowPlan.maximumCues) cues in this order.")
            }
            if blank { cues.removeAll() }
            if let source, title.isEmpty, original == nil, let meeting = source.displayMeeting {
                title = source.title
                day = meeting.day
            }
            cues.append(contentsOf: additions.map(CueDraft.init))
            selection = additions.first?.id
            pasted = source == nil ? "" : previousPaste
            source = nil
            previousPaste = ""
            issue = nil
            pasting = false
            if title.isEmpty { focus = .title }
        } catch { issue = error.localizedDescription }
    }

    private func save() {
        do {
            var values = [ShowCue]()
            for (index, cue) in cues.enumerated() {
                do { values.append(try cue.build()) }
                catch {
                    selection = cue.id
                    throw DaymarkError("Cue \(index + 1). \(error.localizedDescription)")
                }
            }
            let plan = try ShowPlan(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                    day: day, minute: ShowOutline.clock(start, allowTomorrow: false),
                                    finishMinute: finish.isEmpty ? nil : ShowOutline.clock(finish), cues: values)
            var order = original ?? ShowOrder(plan: plan)
            order.plan = plan
            order.needsReview = false
            try model.editShow(review ? "Running order approved" : "Running order saved") {
                try $0.save(order, replacing: original)
            }
            dismiss()
            model.go(.show, id: order.id)
        } catch { issue = error.localizedDescription }
    }
}
