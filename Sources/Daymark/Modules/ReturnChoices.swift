import DaymarkCore
import SwiftUI

struct ReturnChoices: View {
    @EnvironmentObject private var model: Workspace
    @State private var selected: ReturnPair?
    @State private var problem: String?
    @State private var preparing = false
    @State private var review: ReturnService.Review?
    @State private var showMisses = true
    let options: ReturnOptions
    let edit: () -> Void

    init(options: ReturnOptions, edit: @escaping () -> Void) {
        self.options = options
        self.edit = edit
        let fallback = options.inProgress ? options.rows.first?.late : nil
        _selected = State(initialValue: options.recommended ?? fallback)
    }

    private var chosenRow: ReturnOptions.Row? { options.rows.first { $0.id == selected?.launch.start } }
    private var available: [ReturnOptions.Row] { options.rows.filter { !$0.pairs.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Button("Edit", systemImage: "chevron.left", action: edit).keyboardShortcut(.cancelAction)
                Spacer()
                if preparing { ProgressView().controlSize(.small) }
                if let selected {
                    Button(selected.isLate ? "Review late return…" : "Review visits…", systemImage: "calendar.badge.clock") {
                        prepare(selected)
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }.disabled(preparing)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if let selected {
                        selectedCard(selected)
                    } else {
                        blocked
                    }
                    if !options.rows.isEmpty { comparison }
                }.padding(.bottom, 20)
            }
        }
        .sheet(isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } })) {
            if let review { ReturnApproval(review: review) }
        }
    }

    private func selectedCard(_ pair: ReturnPair) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(pair.launch.start, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                    .font(.headline)
                Spacer()
                if pair.isLate { InfoTag("Outside window", symbol: "exclamationmark.triangle", color: .amber) }
                else if options.recommended == pair { InfoTag("First fit", color: .good) }
                Text("\(pair.workingMinutes) working minutes").font(.callout.weight(.medium)).monospacedDigit()
            }
            ReturnDiagram(pair)
            ReturnLegend(outside: pair.isLate)
            Divider()
            slot("First visit", title: options.request.launch.title, timing: pair.launch,
                 first: pair.launch.start, color: .tide)
            slot("Return", title: options.request.check.title, timing: pair.check,
                 first: pair.launch.start, color: pair.isLate ? .amber : .returnInk)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Start window").font(.caption).foregroundStyle(.mutedInk)
                    Text(ReturnText.slot(pair.ready, on: pair.launch.start) + " – " +
                         ReturnText.slot(pair.latest, on: pair.launch.start))
                        .monospacedDigit().font(.headline)
                }
                Spacer(minLength: 10)
                if let chosenRow, chosenRow.pairs.count > 1 {
                    Picker("Return at", selection: Binding(get: { pair.check.start }, set: { value in
                        if let item = chosenRow.pairs.first(where: { $0.check.start == value }) { selected = item; problem = nil }
                    })) {
                        ForEach(chosenRow.pairs) { item in
                            Text(ReturnText.slot(item.check.start, on: item.launch.start)).tag(item.check.start)
                        }
                    }.fixedSize()
                }
            }
            if pair.isLate {
                let by = ReturnText.elapsed(pair.check.start.timeIntervalSince(pair.latest))
                Label("No on-time return fits. This is the first later opening, \(by) after the latest start.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            } else {
                let unbooked = ReturnText.elapsed(pair.gapSeconds)
                Text("The pair leaves \(unbooked) between visits. Other bookings in that time stay in place.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if !pair.isLate, let flexible = options.mostFlexible, let first = options.recommended {
                Divider()
                HStack(spacing: 12) {
                    ReturnAllowance(margin: pair.flexibility)
                    if flexible.flexibility.either > pair.flexibility.either {
                        let allowance = Display.minutes(Int(flexible.flexibility.either / 60))
                        Button("Allow ±" + allowance) { selected = flexible; problem = nil }
                            .fixedSize().help("Choose visits that work even if the job finishes \(allowance) early or late")
                            .accessibilityLabel("Select visits allowing the job to finish \(allowance) early or late")
                    } else if first != pair {
                        Button("Use first fit") { selected = first; problem = nil }.fixedSize()
                    }
                }
            }
            ReturnClockChange(start: pair.launch.start, ready: pair.ready, end: max(pair.latest, pair.check.end))
        }.panel().disabled(preparing)
    }

    private func slot(_ kind: String, title: String, timing: ReturnPair.Slot, first: Date, color: Color) -> some View {
        HStack(spacing: 10) {
            Text(kind).foregroundStyle(color).font(.callout.weight(.medium)).frame(width: 70, alignment: .leading)
            Text(verbatim: title).lineLimit(2).help(title).frame(maxWidth: .infinity, alignment: .leading)
            Text(ReturnText.slot(timing.start, on: first)).frame(width: 65, alignment: .trailing)
            Text("–").foregroundStyle(.mutedInk)
            Text(ReturnText.slot(timing.end, on: first)).frame(width: 65, alignment: .trailing)
        }.monospacedDigit()
    }

    private var blocked: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(options.rows.isEmpty ? "No first visit fits" : "No return fits the window",
                  systemImage: "calendar.badge.exclamationmark").font(.headline).foregroundStyle(.amber)
            if options.launchOrigin == .fixed || options.checkOrigin == .fixed {
                Text("An existing task has a fixed time. Review its booking in Planner before trying a different pair.")
            } else if options.rows.isEmpty {
                Text("Try another day or an earlier start. Check working hours, deadlines, linked tasks and the first visit’s duration.")
            } else {
                Text("Each visit needs an uninterrupted opening. Try another start, allow a later return or include the following day.")
            }
            Button("Change options", action: edit)
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).panel()
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                let count = available.count
                Text(count == 1 ? "1 start fits" : "\(count) starts fit").font(.headline).monospacedDigit()
                Spacer()
                if !available.isEmpty && available.count < options.rows.count {
                    Toggle("Show missed windows", isOn: $showMisses)
                }
            }
            HStack(spacing: 5) {
                Text("Start").frame(maxWidth: .infinity, alignment: .leading)
                columns("Ready", "Latest", "Return", "Options")
            }.font(.caption.weight(.medium)).foregroundStyle(.mutedInk).padding(.horizontal, 10)
            LazyVStack(spacing: 4) {
                ForEach(showMisses ? options.rows : available) { row in
                    let choice = row.pairs.first ?? (options.inProgress ? row.late : nil)
                    let chosen = selected?.launch.start == row.id
                    Button {
                        if let choice { selected = choice; problem = nil }
                    } label: {
                        HStack(spacing: 5) {
                            HStack(spacing: 7) {
                                Image(systemName: chosen ? "checkmark.circle.fill" : (choice == nil ? "minus.circle" : "circle"))
                                    .foregroundStyle(chosen ? Color.returnInk : .mutedInk)
                                Text(ReturnText.time(row.launch.start)).fontWeight(.medium)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            let check = choice.map { ReturnText.slot($0.check.start, on: row.id) } ?? "—"
                            let count = row.pairs.isEmpty ? (choice == nil ? "Miss" : "Late") : "\(row.pairs.count)"
                            columns(ReturnText.slot(row.ready, on: row.id), ReturnText.slot(row.latest, on: row.id), check, count,
                                    state: row.pairs.isEmpty ? .amber : .returnInk)
                        }.monospacedDigit().padding(.horizontal, 10).frame(height: 34)
                            .background(chosen ? Color.returnInk.opacity(0.10) : .clear,
                                        in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(choice == nil)
                        .help(choice == nil ? "No return within this window" : "Compare the visits at this start")
                }
            }
            Text("Return shows the first available visit. Choose a start to see other return times. +1 marks the next day.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }

    private func columns(_ ready: String, _ latest: String, _ check: String, _ count: String, state: Color? = nil) -> some View {
        Group {
            Text(ready).frame(width: 80, alignment: .trailing)
            Text(latest).frame(width: 80, alignment: .trailing)
            Text(check).frame(width: 72, alignment: .trailing)
            Text(count).foregroundStyle(state ?? .mutedInk).frame(width: 55, alignment: .trailing)
        }.lineLimit(1)
    }

    private func prepare(_ pair: ReturnPair) {
        let request = options.request
        let context = model.returnContext(on: request.day, previous: request.replacing)
        let service = ReturnService(model.db)
        preparing = true
        problem = nil
        Task {
            defer { preparing = false }
            do {
                let reviewed = try await Task.detached(priority: .userInitiated) {
                    try service.review(request, pair: pair, context: context, acceptLate: pair.isLate)
                }.value
                guard model.returnAvailable, selected == pair else { return }
                review = reviewed
            } catch {
                model.reload()
                problem = error.localizedDescription
            }
        }
    }
}

struct ReturnClockChange: View {
    let start: Date
    let ready: Date
    let end: Date
    var body: some View {
        let zone = TimeZone.current
        if zone.secondsFromGMT(for: start) != zone.secondsFromGMT(for: end) {
            let label = zone.abbreviation(for: ready) ?? zone.identifier
            Label("Clock change during this plan. Ready at \(ReturnText.time(ready, seconds: true)) \(label). The wait uses elapsed minutes.",
                  systemImage: "clock").font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ReturnApproval: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let review: ReturnService.Review
    @State private var problem: String?
    @State private var agree = false

    var body: some View {
        let pair = review.pair
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(pair.isLate ? "Review a late return" : "Review visits").font(.title3.weight(.semibold))
                Spacer()
                Text("\(pair.workingMinutes) working minutes").monospacedDigit().foregroundStyle(.mutedInk)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ReturnDiagram(pair, compact: true)
                    reviewRow(review.request.launch, slot: pair.launch, origin: review.launchOrigin, first: true)
                    Divider()
                    reviewRow(review.request.check, slot: pair.check, origin: review.checkOrigin, first: false)
                    Divider()
                    let deadline = ReturnText.slot(pair.latest, on: pair.launch.start)
                    HStack {
                        Text("Latest return start")
                        Spacer()
                        Text(deadline).monospacedDigit()
                    }.font(.headline)
                    if pair.isLate {
                        let delay = ReturnText.elapsed(pair.check.start.timeIntervalSince(pair.latest))
                        Toggle("Accept a return \(delay) after the latest start", isOn: $agree)
                            .foregroundStyle(.amber)
                    }
                    if problem == nil {
                        Text(pair.isLate
                             ? "The timing rule and task status stay unchanged."
                             : "Both visits use ordinary Planner tasks. The wait stays free. Daymark does not start the job or mark tasks complete.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(pair.isLate ? "Accept late return" : (review.request.replacing == nil ? "Reserve visits" : "Update visits")) {
                    save()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || (pair.isLate && !agree))
            }
        }.padding(21).frame(width: 498, height: 412)
    }

    private func reviewRow(_ choice: ReturnRequest.Choice, slot: ReturnPair.Slot,
                           origin: ReturnWindow.Visit.Origin, first: Bool) -> some View {
        let status: String = {
            if case .create = choice { return "Create task" }
            if first && review.inProgress { return "Keep first visit" }
            if origin == .fixed { return "Keep booking" }
            if case .existing(let item) = choice, let minute = item.minute, let day = item.day {
                if Planner().date(on: day, minute: minute) == slot.start { return "Keep booking" }
                return "Move from " + ReturnText.day(day) + "  " + Display.time(minute)
            }
            return origin.action
        }()
        return HStack {
            VStack(alignment: .leading, spacing: 6) {
                InfoTag(status, color: first ? .tide : .returnInk)
                Text(verbatim: choice.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5) {
                Text(slot.start, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .foregroundStyle(.mutedInk)
                Text(ReturnText.time(slot.start) + " – " + ReturnText.slot(slot.end, on: slot.start))
                    .monospacedDigit().fontWeight(.medium)
            }.fixedSize()
        }
    }

    private func save() {
        guard model.returnAvailable, !review.pair.isLate || agree else { return }
        do {
            let context = model.returnContext(on: review.request.day, previous: review.request.replacing)
            let receipt = try ReturnService(model.db).reserve(review, context: context)
            dismiss()
            model.returnSaved(receipt, message: review.request.replacing == nil ? "Visits reserved" : "Visits updated")
        } catch {
            model.reload()
            problem = error.localizedDescription
        }
    }
}
