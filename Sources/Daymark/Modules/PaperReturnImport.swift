import SwiftUI
import DaymarkCore

struct PaperReturnImport: View {
    @StateObject private var session: PaperReturnSession

    init(file: URL, expected: UUID?) {
        _session = StateObject(wrappedValue: PaperReturnSession(file: file, expected: expected))
    }

    var body: some View { PaperReturnContent(session: session) }
}

struct PaperReturnContent: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: PaperReturnSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            Group {
                switch session.phase {
                case .reading: ProgressView("Reading the page on this Mac")
                case .align:
                    if let raster = session.alignment { PaperReturnAlignment(raster: raster, align: session.align) }
                case .choose:
                    if let review = session.review, let image = session.image { boxes(review, image) }
                case .confirm:
                    if let plan = session.plan, let image = session.image { confirmation(plan, image) }
                case .finished:
                    if let batch = session.latestBatch { receipt(batch) }
                case .unavailable:
                    EmptyPanel("Scan unavailable", symbol: "doc.viewfinder",
                               message: session.failure ?? "Check the page code and try again.")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let failure = session.failure, session.phase != .unavailable {
                Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.bottom, 9)
            }
            Divider()
            HStack(spacing: 9) { footer }.padding(.horizontal, 18).padding(.vertical, 13)
        }.frame(width: 548, height: 472).background(.canvas)
            .onAppear { session.start(model) }
            .onDisappear { session.stop() }
            .onChange(of: model.revision) { _, _ in session.refresh() }
    }

    private var heading: String {
        switch session.phase {
        case .reading, .unavailable: "Read checklist"
        case .align: "Locate the four targets"
        case .choose: "Review marks"
        case .confirm: "Confirm work"
        case .finished: "Tasks updated"
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Text(heading).font(.system(size: 17, weight: .semibold))
            if let page = session.review?.page {
                InfoTag(page.label, symbol: "viewfinder", color: .tide)
                Spacer()
                Text(page.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                    .monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
            } else {
                Spacer()
                InfoTag("On this Mac", symbol: "lock", color: .tide)
            }
        }.padding(.horizontal, 18).frame(height: 47)
    }

    private func boxes(_ review: PaperReturnReview, _ scan: PaperScan) -> some View {
        let rows = session.showAll ? review.rows : review.rows.filter(session.selectable)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    InfoTag("\(scan.count(.marked)) marked", color: .tide, dense: true)
                    InfoTag("\(scan.count(.uncertain)) unclear", color: .amber, dense: true)
                    InfoTag("\(scan.count(.blank)) blank", color: .mutedInk, dense: true)
                    Spacer(minLength: 0)
                    Picker("Show boxes", selection: $session.showAll) {
                        Text("All").tag(true)
                        Text("Eligible").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Text("Compare each crop with the task. Choose only the ones finished at the same time.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 18).padding(.top, 12)
            PageScroll {
                VStack(alignment: .leading, spacing: 8) {
                    if rows.isEmpty {
                        EmptyPanel("No eligible marks", symbol: "square.dashed",
                                   message: "Blank boxes and changed tasks stay out. Show all rows to see why.")
                            .frame(height: 155)
                    }
                    ForEach(rows) { row in
                        if scan.boxes.indices.contains(row.index) {
                            choice(row, box: scan.boxes[row.index])
                        }
                    }
                }.padding(.horizontal, 18).padding(.vertical, 12)
            }
            Divider()
            HStack {
                DatePicker("Completed", selection: $session.completed, displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.compact).fixedSize()
                Spacer()
                Text("\(session.selected.count) chosen").font(.callout.weight(.medium)).monospacedDigit()
                    .foregroundStyle(.brand)
            }.padding(.horizontal, 18).padding(.vertical, 9)
        }
    }

    @ViewBuilder private func choice(_ row: PaperReturnReview.Row, box: PaperScan.Box) -> some View {
        let eligible = session.selectable(row)
        let picked = session.selected.contains(row.id)
        let content = HStack(spacing: 10) {
            Text("\(row.index + 1)").monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
                .frame(width: 17, alignment: .trailing)
            PaperBoxCrop(box: box)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                    .lineLimit(3).help(row.title).fixedSize(horizontal: false, vertical: true)
                if row.status != .ready {
                    Text(row.status.rawValue).foregroundStyle(row.color).font(.callout)
                } else if let task = row.task, task.isOpenRepeat {
                    Label(task.repeatLabel, systemImage: "repeat").font(.caption).foregroundStyle(.mutedInk)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            InfoTag(box.mark.rawValue, color: color(box.mark), dense: true)
                .frame(width: 68, alignment: .trailing)
            Image(systemName: !eligible ? "minus" : picked ? "checkmark.square.fill" : "square")
                .font(.system(size: 17)).foregroundStyle(picked ? Color.brand : .mutedInk).frame(width: 21)
        }.padding(.horizontal, 2).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).panel(padding: 9)
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(picked ? Color.brand : .clear, lineWidth: 1.5))
        if eligible {
            Button { session.toggle(row) } label: { content }
                .buttonStyle(.plain)
                .accessibilityValue(picked ? "Chosen" : "Not chosen")
        } else {
            // Preserve the contrast of the original pixels even for a
            // blank box, a missing task or a previously confirmed row.
            content.accessibilityElement(children: .combine).accessibilityValue("Unavailable")
        }
    }

    private func color(_ mark: PaperScan.Mark) -> Color {
        switch mark {
        case .marked: .tide
        case .uncertain: .amber
        case .blank: .mutedInk
        }
    }

    private func confirmation(_ plan: PaperReturnPlan, _ scan: PaperScan) -> some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(plan.completed.formatted(date: .long, time: .shortened), systemImage: "clock").font(.headline)
                    Text("This will complete only these tasks. A repeating task may add its next occurrence to Planner.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(plan.actions) { action in
                    HStack(spacing: 10) {
                        if scan.boxes.indices.contains(action.row.index) { PaperBoxCrop(box: scan.boxes[action.row.index]) }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: action.row.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                            if action.mark == .uncertain {
                                InfoTag("Unclear mark", symbol: "exclamationmark.triangle", color: .amber, dense: true)
                            }
                            if let task = action.row.task {
                                let left = task.steps.filter { !$0.isDone }.count
                                if left > 0 {
                                    Text(left == 1 ? "One step remains unchecked" : "\(left) steps remain unchecked")
                                        .font(.callout).foregroundStyle(.amber)
                                }
                                if !task.waitsFor.isEmpty {
                                    Text("This task has prerequisites").font(.callout).foregroundStyle(.amber)
                                }
                            }
                            if let next = action.next {
                                TagFlow {
                                    InfoTag("Next " + next.day.formatted(date: .abbreviated, time: .omitted), symbol: "repeat", color: .tide)
                                    if let minute = next.minute { InfoTag(Display.time(minute), symbol: "clock", color: .mutedInk) }
                                    if let due = next.deadline {
                                        InfoTag("Due " + due.formatted(date: .abbreviated, time: .omitted), color: .coral)
                                    }
                                }
                            } else if action.row.task?.isOpenRepeat == true {
                                Text("Last occurrence").font(.callout).foregroundStyle(.mutedInk)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.panel(padding: 12)
                }
            }.padding(.horizontal, 18).padding(.vertical, 14)
        }
    }

    private func receipt(_ batch: PaperChecklist.Batch) -> some View {
        VStack(spacing: 13) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tide).font(.system(size: 32))
            Text(batch.changes.count == 1 ? "One task completed" : "\(batch.changes.count) tasks completed")
                .font(.title3.weight(.semibold))
            Text(batch.completed.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
            if batch.repeats > 0 {
                InfoTag(batch.repeats == 1 ? "Added one occurrence" : "Added \(batch.repeats) occurrences",
                        symbol: "repeat", color: .tide)
            }
            Text("History keeps an undo record. Closing this window clears the scan.")
                .font(.callout).foregroundStyle(.mutedInk).multilineTextAlignment(.center).frame(width: 302)
        }
    }

    @ViewBuilder private var footer: some View {
        switch session.phase {
        case .choose:
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            Label("Scan isn’t saved", systemImage: "lock").font(.callout).foregroundStyle(.mutedInk)
            Button("Review changes") { session.preview() }.buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction).disabled(session.selected.isEmpty)
        case .confirm:
            Button("Back") { session.back() }.keyboardShortcut(.cancelAction)
            Spacer()
            let total = session.plan?.actions.count ?? 0
            Button(total == 1 ? "Complete one task" : "Complete \(total) tasks") { session.confirm() }
                .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
        case .finished:
            Button("Undo group") { session.undo() }.disabled(session.review == nil)
            Spacer()
            if session.more { Button("Choose another time") { session.chooseMore() } }
            Button("Done") {
                let id = session.review?.page.id, batch = session.latestBatch?.id
                dismiss()
                if let id { model.openPaper(id, batch: batch) }
            }.keyboardShortcut(.defaultAction)
        default:
            Spacer()
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }
}

struct PaperBoxCrop: View {
    let box: PaperScan.Box
    var body: some View {
        let size = PaperScan.Box.width
        if let image = PaperReturnFile.bitmap(box.pixels, width: size, height: size) {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.line))
                .accessibilityLabel("Scanned box")
        }
    }
}
