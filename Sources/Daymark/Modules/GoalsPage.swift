import SwiftUI
import DaymarkCore

struct GoalsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var selected: UUID?
    @State private var archive = false
    @State private var search = ""
    @State private var add = false
    @State private var edit: OutcomeGoal?
    @State private var checking: GoalProgress?
    @State private var deleting: OutcomeGoal?

    var body: some View {
        GoalData { values in
            let visible = values.filter { row in
                row.goal.archived == archive && (search.isEmpty || row.goal.title.localizedStandardContains(search))
            }
            let chosen = visible.first { $0.id == selected } ?? visible.first
            GeometryReader { frame in
                let split = frame.size.width >= 820
                VStack(alignment: .leading, spacing: 14) {
                    if values.isEmpty {
                        welcome
                    } else {
                        ModuleToolbar {
                            if values.contains(where: { $0.goal.archived }) {
                                Picker("Goals", selection: $archive) {
                                    Text("Active").tag(false)
                                    Text("Archived").tag(true)
                                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                                    .onChange(of: archive) { search = "" }
                            } else if !visible.isEmpty {
                                InfoTag("\(visible.filter { $0.state == .achieved }.count) of \(visible.count) reached",
                                        symbol: "checkmark.seal", color: .good)
                            }
                            Spacer()
                            if values.count > 4 { TextField("Find a goal", text: $search).frame(width: 165) }
                            Button("New goal", systemImage: "plus") { add = true }.buttonStyle(.borderedProminent)
                        }
                    }
                    if let row = chosen {
                        if !split {
                            Picker("Selected goal", selection: Binding(get: { row.id }, set: { selected = $0 })) {
                                ForEach(visible) { value in Text(value.goal.title).lineLimit(1).tag(value.id) }
                            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack(alignment: .top, spacing: 17) {
                            if split {
                                ScrollView {
                                    LazyVStack(spacing: 9) {
                                        ForEach(visible) { item in
                                            listCard(item, selected: row.id == item.id)
                                        }
                                    }.padding(2)
                                }.frame(width: min(300, max(245, frame.size.width * 0.285)))
                            }
                            PageScroll {
                                GoalDetail(progress: row, edit: { edit = row.goal }, check: { checking = row },
                                           archive: { setArchive(row.goal) }, remove: { deleting = row.goal })
                                    .id(row.id).padding(.bottom, 18)
                            }
                        }
                    } else if !values.isEmpty {
                        EmptyPanel("No goals here", symbol: "target", message: "Try another name or change the filter.")
                            .frame(maxWidth: .infinity).panel()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .onChange(of: model.location, initial: true) { _, location in
                selected = location.id
                archive = values.first { $0.id == selected }?.goal.archived ?? false
                if selected == nil, !values.isEmpty, values.allSatisfy({ $0.goal.archived }) { archive = true }
                search = ""
            }
            .onChange(of: values.map { $0.goal.archived }) {
                if !values.isEmpty && !values.contains(where: { $0.goal.archived == archive }) { archive.toggle() }
            }
        }
        .sheet(isPresented: $add) {
            GoalEditor { id in selected = id; search = ""; archive = false }
        }
        .sheet(item: $edit) { value in GoalEditor(original: value) { id in selected = id; search = "" } }
        .sheet(item: $checking) { value in GoalCheckIn(progress: value) }
        .confirmationDialog("Delete goal?", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), presenting: deleting) { value in
                Button("Delete goal", role: .destructive) {
                    if model.changeGoal(value, to: nil, notice: "Goal deleted") { selected = nil }
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: { value in
                Text("Delete “\(value.title)” and its check-ins? Tasks, work sessions and habits stay in place.")
            }
    }

    private var welcome: some View {
        VStack(spacing: 15) {
            Image(systemName: "target").font(.system(size: 34)).foregroundStyle(.iris)
            Text("What would success look like?").font(.title3.weight(.semibold))
            Text("Set a deadline and choose how to measure progress. Combine task completions, Focus minutes, habit days or values you record yourself.")
                .foregroundStyle(.mutedInk).multilineTextAlignment(.center).frame(maxWidth: 360)
            Button("New goal", systemImage: "plus") { add = true }.buttonStyle(.borderedProminent)
        }.padding(.vertical, 39).frame(maxWidth: .infinity).panel()
    }
    private func setArchive(_ value: OutcomeGoal) {
        var next = value
        next.archived.toggle()
        if model.changeGoal(value, to: next, notice: next.archived ? "Goal archived" : "Goal restored") {
            selected = value.id
            archive = next.archived
        }
    }
    private func listCard(_ row: GoalProgress, selected active: Bool) -> some View {
        Button { selected = row.id } label: {
            HStack(alignment: .center, spacing: 12) {
                GoalGauge(progress: row, size: 43)
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.goal.title).fontWeight(.semibold).lineLimit(2)
                    InfoTag(row.state.title, symbol: row.state.symbol, color: row.state.color, dense: true)
                    Text(row.dayLabel).font(.caption).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
            }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                .background(active ? Color.iris.opacity(0.08) : .paper, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(active ? Color.iris.opacity(0.70) : .mutedInk.opacity(0.06)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).multilineTextAlignment(.leading).help(row.goal.title)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct GoalDetail: View {
    @EnvironmentObject var model: Workspace
    let progress: GoalProgress
    let edit: () -> Void
    let check: () -> Void
    let archive: () -> Void
    let remove: () -> Void
    @State private var index: Int?
    @State private var evidence: GoalProgress.Reading?
    @State private var full = false
    @State private var discarding: OutcomeGoal.CheckIn?
    private var goal: OutcomeGoal { progress.goal }

    var body: some View {
        let columns = GoalColumns(progress)
        VStack(alignment: .leading, spacing: 14) {
            header
            if progress.ratio != nil { GoalChart(progress: progress, index: $index) }
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("Measures").font(.headline)
                    Spacer()
                    Text("\(progress.reached) of \(goal.targets.count) met").font(.callout).foregroundStyle(.mutedInk)
                }
                ForEach(progress.readings) { item in
                    if item.id != progress.readings.first?.id { Divider() }
                    measure(item, columns: columns)
                }
            }.panel()
            if !goal.checkIns.isEmpty { history(columns) }
        }
        .sheet(item: $evidence) { item in GoalEvidence(progress: progress, reading: item) }
        .confirmationDialog("Remove check-in?", isPresented: Binding(get: { discarding != nil },
                set: { if !$0 { discarding = nil } }), presenting: discarding) { item in
            Button("Delete check-in", role: .destructive) {
                do {
                    model.changeGoal(goal, to: try goal.deletingCheckIn(item.id), notice: "Check-in deleted")
                } catch { model.report(error) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This removes the note, confidence and manual readings from this check-in.") }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 14) {
                GoalGauge(progress: progress, size: 76)
                VStack(alignment: .leading, spacing: 8) {
                    Text(goal.title).font(.system(size: 21, weight: .semibold)).lineLimit(3).help(goal.title)
                    HStack(spacing: 7) {
                        InfoTag(progress.state.title, symbol: progress.state.symbol, color: progress.state.color, dense: true)
                        if let outlook = progress.outlook {
                            InfoTag(outlook.title, symbol: "message", color: outlook == .blocked ? .coral : .mutedInk,
                                    dense: true).help("From the latest check-in")
                        }
                    }
                }
                Spacer(minLength: 0)
                if !goal.archived && progress.today >= goal.start {
                    Button("Check in", action: check).buttonStyle(.borderedProminent)
                }
                Menu {
                    Button("Edit goal…", systemImage: "pencil", action: edit)
                    Button(goal.archived ? "Restore goal" : "Archive goal", systemImage: "archivebox", action: archive)
                    Divider()
                    Button("Delete goal…", systemImage: "trash", role: .destructive, action: remove)
                } label: { Image(systemName: "ellipsis.circle") }.fixedSize().menuIndicator(.hidden)
                    .accessibilityLabel("Goal actions")
            }
            if !goal.why.isEmpty { Text(goal.why).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "calendar").foregroundStyle(.mutedInk)
                Text(goal.start, format: .dateTime.month().day().year())
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.mutedInk)
                Text(goal.end, format: .dateTime.month().day().year())
                Spacer()
                Text(progress.dayLabel).fontWeight(.medium)
            }.font(.callout)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func measure(_ reading: GoalProgress.Reading, columns: GoalColumns) -> some View {
        let target = reading.target
        let source = target.source
        let current = reading.current
        let rate = reading.pace(daysLeft: progress.daysLeft)
        return Button { evidence = reading } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    Image(systemName: source.symbol).foregroundStyle(source.color).frame(width: 20)
                    Text(target.name).fontWeight(.semibold).lineLimit(2)
                    Spacer(minLength: 6)
                    if let issue = reading.issue {
                        InfoTag(issue, color: .amber, dense: true)
                    } else {
                        columns.value(current, for: target)
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                }
                if reading.issue == nil {
                    GeometryReader { area in
                        ZStack(alignment: .leading) {
                            Capsule().fill(source.color.opacity(0.12))
                            Capsule().fill(source.color).frame(width: area.size.width * reading.fraction)
                        }
                    }.frame(height: 5)
                }
                HStack(spacing: 7) {
                    InfoTag(source.title, color: source.color, dense: true)
                    if let tag = target.tag { InfoTag(tag, symbol: "number", color: .mutedInk, dense: true) }
                    Spacer(minLength: 3)
                    if reading.reached {
                        Label("Met", systemImage: "checkmark.circle.fill").foregroundStyle(.good)
                    } else if let rate {
                        let prefix = target.target < target.baseline ? "Reduce by " : ""
                        let unit = target.label.isEmpty ? "" : " " + target.label
                        Text(prefix + "\(rate.amount)" + unit + (rate.days == 7 ? " per week" : " to go"))
                            .foregroundStyle(.mutedInk).lineLimit(1)
                    }
                }.font(.caption)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).multilineTextAlignment(.leading).help("Inspect " + target.name)
    }

    private func history(_ columns: GoalColumns) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Check-ins").font(.headline)
                Spacer()
                if goal.checkIns.count > 3 {
                    Button(full ? "Show recent" : "Show all \(goal.checkIns.count)") { full.toggle() }
                        .buttonStyle(.plain).foregroundStyle(.brand)
                }
            }
            ForEach(Array(goal.checkIns.reversed().prefix(full ? goal.checkIns.count : 3))) { log in
                if log.id != goal.checkIns.last?.id { Divider() }
                HStack {
                    Text(log.day, format: .dateTime.month().day().year()).fontWeight(.medium)
                    if let outlook = log.outlook {
                        InfoTag(outlook.title, color: outlook == .blocked ? .coral : .tide, dense: true)
                    }
                    Spacer()
                    IconButton("Delete check-in", "trash") { discarding = log }
                }
                if !log.note.isEmpty { Text(log.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                ForEach(log.readings, id: \.targetID) { reading in
                    if let target = goal.targets.first(where: { $0.id == reading.targetID }) {
                        HStack {
                            Text(target.name).foregroundStyle(.mutedInk)
                            Spacer()
                            columns.value(reading.amount, for: target, separator: nil)
                        }.font(.callout)
                    }
                }
            }
        }.panel()
    }
}
