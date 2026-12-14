import DaymarkCore
import SwiftUI

struct ReturnWindowsPage: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        Group {
            if !model.returnAvailable {
                VStack(spacing: 12) {
                    EmptyPanel("Two visits need a schedule", symbol: "calendar",
                               message: "Enable Tasks and Planner to see your visits or reserve a new window.")
                        .frame(maxHeight: 145)
                    Button("Open Settings") { model.go(.settings) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let id = model.selection {
                if let value = model.item(ReturnWindow.self, id: id) {
                    let row = ReturnRow(window: value, tasks: model.dependencies.items, now: model.now)
                    if model.location.section == .returnEdit, let first = row.launch, let last = row.check {
                        ReturnComposer(initial: .adjust(value, first, last)).id(value.id)
                    } else {
                        ReturnDetail(row: row).id(value.id)
                    }
                } else {
                    VStack(spacing: 8) {
                        EmptyPanel("Window unavailable", symbol: "calendar.badge.exclamationmark",
                                   message: "This pair was removed or released in another window.")
                            .frame(maxHeight: 144)
                        Button("All windows") { model.go(.returnWindows) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if model.location.section == .returnNew || model.location.section == .returnExample {
                ReturnComposer(initial: .new(model.selectedDate, example: model.location.section == .returnExample))
                    .id((model.location.section == .returnExample ? "sample" : "new") + String(describing: model.selectedDate))
            } else {
                let rows = model.returnRows
                if rows.isEmpty { welcome }
                else { ReturnQueue(rows: rows) }
            }
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Image(systemName: ModuleID.returnWindows.symbol).font(.title2).foregroundStyle(.returnInk)
                    Text("Can you get back in time?").font(.title2.weight(.semibold))
                    Spacer()
                }
                Text("Reserve time to start a job and check the result. Keep the wait available for other work.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        InfoTag("Example", color: .returnInk)
                        Spacer()
                        Text("30 working minutes").font(.callout.weight(.medium)).monospacedDigit()
                    }
                    HStack(alignment: .top, spacing: 13) {
                        example("Start render", value: "15 min", color: .tide)
                        example("Render runs", value: "75 min", color: .mutedInk)
                        example("Check result", value: "15 min", color: .returnInk)
                    }
                    Divider()
                    Text("Allow 30 minutes after the render finishes to start checking. A meeting during the render is fine if both visits fit.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try this example", systemImage: "arrow.right") {
                        model.go(.returnWindows, section: .returnExample)
                    }.help("Fill editable fields. No tasks are created until you confirm.")
                }.panel()
                Button("New pair", systemImage: "plus") { model.go(.returnWindows, section: .returnNew) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                Text("Use two existing tasks or create them together. Nothing runs on your behalf.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }.frame(maxWidth: 690, alignment: .leading).padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func example(_ label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.74)).frame(height: 4)
            Text(label).fontWeight(.medium)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ReturnQueue: View {
    @EnvironmentObject private var model: Workspace
    @State private var query = ""
    @Environment(\.narrowPage) private var narrow
    let rows: [ReturnRow]

    var body: some View {
        let shown = rows.filter { row in
            query.isEmpty || row.title.localizedCaseInsensitiveContains(query) || row.launchTitle.localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                TextField("Search visits", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                Spacer(minLength: 0)
                Button("New pair", systemImage: "plus") { model.go(.returnWindows, section: .returnNew) }
                    .buttonStyle(.borderedProminent)
            }
            if shown.isEmpty {
                EmptyPanel("No matching visits", symbol: "magnifyingglass", message: "Search either task title.")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        columns.padding(.horizontal, 16)
                        ForEach(shown) { row in
                            Button { model.go(.returnWindows, id: row.id) } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 7) {
                                        Text(verbatim: row.title).font(.headline).lineLimit(2)
                                        Text(verbatim: row.launchTitle).foregroundStyle(.mutedInk).lineLimit(1)
                                        TagFlow {
                                            InfoTag(row.label, color: row.phase.color, dense: true)
                                            if row.window.actualReady != nil { InfoTag("Ready mark", color: .tide, dense: true) }
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    if !narrow {
                                        ReturnDiagram(row.window, compact: true)
                                            .frame(minWidth: 103, maxWidth: 204)
                                    }
                                    date(row.window.launch.start)
                                    date(row.window.check.start)
                                    date(row.window.latest, color: .returnInk)
                                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk).frame(width: 12)
                                }.monospacedDigit().multilineTextAlignment(.leading).contentShape(Rectangle())
                                    .panel(padding: 16)
                            }.buttonStyle(.plain).help("Review " + row.title)
                        }
                    }.padding(.bottom, 20)
                }
            }
        }
    }

    private var columns: some View {
        HStack(spacing: 12) {
            Text("Return task").frame(maxWidth: .infinity, alignment: .leading)
            if !narrow { Text("Visits").frame(minWidth: 103, maxWidth: 204, alignment: .leading) }
            Text("First visit").frame(width: 72, alignment: .trailing)
            Text("Return").frame(width: 72, alignment: .trailing)
            Text("Latest start").frame(width: 72, alignment: .trailing)
            Color.clear.frame(width: 12, height: 1)
        }.font(.caption.weight(.medium)).foregroundStyle(.mutedInk)
    }

    private func date(_ value: Date, color: Color = .ink) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(ReturnText.time(value, seconds: true)).fontWeight(.semibold).foregroundStyle(color)
            Text(ReturnText.day(value)).font(.callout).foregroundStyle(.mutedInk)
        }.frame(width: 72, alignment: .trailing)
    }
}
